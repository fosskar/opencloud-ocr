{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.opencloud-ocr;

  isLoopback =
    addr:
    let
      stripped = lib.removePrefix "nats://" addr;
    in
    lib.hasPrefix "127." stripped
    || lib.hasPrefix "[::1]" stripped
    || lib.hasPrefix "localhost" stripped;

  environment = {
    OCR_NATS_URL = cfg.natsUrl;
    OCR_GATEWAY_ADDR = cfg.gatewayAddress;
    OCR_LANGUAGES = cfg.languages;
    OCR_JOBS = toString cfg.jobs;
  }
  // lib.optionalAttrs cfg.insecureTLS {
    OC_INSECURE = "true";
  };

  serviceConfig = {
    LoadCredential = "envfile:${cfg.credentialsFile}";
    Nice = 19;
    IOSchedulingClass = "idle";
    CPUQuota = cfg.cpuQuota;
    MemoryHigh = cfg.memoryHigh;
    MemoryMax = cfg.memoryMax;

    DynamicUser = true;
    UMask = "0077";
    CapabilityBoundingSet = "";
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    LockPersonality = true;
    RestrictRealtime = true;
    RestrictNamespaces = true;
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
    ];
    SystemCallArchitectures = "native";
    SystemCallFilter = [ "@system-service" ];
  }
  // lib.optionalAttrs cfg.restrictToLocalhost {
    IPAddressAllow = "localhost";
    IPAddressDeny = "any";
  };

  colocatedUnits = lib.optional config.services.opencloud.enable "opencloud.service";
in
{
  options.services.opencloud-ocr = {
    enable = lib.mkEnableOption "background PDF/A OCR daemon for OpenCloud";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "inputs.opencloud-ocr.packages.${pkgs.stdenv.hostPlatform.system}.default";
      description = "The opencloud-ocr package to run.";
    };

    credentialsFile = lib.mkOption {
      type = lib.types.path;
      description = "Environment file containing OC_SERVICE_ACCOUNT_ID and OC_SERVICE_ACCOUNT_SECRET, loaded via systemd LoadCredential.";
    };

    languages = lib.mkOption {
      type = lib.types.str;
      default = "eng";
      example = "deu+eng";
      description = "Tesseract language expression passed to ocrmypdf --language.";
    };

    jobs = lib.mkOption {
      type = lib.types.ints.positive;
      default = 2;
      description = "Maximum parallel threads passed to ocrmypdf --jobs.";
    };

    natsUrl = lib.mkOption {
      type = lib.types.str;
      default = "nats://127.0.0.1:9233";
      description = "OpenCloud NATS JetStream URL.";
    };

    gatewayAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:9142";
      description = "OpenCloud Reva CS3 gRPC gateway address.";
    };

    insecureTLS = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Skip TLS certificate verification on Reva HTTP data transfers.";
    };

    restrictToLocalhost = lib.mkOption {
      type = lib.types.bool;
      default = isLoopback cfg.natsUrl && isLoopback cfg.gatewayAddress;
      defaultText = lib.literalExpression "isLoopback cfg.natsUrl && isLoopback cfg.gatewayAddress";
      description = "Restrict unit socket traffic to localhost (IPAddressAllow=localhost).";
    };

    cpuQuota = lib.mkOption {
      type = lib.types.str;
      default = "200%";
      description = "systemd CPUQuota for OCR workers.";
    };

    memoryHigh = lib.mkOption {
      type = lib.types.str;
      default = "1G";
      description = "systemd MemoryHigh throttle threshold.";
    };

    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = "2G";
      description = "systemd MemoryMax hard limit.";
    };

    backfillService.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Define a manual opencloud-ocr-backfill.service oneshot unit for existing files.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services = {
      opencloud-ocr = {
        description = "OCR scanned PDFs uploaded to OpenCloud";
        after = [ "network.target" ] ++ colocatedUnits;
        requires = colocatedUnits;
        wantedBy = [ "multi-user.target" ];
        inherit environment;
        serviceConfig = serviceConfig // {
          ExecStart = lib.getExe cfg.package;
          Restart = "on-failure";
          RestartSec = 30;
        };
      };
    }
    // lib.optionalAttrs cfg.backfillService.enable {
      opencloud-ocr-backfill = {
        description = "OCR scanned PDFs already stored in OpenCloud";
        after = [ "network.target" ] ++ colocatedUnits;
        requires = colocatedUnits;
        # prevent nixos-rebuild from restarting or blocking on a running backfill
        restartIfChanged = false;
        inherit environment;
        serviceConfig = serviceConfig // {
          Type = "oneshot";
          ExecStart = "${lib.getExe cfg.package} backfill";
        };
      };
    };
  };
}
