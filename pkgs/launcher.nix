{
  lib,
  symlinkJoin,
  writeShellApplication,
  ianseo,
  php,
  mariadb,
  caddy,
  coreutils,
  findutils,
  gnugrep,
  gzip,
  iproute2,
}:

let
  runtimeInputs = [
    php
    mariadb
    caddy
    coreutils
    findutils
    gnugrep
    gzip
    iproute2
  ];

  common = ''
    STATE="''${IANSEO_HOME:-''${XDG_DATA_HOME:-$HOME/.local/share}/ianseo}"
    RUN="$STATE/run"
    LOG="$STATE/log"
    DB="$STATE/mysql"
    SOCK="$RUN/mysqld.sock"
    ME="$(id -un)"
    TMP_DB_PID=""

    db_alive() {
      [ -S "$1" ] && mariadb-admin --socket="$1" -u "$ME" ping > /dev/null 2>&1
    }

    start_db() {
      mariadbd --no-defaults --datadir="$DB" --socket="$1" --skip-networking \
        --pid-file="$2" --log-error="$LOG/mariadb.log" \
        --character-set-server=utf8mb4 --collation-server=utf8mb4_general_ci \
        --sql-mode=NO_ENGINE_SUBSTITUTION >> "$LOG/mariadb.log" 2>&1 &
      TMP_DB_PID="$!"
      for _ in $(seq 1 60); do
        db_alive "$1" && return 0
        kill -0 "$TMP_DB_PID" 2> /dev/null || break
        sleep 0.5
      done
      echo "MariaDB n'a pas démarré, voir $LOG/mariadb.log" >&2
      return 1
    }

    with_db() {
      if db_alive "$SOCK"; then
        DB_SOCK="$SOCK"
        return 0
      fi
      if [ ! -d "$DB/mysql" ]; then
        echo "Aucune base Ianseo dans $STATE : lancez d'abord « ianseo »." >&2
        exit 1
      fi
      mkdir -p "$LOG"
      TMP_RUN="$(mktemp -d)"
      DB_SOCK="$TMP_RUN/mysqld.sock"
      trap 'stop_tmp_db' EXIT
      start_db "$DB_SOCK" "$TMP_RUN/mysqld.pid"
    }

    stop_tmp_db() {
      if [ -n "$TMP_DB_PID" ]; then
        kill "$TMP_DB_PID" 2> /dev/null || true
        wait "$TMP_DB_PID" 2> /dev/null || true
        TMP_DB_PID=""
      fi
      if [ -n "''${TMP_RUN:-}" ]; then rm -rf "$TMP_RUN"; fi
    }
  '';

  backup = writeShellApplication {
    name = "ianseo-backup";
    inherit runtimeInputs;
    text = ''
      ${common}
      usage() {
        echo "Usage : ianseo-backup [DOSSIER] [--keep N]"
        echo "Sauvegarde la base Ianseo dans DOSSIER/ianseo-AAAA-MM-JJ-HHMMSS.sql.gz"
        echo "(par défaut \$IANSEO_BACKUP_DIR, sinon le dossier courant)."
        echo "--keep N garde seulement les N sauvegardes les plus récentes du dossier."
      }
      DEST="''${IANSEO_BACKUP_DIR:-.}"
      KEEP=""
      while [ $# -gt 0 ]; do
        case "$1" in
          -h | --help) usage; exit 0 ;;
          --keep) KEEP="$2"; shift 2 ;;
          *) DEST="$1"; shift ;;
        esac
      done
      mkdir -p "$DEST"
      with_db
      FILE="$DEST/ianseo-$(date +%Y-%m-%d-%H%M%S).sql.gz"
      mariadb-dump --socket="$DB_SOCK" -u "$ME" --single-transaction --default-character-set=utf8mb4 ianseo \
        | gzip > "$FILE.partiel"
      mv "$FILE.partiel" "$FILE"
      echo "Sauvegarde : $FILE ($(du -h "$FILE" | cut -f1))"
      if [ -n "$KEEP" ]; then
        find "$DEST" -maxdepth 1 -name 'ianseo-*.sql.gz' -printf '%f\n' | sort -r | tail -n +"$((KEEP + 1))" \
          | while read -r old; do rm -f "$DEST/$old"; done
      fi
    '';
  };

  restore = writeShellApplication {
    name = "ianseo-restore";
    inherit runtimeInputs;
    text = ''
      ${common}
      if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
        echo "Usage : ianseo-restore FICHIER [--oui]"
        echo "Remplace toute la base Ianseo par la sauvegarde FICHIER (.sql.gz ou .sql)."
        exit 0
      fi
      FILE="$1"
      if [ ! -f "$FILE" ]; then
        echo "Fichier introuvable : $FILE" >&2
        exit 1
      fi
      if [ "''${2:-}" != "--oui" ]; then
        echo "Toutes les compétitions actuelles d'Ianseo seront remplacées par $FILE."
        read -r -p "Continuer ? Tapez « oui » : " answer
        [ "$answer" = "oui" ] || { echo "Annulé."; exit 1; }
      fi
      with_db
      mariadb --socket="$DB_SOCK" -u "$ME" -e "DROP DATABASE IF EXISTS ianseo; CREATE DATABASE ianseo DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci; GRANT ALL PRIVILEGES ON ianseo.* TO 'ianseo'@'localhost';"
      case "$FILE" in
        *.gz) gzip -dc "$FILE" ;;
        *) cat "$FILE" ;;
      esac | mariadb --socket="$DB_SOCK" -u "$ME" ianseo
      echo "Base Ianseo restaurée depuis $FILE."
    '';
  };

  launcher = writeShellApplication {
    name = "ianseo";
    runtimeInputs = runtimeInputs ++ [ backup ];
    text = ''
      ${common}
      PORT="''${IANSEO_PORT:-8080}"
      LISTEN="''${IANSEO_LISTEN:-0.0.0.0}"
      BACKUP_DIR="''${IANSEO_BACKUP_DIR:-}"
      BACKUP_EVERY="''${IANSEO_BACKUP_INTERVAL:-15}"
      BACKUP_KEEP="''${IANSEO_BACKUP_KEEP:-48}"
      APP="$STATE/app"
      SRC="${ianseo}/share/ianseo"
      VERSION="$(cat "$SRC/.nix-version")"

      if db_alive "$SOCK"; then
        echo "Ianseo tourne déjà avec les données de $STATE." >&2
        exit 1
      fi

      mkdir -p "$RUN" "$LOG" "$STATE/caddy"
      rm -f "$RUN"/*.sock "$RUN"/*.pid

      if [ ! -f "$APP/.nix-version" ] || [ "$(cat "$APP/.nix-version")" != "$VERSION" ]; then
        echo "Installation d'Ianseo $VERSION dans $APP"
        mkdir -p "$APP"
        cp -r --no-preserve=mode "$SRC/." "$APP/"
      fi

      pids=()
      DB_PID=""
      cleanup() {
        trap - EXIT INT TERM
        echo "Arrêt d'Ianseo…"
        for pid in "''${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
        if [ -n "$BACKUP_DIR" ] && [ -n "$DB_PID" ]; then
          ianseo-backup "$BACKUP_DIR" --keep "$BACKUP_KEEP" || echo "Sauvegarde finale impossible" >&2
        fi
        if [ -n "$DB_PID" ]; then kill "$DB_PID" 2>/dev/null || true; fi
        wait
      }
      trap cleanup EXIT INT TERM

      if [ ! -d "$DB/mysql" ]; then
        echo "Initialisation de la base MariaDB dans $DB"
        mariadb-install-db --datadir="$DB" --auth-root-authentication-method=socket \
          --auth-root-socket-user="$ME" --skip-test-db > "$LOG/mariadb-install.log" 2>&1
      fi

      start_db "$SOCK" "$RUN/mysqld.pid"
      DB_PID="$TMP_DB_PID"
      TMP_DB_PID=""

      if [ ! -f "$STATE/db-password" ]; then
        (umask 077; head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' > "$STATE/db-password")
      fi
      PASS="$(cat "$STATE/db-password")"
      mariadb --socket="$SOCK" -u "$ME" <<SQL
      CREATE DATABASE IF NOT EXISTS ianseo DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
      CREATE USER IF NOT EXISTS 'ianseo'@'localhost' IDENTIFIED BY '$PASS';
      ALTER USER 'ianseo'@'localhost' IDENTIFIED BY '$PASS';
      GRANT ALL PRIVILEGES ON ianseo.* TO 'ianseo'@'localhost';
      SQL

      if [ "$(mariadb --socket="$SOCK" -u "$ME" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ianseo'")" = "0" ]; then
        echo "Création des tables Ianseo"
        mariadb --socket="$SOCK" -u "$ME" ianseo < "$APP/Install/install.sql"
      fi

      cat > "$APP/Common/config.inc.php" <<PHP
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

      cat > "$RUN/php-fpm.conf" <<FPM
      [global]
      pid = $RUN/php-fpm.pid
      error_log = $LOG/php-fpm.log
      daemonize = no

      [ianseo]
      listen = $RUN/php-fpm.sock
      pm = dynamic
      pm.max_children = 16
      pm.start_servers = 4
      pm.min_spare_servers = 2
      pm.max_spare_servers = 8
      env[PATH] = $PATH
      php_admin_value[mysqli.default_socket] = $SOCK
      php_admin_value[pdo_mysql.default_socket] = $SOCK
      php_admin_value[session.save_path] = $RUN
      php_admin_value[error_log] = $LOG/php.log
      FPM
      php-fpm --fpm-config "$RUN/php-fpm.conf" --nodaemonize &
      pids+=("$!")

      cat > "$RUN/Caddyfile" <<CADDY
      {
        admin off
        auto_https off
        persist_config off
        storage file_system $STATE/caddy
      }
      http://:$PORT {
        bind $LISTEN
        root * $APP
        php_fastcgi unix/$RUN/php-fpm.sock
        file_server
        log {
          output file $LOG/caddy.log
        }
      }
      CADDY
      XDG_DATA_HOME="$STATE/caddy" XDG_CONFIG_HOME="$STATE/caddy" \
        caddy run --config "$RUN/Caddyfile" --adapter caddyfile > "$LOG/caddy-stdout.log" 2>&1 &
      pids+=("$!")

      if [ -n "$BACKUP_DIR" ]; then
        ianseo-backup "$BACKUP_DIR" --keep "$BACKUP_KEEP" || echo "Sauvegarde impossible dans $BACKUP_DIR" >&2
        (
          trap 'kill "$timer" 2>/dev/null; exit 0' TERM
          while true; do
            sleep "$((BACKUP_EVERY * 60))" &
            timer="$!"
            wait "$timer"
            ianseo-backup "$BACKUP_DIR" --keep "$BACKUP_KEEP" > /dev/null || echo "Sauvegarde impossible dans $BACKUP_DIR" >&2
          done
        ) &
        pids+=("$!")
      fi

      echo
      echo "Ianseo $VERSION est lancé : http://localhost:$PORT/"
      if [ "$LISTEN" = "0.0.0.0" ]; then
        for ip in $(ip -4 -o addr show scope global 2>/dev/null | grep -o 'inet [0-9.]*' | cut -d' ' -f2); do
          echo "  sur le réseau local (tablettes, écrans) : http://$ip:$PORT/"
        done
      fi
      if [ -n "$BACKUP_DIR" ]; then echo "Sauvegarde automatique toutes les $BACKUP_EVERY min dans $BACKUP_DIR (et à l'arrêt)."; fi
      echo "Données : $STATE — Ctrl+C pour arrêter."
      wait -n "''${pids[@]}" "$DB_PID"
    '';
  };
in
symlinkJoin {
  name = "ianseo";
  paths = [
    launcher
    backup
    restore
  ];
  meta = {
    description = "Lance, sauvegarde et restaure Ianseo en local";
    mainProgram = "ianseo";
    platforms = lib.platforms.linux;
  };
}
