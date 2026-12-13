{
  lib,
  buildGoModule,
  makeWrapper,
  ocrmypdf,
}:
buildGoModule {
  pname = "opencloud-ocr";
  # single source of truth for releases; nix/effects.nix and release.yml read it
  version = "0.1.1";

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../go.mod
      ../go.sum
      ../main.go
      ../internal
    ];
  };

  vendorHash = "sha256-AJyJqrJRCdWp4PjNimvtu0L/fpgFy9Pe4c2l+oKV6Ng=";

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
