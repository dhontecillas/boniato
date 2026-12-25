#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
# Replaces /srv/docker/vaultwarden/data (and compose.yaml, .env) with the ones
# in ARCHIVE, then starts Vaultwarden again.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
DIR=/srv/docker/vaultwarden

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ ! -f "$DIR/compose.yaml" ]]; then
    echo "Vaultwarden is not installed. Run install/vaultwarden/install.sh first." >&2
    exit 1
fi

cd "$DIR"
echo "==> Stopping Vaultwarden"
docker compose down

echo "==> Replacing $DIR/data"
# Remove the fresh install's data first: its database and keys must not mix
# with the ones from the backup.
rm -rf "$DIR/data"
tar --extract --gzip --file "$ARCHIVE" --same-permissions --same-owner --directory=/

echo "==> Starting Vaultwarden"
docker compose up -d
for _ in $(seq 1 60); do
    if curl -fsS --max-time 2 http://127.0.0.1:8222/alive >/dev/null 2>&1; then
        echo "Done. Vaultwarden is up with the restored data."
        exit 0
    fi
    sleep 2
done
echo "!! Vaultwarden did not start; see: cd $DIR && docker compose logs" >&2
exit 1
