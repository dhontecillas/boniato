#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer.
# Usage: server.sh OUTPUT_FILE OWNER
#
# Writes a tar.gz with Navidrome's data/ (without data/cache) and .env, owned
# by OWNER. The music folder is never included. Navidrome is stopped while the
# files are copied, so its SQLite database is not copied mid-write.
#
# The folder (/srv/docker/navidrome, from install/navidrome/install.sh) is
# found through the "navidrome" container: its compose working folder and the
# host folder mounted as /data. So older installs elsewhere work too.
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"
CONTAINER=navidrome

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
    echo "There is no '$CONTAINER' container. Is Navidrome installed (install/navidrome/install.sh)?" >&2
    exit 1
fi

mount_source() {
    docker inspect --format "{{range .Mounts}}{{if eq .Destination \"$1\"}}{{.Source}}{{end}}{{end}}" "$CONTAINER"
}
DIR="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$CONTAINER")"
DATA="$(mount_source /data)"
MUSIC="$(mount_source /music)"
if [[ -z "$DIR" || "$DATA" != "$DIR/data" || ! -d "$DATA" ]]; then
    echo "Unexpected layout: compose folder '$DIR', /data mounted from '$DATA'." >&2
    echo "Expected /data to be the data/ folder next to compose.yaml." >&2
    exit 1
fi
case "$MUSIC/" in
    "$DIR"/*) echo "The music folder ($MUSIC) is inside $DIR: refusing to risk backing it up." >&2; exit 1 ;;
esac

echo "==> Navidrome folder: $DIR"
echo "    music (not backed up): ${MUSIC:-none}"

files=(data)
[[ -f "$DIR/.env" ]] && files+=(.env)

if [[ "$(docker inspect --format '{{.State.Running}}' "$CONTAINER")" == true ]]; then
    echo "==> Stopping Navidrome"
    docker stop "$CONTAINER" >/dev/null
    trap 'echo "==> Starting Navidrome"; docker start "$CONTAINER" >/dev/null' EXIT
fi

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --directory="$DIR" --numeric-owner \
    --exclude=data/cache "${files[@]}"
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
