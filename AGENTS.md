# opencloud-ocr

Background OCR companion daemon for OpenCloud. Listens to `events.UploadReady` on OpenCloud's NATS JetStream `main-queue`, runs `ocrmypdf --output-type pdfa` on scanned PDFs without text, and uploads the searchable PDF back as a new file version over Reva CS3 gRPC with `If-Match` concurrency control.

## layout

- `cmd/opencloud-ocr/`: CLI entrypoint
- `internal/ocr/run.go`: config loading, service-account loading, NATS JetStream durable consumer loop
- `internal/ocr/event.go`: `go-micro` envelope decoding, `UploadReady` filtering, OpenCloud 9 `ResourceID` and legacy `FileRef` resolution
- `internal/ocr/process.go`: Reva CS3 `serviceaccounts` auth, `Stat`, download, `If-Match` conditional upload
- `internal/ocr/ocr.go`: `ocrmypdf` execution, exit-code classification, streaming `OCRmyPDF` marker check
- `internal/ocr/backfill.go`: one-shot traversal of personal and non-trashed project spaces
- `compose/ocr.yml`: drop-in overlay for `opencloud-eu/opencloud-compose`
- `nix/`: package, `streamLayeredImage` OCI image, NixOS module (`services.opencloud-ocr`), `treefmt`, `nixbot` effects
- `.github/workflows/release.yml`: multi-arch (`amd64` and `arm64`) GHCR image and GitHub Release on `v*` tags

## verification

```bash
go test ./...
nix fmt
nix flake check -L
```

## releases

Bump `version` in `nix/package.nix` and `compose/ocr.yml`. Once `nixbot` passes all checks on `main`, `nix/effects.nix` creates tag `v<version>`, which triggers `.github/workflows/release.yml` to publish `ghcr.io/fosskar/opencloud-ocr:<version>` and `latest`.
