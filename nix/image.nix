{
  lib,
  dockerTools,
  opencloud-ocr,
}:
let
  nss = dockerTools.fakeNss.override {
    extraPasswdLines = [ "opencloud-ocr:x:1000:1000::/tmp:/sbin/nologin" ];
    extraGroupLines = [ "opencloud-ocr:x:1000:" ];
  };
in
dockerTools.streamLayeredImage {
  name = "ghcr.io/fosskar/opencloud-ocr";
  tag = opencloud-ocr.version;

  contents = [
    dockerTools.caCertificates
    nss
  ];

  extraCommands = ''
    mkdir -m 1777 tmp
  '';

  config = {
    Entrypoint = [ (lib.getExe opencloud-ocr) ];
    User = "1000:1000";
    Env = [
      "PATH=${lib.makeBinPath [ opencloud-ocr ]}"
      "TMPDIR=/tmp"
    ];
    Labels = {
      "org.opencontainers.image.title" = "opencloud-ocr";
      "org.opencontainers.image.description" = opencloud-ocr.meta.description;
      "org.opencontainers.image.source" = opencloud-ocr.meta.homepage;
      "org.opencontainers.image.version" = opencloud-ocr.version;
      "org.opencontainers.image.licenses" = "MIT";
    };
  };
}
