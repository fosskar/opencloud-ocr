# opencloud-ocr

`opencloud-ocr` is a background companion daemon for [OpenCloud](https://github.com/opencloud-eu/opencloud) that adds a searchable PDF/A text layer to uploaded scans. OpenCloud's built-in Apache Tika extractor only indexes text into the internal search database and leaves the PDF file itself image-only. `opencloud-ocr` runs `ocrmypdf --output-type pdfa` on PDFs that lack text and writes the result back through Reva CS3 as a new file version. The original scan stays in OpenCloud's version history, and downloaded copies have selectable, searchable text.

## Docker Compose (`opencloud-compose`)

Multi-architecture OCI images (`amd64` and `arm64`) are published to `ghcr.io/fosskar/opencloud-ocr` with all Tesseract language packs preinstalled.

Copy [`compose/ocr.yml`](compose/ocr.yml) into your [`opencloud-compose`](https://github.com/opencloud-eu/opencloud-compose) directory.

1. Generate a service account UUID and secret in `.env`, along with optional OCR settings:

```dotenv
OC_SERVICE_ACCOUNT_ID=708de56f-1c2f-4f5c-8ef1-ad9d8ce0ee07
OC_SERVICE_ACCOUNT_SECRET=<random-secret>
OCR_LANGUAGES=deu+eng
OCR_JOBS=2
```

2. Add `ocr.yml` to `COMPOSE_FILE` in `.env` (`COMPOSE_FILE=docker-compose.yml:ocr.yml`) and start the stack:

```bash
docker compose up -d
```

`compose/ocr.yml` injects the service account into both `opencloud` and `opencloud-ocr` and runs `opencloud-ocr` with `network_mode: "service:opencloud"`, so NATS (`127.0.0.1:9233`) and the Reva gRPC gateway (`127.0.0.1:9142`) stay bound to loopback without exposed ports.

To process PDFs that were uploaded before `opencloud-ocr` was deployed:

```bash
docker compose exec opencloud-ocr opencloud-ocr backfill
```

## NixOS

Targets `nixos-unstable` (`x86_64-linux` and `aarch64-linux`). Flake outputs:

- `packages.<system>.default` (`packages.<system>.opencloud-ocr`): static Go binary wrapped with `ocrmypdf` and Tesseract.
- `packages.<system>.image`: `dockerTools.streamLayeredImage` archive stream.
- `nixosModules.default` (`nixosModules.opencloud-ocr`): `services.opencloud-ocr`.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    opencloud-ocr = {
      url = "github:fosskar/opencloud-ocr";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, opencloud-ocr, ... }: {
    nixosConfigurations.host = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        opencloud-ocr.nixosModules.default
        {
          services.opencloud-ocr = {
            enable = true;
            # KEY=VALUE file containing OC_SERVICE_ACCOUNT_ID and OC_SERVICE_ACCOUNT_SECRET
            credentialsFile = "/run/secrets/opencloud-ocr";
            languages = "deu+eng";
          };
        }
      ];
    };
  };
}
```

When `services.opencloud.enable` is true on the same host, the module orders `opencloud-ocr.service` after and requires `opencloud.service`. When `natsUrl` and `gatewayAddress` point to loopback, systemd socket traffic is restricted with `IPAddressAllow=localhost`.

Run a one-shot backfill of existing personal and project spaces:

```bash
systemctl start opencloud-ocr-backfill.service
```

## CLI

```text
opencloud-ocr           # consume events.UploadReady from NATS JetStream
opencloud-ocr backfill  # walk personal and active project spaces once, then exit
```

Typical log output (`log/slog` on stderr):

```text
level=INFO msg=consuming stream=main-queue consumer=opencloud-ocr gateway=127.0.0.1:9142 languages=deu+eng jobs=2
level=INFO msg="replaced with ocr version" upload=f9c1... file=invoice.pdf size_before=418920 size_after=451304
level=INFO msg=skipped upload=a20d... file=report.pdf reason="already has text"
```

## Design and constraints

- Why `events.UploadReady` instead of `POSTPROCESSING_STEPS`: OpenCloud's postprocessing steps block the client upload request until completion and cannot create a second file version. Consuming `events.UploadReady` from `main-queue` (`DeliverNewPolicy`, durable consumer `opencloud-ocr`, 1 message pulled at a time with 1-minute `InProgress` heartbeats against a 5-minute `AckWait`) runs asynchronously after virus scanning and preserves the original upload as version 1.
- Conflict and move safety: files are addressed by OpenCloud 9's canonical `ResourceID` (`FileRef` fallback on older versions), which survives renames or folder moves while `ocrmypdf` runs. The new version is uploaded with `If-Match` on the pre-download ETag. Concurrent user edits, file locks, deletions, or quota errors abort the OCR write.
- Skipping non-scans: `ocrmypdf --output-type pdfa --tagged-pdf-mode ignore` leaves files untouched on exit `6` (text already present), `8` (encrypted), and `2` (invalid PDF), so born-digital and hybrid PDFs are never rewritten. `--tagged-pdf-mode ignore` forces OCR on tagged image-only PDFs produced by scanner apps while tagged office exports still stop at exit `6`. Files already carrying an `OCRmyPDF` producer marker are skipped before invoking `ocrmypdf` so textless drawings or blank pages are not re-uploaded on `backfill`.
- Retries and token lifetime: service-account tokens from Reva are re-issued after `ocrmypdf` finishes so slow multi-page jobs do not fail upload with an expired token, and `backfill` lists all target PDFs upfront for the same reason (skipping spaces marked `trashed`). Transient Reva or HTTP failures retry up to 5 times with a 1-minute NAK delay. `ocrmypdf` errors are permanent and acknowledged immediately.
- Scope: only `.pdf` files uploaded by an executing user are processed. Watcher events from direct edits on the POSIX filesystem and `opencloud-ocr`'s own service-account uploads are ignored, and standalone `.jpg`/`.png` files are not converted to PDF. Both NATS (`9233`) and Reva gRPC (`9142`) are internal OpenCloud interfaces and should only be reached over loopback or an isolated network.

## Configuration

Environment variables read by `opencloud-ocr`:

| Variable                    | Default                          | Description                                                                                               |
| --------------------------- | -------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `OC_SERVICE_ACCOUNT_ID`     | none                             | Service account UUID. Overrides credentials files when paired with `OC_SERVICE_ACCOUNT_SECRET`.           |
| `OC_SERVICE_ACCOUNT_SECRET` | none                             | Secret for `OC_SERVICE_ACCOUNT_ID`.                                                                       |
| `OCR_CREDENTIALS_FILE`      | `$CREDENTIALS_DIRECTORY/envfile` | Path to a `KEY=VALUE` file defining `OC_SERVICE_ACCOUNT_ID` and `OC_SERVICE_ACCOUNT_SECRET`.              |
| `OCR_LANGUAGES`             | `eng`                            | Tesseract language expression passed to `ocrmypdf --language` (such as `deu+eng`).                        |
| `OCR_JOBS`                  | `2`                              | Positive integer passed to `ocrmypdf --jobs`.                                                             |
| `OCR_NATS_URL`              | `nats://127.0.0.1:9233`          | OpenCloud NATS JetStream URL.                                                                             |
| `OCR_GATEWAY_ADDR`          | `127.0.0.1:9142`                 | OpenCloud Reva CS3 gRPC gateway `host:port`.                                                              |
| `OC_INSECURE`               | `false`                          | Boolean (`strconv.ParseBool`). Skips TLS verification on Reva HTTP data transfers for self-signed setups. |

NixOS options under `services.opencloud-ocr`: `enable`, `package`, `credentialsFile`, `languages`, `jobs`, `natsUrl`, `gatewayAddress`, `insecureTLS`, `restrictToLocalhost`, `cpuQuota` (`"200%"`), `memoryHigh` (`"1G"`), `memoryMax` (`"2G"`), and `backfillService.enable` (`true`).

## License

[MIT](LICENSE)
