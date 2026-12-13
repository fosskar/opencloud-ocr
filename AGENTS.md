# opencloud-ocr

## verification

```bash
nix develop -c go test ./...
nix fmt
nix build --no-link -L .#checks.x86_64-linux.{opencloud-ocr,image,formatting,compose,nixos-module}
```

- `go` is provided by `devShells.default`, not the host `PATH`.
- Skip `nix flake check` on `x86_64-linux` hosts with `aarch64-linux` `binfmt` enabled, because `checks` spans both architectures and compiles the `aarch64-linux` Go and NixOS test closures under QEMU.

## rules & invariants

- Stay headless on internal NATS JetStream and Reva CS3 gRPC. Do not add an HTTP API, OpenCloud File Action Web Extension, or Node/Vue frontend (rejected to avoid reverse-proxy exposure, per-user auth checks over the unrestricted service account, and Web SDK churn).
- Keep `main.go` limited to CLI wiring and keep logic in `internal/ocr/`.
- Limit direct Go dependencies to `go-cs3apis`, `nats.go`, and `grpc`, and limit flake inputs to `nixpkgs` and `nixbot` (skip `flake-parts` and `treefmt-nix`). Keep Nix evaluation IFD-free (`nixbot` evaluates with `iets eval-jobs`).
- `nix/package.nix` filters `src` through `lib.fileset.toSource` (`go.mod`, `go.sum`, `main.go`, `internal`). Add any new top-level Go path to `fileset` or Nix sandbox builds will miss it even when local `go test` passes. Update `vendorHash` whenever `go.mod` or `go.sum` changes.
- `nix/image.nix` uses `dockerTools.streamLayeredImage` (executing `./result` streams a docker archive to stdout) with `Entrypoint` pointing to `lib.getExe opencloud-ocr` and `PATH` in `config.Env`. Do not add `opencloud-ocr` to `contents` or assume `/bin/opencloud-ocr` exists in the image.
- `compose/ocr.yml` relies on `network_mode: "service:opencloud"` so unauthenticated NATS (`9233`) and Reva (`9142`) stay bound to `127.0.0.1` (`checks.<system>.compose` asserts this).
- In `internal/ocr/event.go`, keep OpenCloud 9's `ResourceID` ahead of the legacy `FileRef` fallback, and keep both the `ExecutingUser` and `serviceAccountID` skip guards (they block POSIX watcher assimilation noise and infinite self-upload loops).
- In `internal/ocr/process.go`, keep pre-download `If-Match` ETag uploads and post-OCR Reva token re-authentication so concurrent user edits win and multi-minute `ocrmypdf` runs do not hit expired tokens.

## releases

Bump `version` in both `nix/package.nix` and `compose/ocr.yml` (`OCR_DOCKER_TAG` default). After `nixbot` builds `main` green, `nix/effects.nix` creates tag `v<version>`, which triggers `.github/workflows/release.yml` to push multi-arch OCI manifests (`:<version>`, `:v<version>`, `:latest`) to `ghcr.io/fosskar/opencloud-ocr` and create the GitHub Release.
