#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR      (FILES_DIR: copy of install/navidrome/files)
#
#   /srv/docker/navidrome/compose.yaml   from files/compose.yaml
#   /srv/docker/navidrome/.env.example   from files/.env.example (reference)
#   /srv/docker/navidrome/.env           settings (created once from .env.example)
#   /srv/docker/navidrome/data/          database, cache, covers (owner PUID:PGID)
# The music folder (MUSIC_DIR in .env, in the Samba share) is mounted read-only.
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR}"
DIR=/srv/docker/navidrome
CONTAINER=navidrome

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    echo "Docker (with compose) is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi

# A Navidrome started from somewhere else (the old install.sh ran from a copy
# of the repo on the server) would clash with this one: same name and port.
if docker inspect "$CONTAINER" >/dev/null 2>&1; then
    old="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$CONTAINER")"
    if [[ "$old" != "$DIR" ]]; then
        echo "A '$CONTAINER' container already runs from ${old:-an unknown folder}, not from $DIR." >&2
        echo "To move it here, keeping users and playlists:" >&2
        echo "  1. On your computer: ./backup/navidrome/backup.sh" >&2
        echo "  2. On boniato:       cd $old && sudo docker compose down" >&2
        echo "  3. On your computer: ./install/navidrome/install.sh" >&2
        echo "                       ./restore/navidrome/restore.sh ARCHIVE" >&2
        echo "  (see \"Moving an old install\" in install/navidrome/README.md)" >&2
        exit 1
    fi
fi

echo "==> Installing configuration in $DIR"
install -d -m 0755 "$DIR"
install -m 0644 "$FILES/compose.yaml" "$DIR/compose.yaml"
install -m 0644 "$FILES/.env.example" "$DIR/.env.example"
if [[ ! -f "$DIR/.env" ]]; then
    install -m 0600 "$FILES/.env.example" "$DIR/.env"
    echo "    created $DIR/.env with the default settings"
else
    echo "    keeping $DIR/.env"
fi

# The settings, read as docker compose reads them.
cd "$DIR"
set -a; . ./.env; set +a
for v in SERVER_IP HTTP_PORT MUSIC_DIR PUID PGID; do
    [[ -n "${!v:-}" ]] || { echo "$v is not set in $DIR/.env" >&2; exit 1; }
done

echo "==> Checking the music folder $MUSIC_DIR"
if [[ ! -d "$MUSIC_DIR" ]]; then
    parent="$(dirname "$MUSIC_DIR")"
    if [[ ! -d "$parent" ]]; then
        echo "$parent does not exist. Install Samba first (install/samba/install.sh)," >&2
        echo "or fix SAMBA_SHARE_DIR / MUSIC_DIR in $DIR/.env." >&2
        exit 1
    fi
    # Same owner and group as the share, writable through Samba.
    install -d -o "$(stat -c %u "$parent")" -g "$(stat -c %g "$parent")" -m 2775 "$MUSIC_DIR"
    echo "    created it (owner $(stat -c %U:%G "$MUSIC_DIR"), mode 2775)"
fi
as_navidrome() { setpriv --reuid="$PUID" --regid="$PGID" --clear-groups "$@"; }
if ! as_navidrome test -r "$MUSIC_DIR" -a -x "$MUSIC_DIR"; then
    echo "!! User $PUID:$PGID cannot read $MUSIC_DIR (owner $(stat -c %U:%G "$MUSIC_DIR"), mode $(stat -c %a "$MUSIC_DIR"))." >&2
    echo "   Fix its permissions or PUID/PGID in $DIR/.env." >&2
    exit 1
fi
unreadable="$(as_navidrome find "$MUSIC_DIR" ! -readable -print -quit 2>/dev/null || true)"
if [[ -n "$unreadable" ]]; then
    echo "    warning: user $PUID:$PGID cannot read some files, e.g. $unreadable"
    echo "    (list them: sudo setpriv --reuid=$PUID --regid=$PGID --clear-groups find $MUSIC_DIR ! -readable)"
fi

if ! ip -4 addr show | grep "inet ${SERVER_IP}/" >/dev/null; then
    echo "    warning: this machine does not have the IP ${SERVER_IP} (SERVER_IP in .env)"
fi
running="$(docker ps --filter "name=^${CONTAINER}\$" --format '{{.Names}}')"
if [[ -z "$running" ]] && ss -lntH | awk '{print $4}' | grep -E "[:.]${HTTP_PORT}\$" >/dev/null; then
    echo "Port ${HTTP_PORT} is already in use. Change HTTP_PORT in $DIR/.env." >&2
    exit 1
fi

install -d -o "$PUID" -g "$PGID" -m 0750 "$DIR/data"
# Keep data/ owned by PUID:PGID if they were changed in .env.
chown -R "$PUID:$PGID" "$DIR/data"

echo "==> Starting Navidrome"
docker compose pull --quiet
docker compose up -d --remove-orphans

echo "==> Waiting for Navidrome on 127.0.0.1:${HTTP_PORT}"
for _ in $(seq 1 60); do
    if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:${HTTP_PORT}/ping"; then
        echo
        echo "Done."
        echo "  Web UI and apps: http://${SERVER_IP}:${HTTP_PORT}  (create the admin user on the first visit)"
        echo "  Music folder:    ${MUSIC_DIR}  (the \"music\" folder of the Samba share)"
        echo "  Settings:        $DIR/.env  (edit, then run install.sh again)"
        exit 0
    fi
    sleep 1
done
echo "!! Navidrome did not answer; see: cd $DIR && docker compose logs navidrome" >&2
exit 1
