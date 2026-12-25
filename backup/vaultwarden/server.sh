#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer.
# Usage: server.sh OUTPUT_FILE OWNER
# Writes a tar.gz of /srv/docker/vaultwarden, owned by OWNER. Vaultwarden is
# stopped while the files are copied, so the SQLite database is consistent.
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"
DIR=/srv/docker/vaultwarden

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

cd "$DIR"
echo "==> Stopping Vaultwarden"
docker compose stop
trap 'echo "==> Starting Vaultwarden"; docker compose start' EXIT

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --directory=/ srv/docker/vaultwarden
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
