package ocr

import (
	"bufio"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	gateway "github.com/cs3org/go-cs3apis/cs3/gateway/v1beta1"
	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
)

const (
	defaultNATSURL     = "nats://127.0.0.1:9233"
	defaultGatewayAddr = "127.0.0.1:9142"
	defaultLanguages   = "eng"
	defaultJobs        = "2"
	stream             = "main-queue"
	consumerName       = "opencloud-ocr"
	maxDeliver         = 5
)

type config struct {
	natsURL          string
	gatewayAddr      string
	languages        string
	jobs             string
	insecureTLS      bool
	serviceAccountID string
	serviceSecret    string
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func loadConfig() (config, error) {
	id, secret, err := loadServiceAccount()
	if err != nil {
		return config{}, err
	}
	jobs := envOr("OCR_JOBS", defaultJobs)
	if n, err := strconv.Atoi(jobs); err != nil || n < 1 {
		return config{}, fmt.Errorf("OCR_JOBS must be a positive integer, got %q", jobs)
	}
	var insecureTLS bool
	if raw := strings.TrimSpace(os.Getenv("OC_INSECURE")); raw != "" {
		insecureTLS, err = strconv.ParseBool(raw)
		if err != nil {
			return config{}, fmt.Errorf("OC_INSECURE: %w", err)
		}
	}
	return config{
		natsURL:          envOr("OCR_NATS_URL", defaultNATSURL),
		gatewayAddr:      envOr("OCR_GATEWAY_ADDR", defaultGatewayAddr),
		languages:        envOr("OCR_LANGUAGES", defaultLanguages),
		jobs:             jobs,
		insecureTLS:      insecureTLS,
		serviceAccountID: id,
		serviceSecret:    secret,
	}, nil
}

func loadServiceAccount() (string, string, error) {
	id := strings.TrimSpace(os.Getenv("OC_SERVICE_ACCOUNT_ID"))
	secret := os.Getenv("OC_SERVICE_ACCOUNT_SECRET")
	if id != "" || secret != "" {
		if id == "" || secret == "" {
			return "", "", errors.New("OC_SERVICE_ACCOUNT_ID and OC_SERVICE_ACCOUNT_SECRET must both be set")
		}
		return id, secret, nil
	}
	path := strings.TrimSpace(os.Getenv("OCR_CREDENTIALS_FILE"))
	if path == "" {
		if dir := strings.TrimSpace(os.Getenv("CREDENTIALS_DIRECTORY")); dir != "" {
			path = filepath.Join(dir, "envfile")
		}
	}
	if path == "" {
		return "", "", errors.New("set OC_SERVICE_ACCOUNT_ID and OC_SERVICE_ACCOUNT_SECRET, OCR_CREDENTIALS_FILE, or CREDENTIALS_DIRECTORY")
	}
	return readServiceAccount(path)
}

// opencloud starts embedded nats before creating main-queue; wait for both
func connectConsumer(ctx context.Context, natsURL string) (*nats.Conn, jetstream.Consumer, error) {
	var nc *nats.Conn
	for {
		var err error
		nc, err = nats.Connect(natsURL, nats.Name(consumerName), nats.MaxReconnects(-1))
		if !errors.Is(err, nats.ErrNoServers) {
			if err != nil {
				return nil, nil, err
			}
			break
		}
		slog.Info("waiting for nats", "address", natsURL)
		select {
		case <-ctx.Done():
			return nil, nil, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
	js, err := jetstream.New(nc)
	if err != nil {
		nc.Close()
		return nil, nil, err
	}
	// durable + DeliverNewPolicy resumes across restarts without replaying 7 days of history
	cfg := jetstream.ConsumerConfig{
		Durable:       consumerName,
		DeliverPolicy: jetstream.DeliverNewPolicy,
		AckPolicy:     jetstream.AckExplicitPolicy,
		AckWait:       5 * time.Minute,
		MaxDeliver:    maxDeliver,
		MaxAckPending: 20,
	}
	for {
		cons, err := js.CreateOrUpdateConsumer(ctx, stream, cfg)
		if !errors.Is(err, jetstream.ErrStreamNotFound) {
			if err != nil {
				nc.Close()
				return nil, nil, fmt.Errorf("consumer %s on %s: %w", consumerName, stream, err)
			}
			return nc, cons, nil
		}
		slog.Info("waiting for jetstream stream", "stream", stream)
		select {
		case <-ctx.Done():
			nc.Close()
			return nil, nil, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
}

func newHTTPClient(insecureTLS bool) *http.Client {
	client := &http.Client{Timeout: 5 * time.Minute}
	if insecureTLS {
		tr := http.DefaultTransport.(*http.Transport).Clone()
		tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true}
		client.Transport = tr
	}
	return client
}

func Run(args []string) error {
	cfg, err := loadConfig()
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	// match reva's 10 MB recv limit; grpc's 4 MiB default fails on large folders
	conn, err := grpc.NewClient(cfg.gatewayAddr,
		grpc.WithTransportCredentials(insecure.NewCredentials()),
		grpc.WithDefaultCallOptions(grpc.MaxCallRecvMsgSize(10240000)),
	)
	if err != nil {
		return err
	}
	defer conn.Close()
	p := &processor{
		gwc:              gateway.NewGatewayAPIClient(conn),
		httpClient:       newHTTPClient(cfg.insecureTLS),
		serviceAccountID: cfg.serviceAccountID,
		serviceSecret:    cfg.serviceSecret,
		languages:        cfg.languages,
		jobs:             cfg.jobs,
	}

	if len(args) > 0 {
		if len(args) != 1 || args[0] != "backfill" {
			return fmt.Errorf("unknown command %q", strings.Join(args, " "))
		}
		return backfill(ctx, p)
	}

	nc, cons, err := connectConsumer(ctx, cfg.natsURL)
	if err != nil {
		if ctx.Err() != nil && errors.Is(err, context.Canceled) {
			return nil
		}
		return err
	}
	defer nc.Close()
	// pull 1 message at a time to avoid ack timeouts during ocr, while MaxAckPending>1 allows retries
	msgs, err := cons.Messages(jetstream.PullMaxMessages(1))
	if err != nil {
		return err
	}
	go func() {
		<-ctx.Done()
		msgs.Stop()
	}()
	slog.Info("consuming", "stream", stream, "consumer", consumerName, "gateway", cfg.gatewayAddr, "languages", cfg.languages, "jobs", cfg.jobs)

	for {
		msg, err := msgs.Next()
		if errors.Is(err, jetstream.ErrMsgIteratorClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		handle(ctx, p, msg)
	}
}

func handle(ctx context.Context, p *processor, msg jetstream.Msg) {
	ev, err := parseUploadReady(msg.Data())
	if err != nil {
		slog.Warn("undecodable event", "error", err)
	}
	if ev == nil {
		ack(msg)
		return
	}
	log := slog.With("upload", ev.UploadID, "file", ev.Filename)
	if reason := skipReason(ev, p.serviceAccountID); reason != "" {
		if reason != reasonNotPDF {
			log.Info("skipped", "reason", reason)
		}
		ack(msg)
		return
	}

	done := make(chan struct{})
	go func() {
		t := time.NewTicker(time.Minute)
		defer t.Stop()
		for {
			select {
			case <-done:
				return
			case <-t.C:
				if err := msg.InProgress(); err != nil {
					log.Warn("extending ack deadline", "error", err)
				}
			}
		}
	}()
	err = p.process(ctx, ev, log)
	close(done)

	var permanent permanentError
	switch {
	case err == nil:
		ack(msg)
	case errors.As(err, &permanent):
		log.Error("failed", "error", err)
		ack(msg)
	default:
		delivered := uint64(0)
		if md, mdErr := msg.Metadata(); mdErr == nil {
			delivered = md.NumDelivered
		}
		if delivered >= maxDeliver {
			log.Error("failed, giving up", "error", err, "attempt", delivered)
			ack(msg)
			return
		}
		log.Warn("failed, will retry", "error", err, "attempt", delivered)
		if err := msg.NakWithDelay(time.Minute); err != nil {
			log.Warn("nak", "error", err)
		}
	}
}

func ack(msg jetstream.Msg) {
	if err := msg.Ack(); err != nil {
		slog.Warn("ack", "error", err)
	}
}

func readServiceAccount(path string) (string, string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", "", err
	}
	defer f.Close()
	var id, secret string
	s := bufio.NewScanner(f)
	for s.Scan() {
		line := strings.TrimRight(s.Text(), "\r")
		k, v, _ := strings.Cut(line, "=")
		switch k {
		case "OC_SERVICE_ACCOUNT_ID":
			id = v
		case "OC_SERVICE_ACCOUNT_SECRET":
			secret = v
		}
	}
	if err := s.Err(); err != nil {
		return "", "", err
	}
	if id == "" || secret == "" {
		return "", "", fmt.Errorf("%s: OC_SERVICE_ACCOUNT_ID or OC_SERVICE_ACCOUNT_SECRET missing", path)
	}
	return id, secret, nil
}
