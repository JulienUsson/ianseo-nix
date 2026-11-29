{
  description = "I@nseo, logiciel de gestion de compétitions de tir à l'arc, packagé pour Nix";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = pkg: nixpkgs.lib.getName pkg == "ianseo";
        };
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f (pkgsFor system));
    in
    {
      packages = forAllSystems (pkgs: rec {
        ianseo = pkgs.callPackage ./pkgs/ianseo.nix { };
        php = pkgs.callPackage ./pkgs/php.nix { };
        launcher = pkgs.callPackage ./pkgs/launcher.nix { inherit ianseo php; };
        default = launcher;
      });

      apps = forAllSystems (
        pkgs:
        let
          bin = name: "${self.packages.${pkgs.stdenv.hostPlatform.system}.launcher}/bin/${name}";
        in
        {
          default = {
            type = "app";
            program = bin "ianseo";
            meta.description = "Lance Ianseo en local (MariaDB, PHP-FPM et Caddy)";
          };
          backup = {
            type = "app";
            program = bin "ianseo-backup";
            meta.description = "Sauvegarde la base Ianseo dans un fichier .sql.gz";
          };
          restore = {
            type = "app";
            program = bin "ianseo-restore";
            meta.description = "Restaure la base Ianseo depuis une sauvegarde";
          };
        }
      );

      nixosModules.default = import ./module.nix self;

      checks = forAllSystems (pkgs: {
        launcher = self.packages.${pkgs.stdenv.hostPlatform.system}.launcher;
        module = (nixpkgs.lib.nixosSystem {
          inherit (pkgs.stdenv.hostPlatform) system;
          modules = [
            self.nixosModules.default
            {
              services.ianseo.enable = true;
              boot.loader.grub.enable = false;
              fileSystems."/".device = "/dev/null";
              system.stateVersion = "25.11";
            }
          ];
        }).config.system.build.toplevel;
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-rfc-style);
    };
}
