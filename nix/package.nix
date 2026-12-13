{
  lib,
  buildGoModule,
  makeWrapper,
  ocrmypdf,
  src,
}:
buildGoModule {
  pname = "opencloud-ocr";
  # single source of truth for releases; nix/effects.nix and release.yml read it
  version = "0.1.1";

  inherit src;

  vendorHash = "sha256-AJyJqrJRCdWp4PjNimvtu0L/fpgFy9Pe4c2l+oKV6Ng=";

  subPackages = [ "cmd/opencloud-ocr" ];

  # subPackages scopes checkPhase too; unset so go test covers internal/ocr
  preCheck = ''
    unset subPackages
  '';

  ldflags = [
    "-s"
    "-w"
  ];

  env.CGO_ENABLED = "0";

  nativeBuildInputs = [ makeWrapper ];

  postInstall = ''
    wrapProgram $out/bin/opencloud-ocr --prefix PATH : ${lib.makeBinPath [ ocrmypdf ]}
  '';

  meta = {
    description = "Background PDF/A OCR daemon for OpenCloud";
    homepage = "https://github.com/fosskar/opencloud-ocr";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "opencloud-ocr";
  };
}
