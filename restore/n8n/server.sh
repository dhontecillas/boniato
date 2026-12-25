#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
# Replaces /srv/docker/n8n/data with the one in ARCHIVE (and puts back
# compose.yaml and .env), then starts n8n again.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
DIR=/srv/docker/n8n

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ ! -f "$DIR/compose.yaml" ]]; then
    echo "n8n is not installed. Run install/n8n/install.sh first." >&2
    exit 1
fi

cd "$DIR"
echo "==> Stopping n8n"
docker compose down

echo "==> Replacing $DIR/data"
# Remove the current data first: a fresh install has its own database and
# encryption key, and leftovers mixed with the backup would not work.
rm -rf "$DIR/data"
tar --extract --gzip --file "$ARCHIVE" --same-permissions --same-owner --directory=/

echo "==> Starting n8n"
docker compose up -d
for _ in $(seq 1 90); do
    if curl -fsS --max-time 2 http://127.0.0.1:5678/healthz >/dev/null 2>&1; then
        echo "Done. n8n is up with the restored data."
        exit 0
    fi
    sleep 2
done
echo "!! n8n did not start; see: cd $DIR && docker compose logs" >&2
exit 1
