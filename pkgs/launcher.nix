{
  writeShellApplication,
  ianseo,
  php,
  mariadb,
  caddy,
  coreutils,
  gnugrep,
  iproute2,
}:

writeShellApplication {
  name = "ianseo";
  runtimeInputs = [
    php
    mariadb
    caddy
    coreutils
    gnugrep
    iproute2
  ];
  text = ''
    STATE="''${IANSEO_HOME:-''${XDG_DATA_HOME:-$HOME/.local/share}/ianseo}"
    PORT="''${IANSEO_PORT:-8080}"
    LISTEN="''${IANSEO_LISTEN:-0.0.0.0}"
    APP="$STATE/app"
    RUN="$STATE/run"
    LOG="$STATE/log"
    DB="$STATE/mysql"
    SOCK="$RUN/mysqld.sock"
    ME="$(id -un)"
    SRC="${ianseo}/share/ianseo"
    VERSION="$(cat "$SRC/.nix-version")"

    mkdir -p "$RUN" "$LOG" "$STATE/caddy"
    rm -f "$RUN"/*.sock "$RUN"/*.pid

    if [ ! -f "$APP/.nix-version" ] || [ "$(cat "$APP/.nix-version")" != "$VERSION" ]; then
      echo "Installation d'Ianseo $VERSION dans $APP"
      mkdir -p "$APP"
      cp -r --no-preserve=mode "$SRC/." "$APP/"
    fi

    pids=()
    cleanup() {
      echo "Arrêt d'Ianseo…"
      for pid in "''${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
      wait
    }
    trap cleanup EXIT INT TERM

    if [ ! -d "$DB/mysql" ]; then
      echo "Initialisation de la base MariaDB dans $DB"
      mariadb-install-db --datadir="$DB" --auth-root-authentication-method=socket \
        --auth-root-socket-user="$ME" --skip-test-db > "$LOG/mariadb-install.log" 2>&1
    fi

    mariadbd --no-defaults --datadir="$DB" --socket="$SOCK" --skip-networking \
      --pid-file="$RUN/mysqld.pid" --log-error="$LOG/mariadb.log" \
      --character-set-server=utf8mb4 --collation-server=utf8mb4_general_ci \
      --sql-mode=NO_ENGINE_SUBSTITUTION &
    pids+=("$!")
    for _ in $(seq 1 60); do
      [ -S "$SOCK" ] && mariadb-admin --socket="$SOCK" -u "$ME" ping > /dev/null 2>&1 && break
      sleep 0.5
    done
    if ! mariadb-admin --socket="$SOCK" -u "$ME" ping > /dev/null 2>&1; then
      echo "MariaDB n'a pas démarré, voir $LOG/mariadb.log" >&2
      exit 1
    fi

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

    echo
    echo "Ianseo $VERSION est lancé : http://localhost:$PORT/"
    if [ "$LISTEN" = "0.0.0.0" ]; then
      for ip in $(ip -4 -o addr show scope global 2>/dev/null | grep -o 'inet [0-9.]*' | cut -d' ' -f2); do
        echo "  sur le réseau local (tablettes, écrans) : http://$ip:$PORT/"
      done
    fi
    echo "Données : $STATE — Ctrl+C pour arrêter."
    wait -n "''${pids[@]}"
  '';
}
