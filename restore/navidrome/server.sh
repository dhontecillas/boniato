#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
#
# Replaces Navidrome's data/ and .env with the ones in ARCHIVE, then starts it
# again. Navidrome must be installed already (install/navidrome/install.sh):
# its folder is found through the "navidrome" container.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
CONTAINER=navidrome

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
    echo "There is no '$CONTAINER' container. Run ./install/navidrome/install.sh first." >&2
    exit 1
fi
# (grep without -q: with pipefail, an early exit would make tar fail.)
if ! tar --list --gzip --file "$ARCHIVE" | grep -x 'data/navidrome.db' >/dev/null; then
    echo "$ARCHIVE is not a Navidrome backup (no data/navidrome.db)." >&2
    exit 1
fi

DIR="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$CONTAINER")"
if [[ -z "$DIR" || ! ( -f "$DIR/compose.yaml" || -f "$DIR/docker-compose.yml" ) ]]; then
    echo "Cannot find Navidrome's folder (compose working folder: '$DIR')." >&2
    exit 1
fi
echo "==> Navidrome folder: $DIR"
cd "$DIR"

echo "==> Stopping Navidrome"
docker compose down

echo "==> Replacing data/ and .env"
if [[ -f .env ]]; then
    cp -p .env .env.before-restore
    echo "    current .env kept as .env.before-restore"
fi
# Remove the current data first: leftovers of a fresh install's database
# (e.g. its -wal file) mixed with the backup would not work.
rm -rf data
tar --extract --gzip --file "$ARCHIVE" --directory="$DIR" \
    --same-permissions --same-owner --numeric-owner

# The restored .env decides where the music is. If that folder is missing,
# Docker would create an empty one owned by root and the library would be empty.
# Asked to docker compose itself, so it is read exactly as compose will.
music="$(docker compose config 2>/dev/null |
    awk '$1 == "source:" {src = $2} $1 == "target:" && $2 == "/music" {print src; exit}')"
if [[ -z "$music" || ! -d "$music" ]]; then
    echo "!! The music folder in the restored .env ($music) does not exist." >&2
    echo "   Restore the Samba share first (restore/samba), or fix MUSIC_DIR in $DIR/.env," >&2
    echo "   then: cd $DIR && docker compose up -d" >&2
    exit 1
fi

echo "==> Starting Navidrome"
docker compose up -d
port="$(docker port "$CONTAINER" 4533/tcp | head -n 1)"
port="${port##*:}"
for _ in $(seq 1 60); do
    if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$port/ping"; then
        echo "Done. Navidrome is up with the restored data (port $port)."
        exit 0
    fi
    sleep 1
done
echo "!! Navidrome did not answer; see: cd $DIR && docker compose logs navidrome" >&2
exit 1
