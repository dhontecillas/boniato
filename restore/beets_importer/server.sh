#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
#
# Replaces /srv/docker/beets_importer/data and .env with the ones in ARCHIVE,
# then starts the service again. beets_importer must be installed already.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
DIR=/srv/docker/beets_importer
CONTAINER=beets_importer

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ ! -f "$DIR/compose.yaml" ]]; then
    echo "beets_importer is not installed. Run ./install/beets_importer/install.sh first." >&2
    exit 1
fi
# (grep without -q: with pipefail, an early exit would make tar fail.)
if ! tar --list --gzip --file "$ARCHIVE" | grep -x 'data/library.db' >/dev/null; then
    echo "$ARCHIVE is not a beets_importer backup (no data/library.db)." >&2
    exit 1
fi
cd "$DIR"

echo "==> Stopping beets_importer"
docker compose down

echo "==> Replacing data/ and .env"
if [[ -f .env ]]; then
    cp -p .env .env.before-restore
    echo "    current .env kept as .env.before-restore"
fi
# The user and group of THIS install: dropbin's uid may differ on a rebuilt
# server, and the backup's ids would leave the service unable to write.
puid="$(sed -n 's/^PUID=//p' .env.before-restore 2>/dev/null)"
pgid="$(sed -n 's/^PGID=//p' .env.before-restore 2>/dev/null)"
rm -rf data
tar --extract --gzip --file "$ARCHIVE" --directory="$DIR" \
    --same-permissions --same-owner --numeric-owner
if [[ -n "$puid" && -n "$pgid" ]]; then
    sed -i -e "s/^PUID=.*/PUID=$puid/" -e "s/^PGID=.*/PGID=$pgid/" .env
fi
set -a; . ./.env; set +a
chown -R "$PUID:$PGID" data
echo "    service runs as $PUID:$PGID"

# The restored .env decides where the share is: check it before starting
# (docker would create missing folders owned by root).
for d in "$INBOX_DIR" "$MUSIC_DIR"; do
    if [[ ! -d "$d" ]] || ! setpriv --reuid="$PUID" --regid="$PGID" --clear-groups test -w "$d" -a -x "$d"; then
        echo "!! $d (from the restored .env) is missing or not writable by $PUID:$PGID." >&2
        echo "   Restore the Samba share first (restore/samba) or fix $DIR/.env," >&2
        echo "   then run ./install/beets_importer/install.sh." >&2
        exit 1
    fi
done

echo "==> Starting beets_importer"
docker compose up -d
for _ in $(seq 1 20); do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" == true ]]; then
        echo "Done. beets_importer is running with the restored library."
        exit 0
    fi
    sleep 1
done
echo "!! beets_importer is not running; see: docker logs $CONTAINER" >&2
exit 1
