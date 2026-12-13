# opencloud-ocr

Adds a searchable text layer to scanned PDFs in [OpenCloud](https://github.com/opencloud-eu/opencloud). Each uploaded PDF without text is processed with `ocrmypdf --output-type pdfa` and written back as a new version of the same file, so text is selectable and searchable both inside OpenCloud (via Tika) and in downloaded copies. The original scan stays restorable in OpenCloud's version history.

## How it works

- Subscribes to `events.UploadReady` on OpenCloud's `main-queue` NATS JetStream stream through durable consumer `opencloud-ocr`.
- Logs in to the Reva CS3 gRPC gateway as OpenCloud's service account (`OC_SERVICE_ACCOUNT_ID`, `OC_SERVICE_ACCOUNT_SECRET`).
- Targets files by OpenCloud 9's canonical `ResourceID` (falling back to `FileRef` on older versions), so renames or moves during OCR hit the right file.
- Skips failed uploads, non-PDFs, direct filesystem watcher events (no executing user), disabled spaces, and its own uploads.
- Skips PDFs previously produced by `OCRmyPDF`, so scans without recognizable text are not reprocessed on backfill.
- Runs `ocrmypdf --output-type pdfa --tagged-pdf-mode ignore`:
  - exit `6` (page already has text), `8` (encrypted), and `2` (unreadable PDF) leave the file untouched, so born-digital and mixed PDFs are never rewritten;
  - `--tagged-pdf-mode ignore` processes tagged image-only PDFs from scanner apps while tagged office exports still stop at exit `6`.
- Uploads conditionally with `If-Match` on the pre-download ETag. Concurrent user edits, file locks, deletions, or quota limits drop the OCR write so user changes win.
- Retries transient gateway errors up to 5 times (1 minute apart). `ocrmypdf` failures are not retried.

## Docker Compose (`opencloud-compose`)

Copy [`compose/ocr.yml`](compose/ocr.yml) into your [`opencloud-compose`](https://github.com/opencloud-eu/opencloud-compose) directory.

1. Add service-account credentials and optional OCR settings to `.env`:

```dotenv
OC_SERVICE_ACCOUNT_ID=<uuidgen>
OC_SERVICE_ACCOUNT_SECRET=<random-secret>
OCR_LANGUAGES=deu+eng
OCR_JOBS=2
```

2. Append `ocr.yml` to `COMPOSE_FILE` in `.env` (for example `COMPOSE_FILE=docker-compose.yml:...:ocr.yml`) and start the stack:

```bash
docker compose up -d
```

`opencloud-ocr` shares OpenCloud's network namespace (`network_mode: "service:opencloud"`), keeping NATS (`127.0.0.1:9233`) and Reva gRPC (`127.0.0.1:9142`) on loopback with no exposed ports. The container image ships all Tesseract language packs (`eng`, `deu+eng`, `fra+eng`, and others).

To OCR PDFs uploaded before deploying `opencloud-ocr`:

```bash
docker compose exec opencloud-ocr /bin/opencloud-ocr backfill
```

## NixOS module

Add the flake input and import `nixosModules.default`:

```nix
{
  inputs.opencloud-ocr.url = "github:fosskar/opencloud-ocr";

  outputs = { nixpkgs, opencloud-ocr, ... }: {
    nixosConfigurations.host = nixpkgs.lib.nixosSystem {
      modules = [
        opencloud-ocr.nixosModules.default
        {
          services.opencloud-ocr = {
            enable = true;
            # envfile containing OC_SERVICE_ACCOUNT_ID and OC_SERVICE_ACCOUNT_SECRET
            credentialsFile = "/run/secrets/opencloud-ocr";
            languages = "deu+eng";
          };
        }
      ];
    };
  };
}
```

Backfill existing spaces on NixOS:

```bash
systemctl start opencloud-ocr-backfill.service
```

## Configuration

| Variable                    | Default                          | Description                                                                            |
| --------------------------- | -------------------------------- | -------------------------------------------------------------------------------------- |
| `OC_SERVICE_ACCOUNT_ID`     | none                             | OpenCloud service account UUID (when not using a credentials file).                    |
| `OC_SERVICE_ACCOUNT_SECRET` | none                             | OpenCloud service account secret (when not using a credentials file).                  |
| `OCR_CREDENTIALS_FILE`      | `$CREDENTIALS_DIRECTORY/envfile` | Path to `KEY=VALUE` file with `OC_SERVICE_ACCOUNT_ID` and `OC_SERVICE_ACCOUNT_SECRET`. |
| `OCR_LANGUAGES`             | `eng`                            | Language expression passed to `ocrmypdf --language` (for example `deu+eng`).           |
| `OCR_JOBS`                  | `2`                              | Thread limit passed to `ocrmypdf --jobs`.                                              |
| `OCR_NATS_URL`              | `nats://127.0.0.1:9233`          | OpenCloud NATS JetStream address.                                                      |
| `OCR_GATEWAY_ADDR`          | `127.0.0.1:9142`                 | OpenCloud Reva CS3 gRPC gateway address.                                               |
| `OC_INSECURE`               | `false`                          | Skip TLS verification on Reva HTTP data transfers (for self-signed local setups).      |

## License

MIT
