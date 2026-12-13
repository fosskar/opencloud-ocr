{
  dockerTools,
  opencloud-ocr,
  cacert,
}:
dockerTools.streamLayeredImage {
  name = "ghcr.io/fosskar/opencloud-ocr";
  tag = opencloud-ocr.version;

  contents = [
    opencloud-ocr
    cacert
  ];

  extraCommands = ''
    mkdir -m 1777 tmp
  '';

  config = {
    Entrypoint = [ "/bin/opencloud-ocr" ];
    User = "1000:1000";
    Env = [
      "SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt"
      "TMPDIR=/tmp"
    ];
  };
}
