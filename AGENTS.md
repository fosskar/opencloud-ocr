# opencloud-ocr

Background OCR companion daemon for OpenCloud. Listens to `events.UploadReady` on OpenCloud's NATS JetStream `main-queue`, runs `ocrmypdf --output-type pdfa` on scanned PDFs without text, and uploads the searchable PDF back as a new file version over Reva CS3 gRPC with `If-Match` concurrency control.

## layout

- `main.go`: CLI entrypoint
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
nix develop -c go test ./...
nix fmt
nix build --no-link -L .#checks.x86_64-linux.{opencloud-ocr,image,formatting,compose,nixos-module}
```

Avoid `nix flake check` on `x86_64-linux` hosts with `aarch64-linux` `binfmt` enabled, because `nix flake check` compiles the `aarch64-linux` check suite and NixOS test closure under QEMU.

## constraints

- Keep the daemon headless on internal NATS and Reva gRPC only. An HTTP API and OpenCloud File Action Web Extension were rejected to avoid reverse-proxy exposure, per-user token checks over the unrestricted service account, and a Node/Vue build chain.
- `nix/package.nix` filters `src` with `lib.fileset.toSource` (`go.mod`, `go.sum`, `main.go`, `internal`). Add any new top-level Go path there or Nix sandbox builds will miss it, and update `vendorHash` whenever `go.mod` or `go.sum` changes.
- Limit flake inputs to `nixpkgs` and `nixbot` (skip `flake-parts` and `treefmt-nix`), and keep evaluation IFD-free (`nixbot` evaluates with `iets eval-jobs`).
- `nix/image.nix` sets `Entrypoint` to the store path (`lib.getExe opencloud-ocr`) with `PATH`, not `/bin/opencloud-ocr`. Do not re-add `opencloud-ocr` to `contents`.
- `compose/ocr.yml` uses `network_mode: "service:opencloud"` so NATS (`9233`) and Reva (`9142`) stay on `127.0.0.1` (`checks.<system>.compose` enforces this).
- Preserve both `ResourceID` (OpenCloud 9 canonical node ID) and the legacy `FileRef` fallback in `internal/ocr/event.go`, and never remove the `ExecutingUser` or `serviceAccountID` skip guards (they prevent POSIX watcher noise and infinite self-upload loops).

## releases

Bump `version` in `nix/package.nix` and `compose/ocr.yml`. Once `nixbot` builds `main` green, `nix/effects.nix` creates tag `v<version>`, which triggers `.github/workflows/release.yml` to publish `ghcr.io/fosskar/opencloud-ocr:<version>`, `v<version>`, and `latest`, plus the GitHub Release.
