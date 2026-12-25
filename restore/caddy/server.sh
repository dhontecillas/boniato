#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
# Puts back /srv/docker/caddy and /var/www/caddy from ARCHIVE and restarts
# Caddy with the restored configuration. Files not in the archive are kept.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
DIR=/srv/docker/caddy

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ ! -f "$DIR/compose.yaml" ]]; then
    echo "Caddy is not installed. Run install/caddy/install.sh first." >&2
    exit 1
fi

echo "==> Restoring $DIR and /var/www/caddy"
cd "$DIR"
docker compose down
tar --extract --gzip --file "$ARCHIVE" --same-permissions --directory=/
docker compose run --rm --no-deps caddy caddy validate --config /etc/caddy/Caddyfile
docker compose up -d
docker compose ps
