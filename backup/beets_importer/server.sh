#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer.
# Usage: server.sh OUTPUT_FILE OWNER
#
# Writes a tar.gz with /srv/docker/beets_importer/data and .env, owned by
# OWNER. The container is stopped while copying, so the beets database is not
# copied mid-write (and no import is running).
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"
DIR=/srv/docker/beets_importer
CONTAINER=beets_importer

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ ! -d "$DIR/data" ]]; then
    echo "$DIR/data does not exist. Is beets_importer installed (install/beets_importer/install.sh)?" >&2
    exit 1
fi

files=(data)
[[ -f "$DIR/.env" ]] && files+=(.env)

if [[ "$(docker inspect --format '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" == true ]]; then
    # An import in progress is finished first (up to stop_grace_period, 2 min).
    echo "==> Stopping beets_importer"
    docker stop "$CONTAINER" >/dev/null
    trap 'echo "==> Starting beets_importer"; docker start "$CONTAINER" >/dev/null' EXIT
fi

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --directory="$DIR" --numeric-owner "${files[@]}"
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
