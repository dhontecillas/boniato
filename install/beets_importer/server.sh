#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR TAG  (FILES_DIR: copy of install/beets_importer/files;
#                                  TAG: image tag, a hash of files/image/)
#
#   /srv/docker/beets_importer/compose.yaml        from files/compose.yaml
#   /srv/docker/beets_importer/.env                settings (created once)
#   /srv/docker/beets_importer/.env.example        current defaults (reference)
#   /srv/docker/beets_importer/config/config.yaml  beets config (directory = MUSIC_DIR)
#   /srv/docker/beets_importer/data/               beets library, import log
#   INBOX_DIR, INBOX_DIR/tagging, INBOX_DIR/not_imported   in the Samba share
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR TAG}"
TAG="${2:?usage: server.sh FILES_DIR TAG}"
REGISTRY=127.0.0.1:5000
REPO=beets_importer
DIR=/srv/docker/beets_importer
CONTAINER=beets_importer
SAMBA_USER=dropbin
SAMBA_GROUP=sambashare

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    echo "Docker (with compose) is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi
if ! id -u "$SAMBA_USER" >/dev/null 2>&1 || ! getent group "$SAMBA_GROUP" >/dev/null; then
    echo "User '$SAMBA_USER' or group '$SAMBA_GROUP' missing. Install Samba first (install/samba/install.sh)." >&2
    exit 1
fi
[[ "$TAG" =~ ^[0-9a-f]{12}$ ]] || { echo "Bad image tag: $TAG" >&2; exit 1; }

echo "==> Looking for $REPO:$TAG in the registry ($REGISTRY)"
if ! curl -sf -o /dev/null "http://$REGISTRY/v2/"; then
    echo "The registry does not answer on $REGISTRY. Install it first (install/registry/install.sh)." >&2
    exit 1
fi
code="$(curl -s -o /dev/null -w '%{http_code}' -I \
    -H 'Accept: application/vnd.oci.image.index.v1+json' \
    -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
    "http://$REGISTRY/v2/$REPO/manifests/$TAG")"
if [[ "$code" != 200 ]]; then
    echo "The registry has no $REPO:$TAG (HTTP $code): the image of the current" >&2
    echo "files/image/ was not built yet. On your computer, run:" >&2
    echo "  ./install/beets_importer/build.sh" >&2
    exit 1
fi

echo "==> Installing files in $DIR"
install -d -m 0755 "$DIR" "$DIR/config"
sed "s|@IMAGE_TAG@|$TAG|" "$FILES/compose.yaml" > "$DIR/compose.yaml"
chmod 0644 "$DIR/compose.yaml"
install -m 0644 "$FILES/.env.example" "$DIR/.env.example"
# Left by older installs, which built the image on boniato.
rm -rf "$DIR/image"
if [[ ! -f "$DIR/.env" ]]; then
    install -m 0600 "$FILES/.env.example" "$DIR/.env"
    sed -i -e "s/^PUID=.*/PUID=$(id -u "$SAMBA_USER")/" \
           -e "s/^PGID=.*/PGID=$(getent group "$SAMBA_GROUP" | cut -d: -f3)/" "$DIR/.env"
    echo "    created $DIR/.env with the default settings"
else
    echo "    keeping $DIR/.env"
fi

cd "$DIR"
set -a; . ./.env; set +a
for v in SAMBA_SHARE_DIR INBOX_DIR MUSIC_DIR CHECK_INTERVAL SETTLE_TIME PUID PGID; do
    [[ -n "${!v:-}" ]] || { echo "$v is not set in $DIR/.env" >&2; exit 1; }
done
if [[ "$PUID" == 0 || "$PGID" == 0 ]]; then
    echo "PUID/PGID are 0 in $DIR/.env: set them to the ids of $SAMBA_USER and $SAMBA_GROUP." >&2
    exit 1
fi
for d in "$INBOX_DIR" "$MUSIC_DIR"; do
    case "$d/" in
        "${SAMBA_SHARE_DIR%/}"/?*) ;;
        *) echo "$d must be inside SAMBA_SHARE_DIR ($SAMBA_SHARE_DIR): fix $DIR/.env." >&2; exit 1 ;;
    esac
done
if [[ ! -d "$SAMBA_SHARE_DIR" ]]; then
    echo "$SAMBA_SHARE_DIR does not exist. Install Samba first (install/samba/install.sh)," >&2
    echo "or fix SAMBA_SHARE_DIR in $DIR/.env." >&2
    exit 1
fi

echo "==> Checking the share folders"
# Created like folders made through Samba: share's owner and group, mode 2775.
owner="$(stat -c %u "$SAMBA_SHARE_DIR")" group="$(stat -c %g "$SAMBA_SHARE_DIR")"
for d in "$MUSIC_DIR" "$INBOX_DIR" "$INBOX_DIR/tagging" "$INBOX_DIR/not_imported"; do
    if [[ ! -d "$d" ]]; then
        install -d -o "$owner" -g "$group" -m 2775 "$d"
        echo "    created $d"
    fi
done
for d in "$INBOX_DIR" "$MUSIC_DIR"; do
    if ! setpriv --reuid="$PUID" --regid="$PGID" --clear-groups test -w "$d" -a -x "$d"; then
        echo "!! User $PUID:$PGID cannot write in $d (owner $(stat -c %U:%G "$d"), mode $(stat -c %a "$d"))." >&2
        exit 1
    fi
done

sed "s|^directory: .*|directory: $MUSIC_DIR|" "$FILES/config.yaml" > "$DIR/config/config.yaml"
chmod 0644 "$DIR/config/config.yaml"
install -d -o "$PUID" -g "$PGID" -m 0750 "$DIR/data"
chown -R "$PUID:$PGID" "$DIR/data"

echo "==> Pulling $REPO:$TAG and starting the service"
docker compose pull --quiet
docker compose up -d --remove-orphans
# The image older installs built on boniato.
docker image rm beets_importer:local >/dev/null 2>&1 || true

echo "==> Checking that it keeps running"
ok=
for _ in $(seq 1 20); do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" == true ]]; then
        restarts="$(docker inspect -f '{{.RestartCount}}' "$CONTAINER")"
        sleep 5
        if [[ "$(docker inspect -f '{{.State.Running}} {{.RestartCount}}' "$CONTAINER")" == "true $restarts" ]]; then
            ok=1
            break
        fi
    fi
    sleep 1
done
if [[ -z "$ok" ]]; then
    echo "!! beets_importer is not running; see: docker logs $CONTAINER" >&2
    exit 1
fi

echo
echo "Done. beets_importer checks the inbox every $CHECK_INTERVAL."
echo "  Drop music in:  $INBOX_DIR  (the \"inbox_music\" folder of the Samba share)"
echo "  Results in:     $MUSIC_DIR, unimported files in $INBOX_DIR/not_imported"
echo "  Logs:           docker logs -f $CONTAINER    ($DIR/data/import.log for beets' decisions)"
echo "  Settings:       $DIR/.env  (edit, then run install.sh again)"
