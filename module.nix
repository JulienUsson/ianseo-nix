self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.ianseo;
  system = pkgs.stdenv.hostPlatform.system;
  mysql = config.services.mysql.package;
  app = "${cfg.dataDir}/app";
in
{
  options.services.ianseo = {
    enable = lib.mkEnableOption "Ianseo, gestion de compétitions de tir à l'arc";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${system}.ianseo;
      description = "Paquet Ianseo à installer.";
    };

    phpPackage = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${system}.php;
      description = "PHP avec les extensions nécessaires à Ianseo.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 80;
      description = "Port HTTP d'Ianseo.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Ouvre le port dans le pare-feu, pour les tablettes et écrans du réseau local.";
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/ianseo";
      description = "Dossier où Ianseo est copié et peut écrire (configuration, photos, exports).";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.ianseo = {
      isSystemUser = true;
      group = "ianseo";
      home = cfg.dataDir;
    };
    users.groups.ianseo = { };
    users.users.${config.services.nginx.user}.extraGroups = [ "ianseo" ];

    services.mysql = {
      enable = true;
      package = lib.mkDefault pkgs.mariadb;
      settings.mysqld = {
        character-set-server = "utf8mb4";
        collation-server = "utf8mb4_general_ci";
        sql_mode = "NO_ENGINE_SUBSTITUTION";
      };
    };

    systemd.services.ianseo-setup = {
      description = "Installation et configuration d'Ianseo";
      wantedBy = [ "multi-user.target" ];
      after = [ "mysql.service" ];
      requires = [ "mysql.service" ];
      before = [ "phpfpm-ianseo.service" ];
      path = [
        mysql
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        SRC=${cfg.package}/share/ianseo
        mkdir -p ${app}
        if [ ! -f ${app}/.nix-version ] || [ "$(cat ${app}/.nix-version)" != "$(cat $SRC/.nix-version)" ]; then
          cp -r --no-preserve=mode $SRC/. ${app}/
        fi
        if [ ! -f ${cfg.dataDir}/db-password ]; then
          (umask 077; head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' > ${cfg.dataDir}/db-password)
        fi
        PASS="$(cat ${cfg.dataDir}/db-password)"
        mysql <<SQL
        CREATE DATABASE IF NOT EXISTS ianseo DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
        CREATE USER IF NOT EXISTS 'ianseo'@'localhost' IDENTIFIED BY '$PASS';
        ALTER USER 'ianseo'@'localhost' IDENTIFIED BY '$PASS';
        GRANT ALL PRIVILEGES ON ianseo.* TO 'ianseo'@'localhost';
        SQL
        if [ "$(mysql -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ianseo'")" = "0" ]; then
          mysql ianseo < ${app}/Install/install.sql
        fi
        cat > ${app}/Common/config.inc.php <<PHP
        <?php
        \$CFG->R_HOST = 'localhost';
        \$CFG->R_USER = 'ianseo';
        \$CFG->R_PASS = '$PASS';
        \$CFG->W_HOST = 'localhost';
        \$CFG->W_USER = 'ianseo';
        \$CFG->W_PASS = '$PASS';
        \$CFG->DB_NAME = 'ianseo';
        \$CFG->ROOT_DIR = '/';
        PHP
        chown -R ianseo:ianseo ${cfg.dataDir}
        chmod 750 ${cfg.dataDir}
        chmod 600 ${cfg.dataDir}/db-password
      '';
    };

    services.phpfpm.pools.ianseo = {
      user = "ianseo";
      group = "ianseo";
      phpPackage = cfg.phpPackage;
      phpOptions = ''
        mysqli.default_socket = /run/mysqld/mysqld.sock
        pdo_mysql.default_socket = /run/mysqld/mysqld.sock
      '';
      phpEnv.PATH = lib.makeBinPath [
        mysql
        pkgs.coreutils
      ];
      settings = {
        "listen.owner" = config.services.nginx.user;
        "listen.group" = config.services.nginx.group;
        "pm" = "dynamic";
        "pm.max_children" = 16;
        "pm.start_servers" = 4;
        "pm.min_spare_servers" = 2;
        "pm.max_spare_servers" = 8;
      };
    };

    systemd.services.phpfpm-ianseo = {
      after = [ "ianseo-setup.service" ];
      requires = [ "ianseo-setup.service" ];
    };

    services.nginx = {
      enable = true;
      virtualHosts.ianseo = {
        default = true;
        listen = [
          {
            addr = "0.0.0.0";
            port = cfg.port;
          }
          {
            addr = "[::]";
            port = cfg.port;
          }
        ];
        root = app;
        extraConfig = ''
          index index.php;
          client_max_body_size 64m;
        '';
        locations."~ \\.php$".extraConfig = ''
          fastcgi_split_path_info ^(.+\.php)(/.+)$;
          fastcgi_pass unix:${config.services.phpfpm.pools.ianseo.socket};
          include ${config.services.nginx.package}/conf/fastcgi.conf;
          fastcgi_read_timeout 300;
        '';
      };
    };

    networking.firewall.allowedTCPPorts = lib.optional cfg.openFirewall cfg.port;
  };
}
