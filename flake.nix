{
  description = "opencloud-ocr: background PDF/A OCR daemon for OpenCloud";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixbot = {
      url = "github:Mic92/nixbot";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixbot,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      treefmtFor = forAllSystems (pkgs: pkgs.treefmt.withConfig ./nix/treefmt.nix);
    in
    {
      packages = forAllSystems (pkgs: rec {
        opencloud-ocr = pkgs.callPackage ./nix/package.nix { src = self.outPath; };
        default = opencloud-ocr;
        image = pkgs.callPackage ./nix/image.nix { inherit opencloud-ocr; };
      });

      nixosModules = {
        opencloud-ocr = import ./nix/nixos-module.nix { inherit self; };
        default = self.nixosModules.opencloud-ocr;
      };

      devShells = forAllSystems (pkgs: {
        default = pkgs.callPackage ./nix/devshell.nix {
          treefmt = treefmtFor.${pkgs.stdenv.hostPlatform.system};
        };
      });

      formatter = treefmtFor;

      herculesCI = import ./nix/effects.nix {
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        inherit nixbot;
        inherit (self.packages.x86_64-linux.default) version;
      };

      checks = forAllSystems (
        pkgs:
        let
          inherit (pkgs.stdenv.hostPlatform) system;
        in
        {
          formatting = treefmtFor.${system}.check self;
          inherit (self.packages.${system}) opencloud-ocr image;

          nixos-module =
            (lib.nixosSystem {
              inherit system;
              modules = [
                self.nixosModules.default
                {
                  boot.loader.grub.enable = false;
                  fileSystems."/" = {
                    device = "none";
                    fsType = "tmpfs";
                  };
                  system.stateVersion = "25.11";
                  services.opencloud-ocr = {
                    enable = true;
                    credentialsFile = "/run/secrets/opencloud-ocr";
                    languages = "deu+eng";
                  };
                }
              ];
            }).config.system.build.toplevel;

          compose =
            pkgs.runCommand "compose-check"
              {
                nativeBuildInputs = [ pkgs.yq-go ];
              }
              ''
                yq -e '.services.opencloud.environment.OC_SERVICE_ACCOUNT_ID' ${self.outPath}/compose/ocr.yml > /dev/null
                yq -e '.services."opencloud-ocr".network_mode == "service:opencloud"' ${self.outPath}/compose/ocr.yml > /dev/null
                touch $out
              '';
        }
      );
    };
}
