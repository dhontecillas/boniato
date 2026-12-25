#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer.
# Usage: server.sh OUTPUT_FILE OWNER
# Writes a tar.gz of /srv/docker/n8n, owned by OWNER. n8n is stopped while
# the files are copied, so the SQLite database is not copied mid-write.
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"
DIR=/srv/docker/n8n

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

cd "$DIR"
echo "==> Stopping n8n"
docker compose stop
trap 'echo "==> Starting n8n"; docker compose start' EXIT

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --directory=/ srv/docker/n8n
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
