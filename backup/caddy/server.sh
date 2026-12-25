#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer.
# Usage: server.sh OUTPUT_FILE OWNER
# Writes a tar.gz of /srv/docker/caddy and /var/www/caddy, owned by OWNER.
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --directory=/ srv/docker/caddy var/www/caddy
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
