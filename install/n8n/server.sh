#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR      (FILES_DIR: copy of install/n8n/files)
#
#   /srv/docker/n8n/compose.yaml           from files/compose.yaml
#   /srv/docker/n8n/.env                   timezone (created once)
#   /srv/docker/n8n/data/                  everything n8n stores
#   /srv/docker/caddy/conf/sites/n8n.caddy from files/n8n.caddy
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR}"
DIR=/srv/docker/n8n
CADDY_SITES=/srv/docker/caddy/conf/sites
# The n8n image runs as the "node" user, uid/gid 1000.
N8N_UID=1000

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi
if [[ ! -d "$CADDY_SITES" ]]; then
    echo "Caddy is not installed. Run install/caddy/install.sh first." >&2
    exit 1
fi

# Waits until URL answers (n8n takes a while to start, longer on first run
# and after upgrades, when it migrates its database).
wait_for() {
    local url="$1" host="$2"
    for _ in $(seq 1 90); do
        if curl -fsS --max-time 2 -H "Host: $host" "$url" >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    return 1
}

echo "==> Installing configuration in $DIR"
mkdir -p "$DIR/data"
chown "$N8N_UID:$N8N_UID" "$DIR/data"
chmod 700 "$DIR/data"
install -m 0644 "$FILES/compose.yaml" "$DIR/compose.yaml"
if [[ ! -f "$DIR/.env" ]]; then
    tz="$(timedatectl show --property=Timezone --value 2>/dev/null || true)"
    tz="${tz:-UTC}"
    printf 'GENERIC_TIMEZONE=%s\nTZ=%s\n' "$tz" "$tz" > "$DIR/.env"
    chmod 600 "$DIR/.env"
    echo "    timezone: $tz"
fi

echo "==> Starting n8n"
cd "$DIR"
docker compose pull --quiet
docker compose up -d

echo "==> Waiting for n8n to answer on 127.0.0.1:5678"
if ! wait_for http://127.0.0.1:5678/healthz localhost; then
    echo "!! n8n did not start; see: cd $DIR && docker compose logs" >&2
    exit 1
fi

echo "==> Adding n8n.boniato.ln to Caddy"
install -m 0644 "$FILES/n8n.caddy" "$CADDY_SITES/n8n.caddy"
docker exec caddy caddy reload --config /etc/caddy/Caddyfile

echo "==> Testing http://n8n.boniato.ln through Caddy"
if wait_for http://127.0.0.1/healthz n8n.boniato.ln; then
    echo "    OK"
else
    echo "!! Caddy does not reach n8n; see: docker logs caddy" >&2
    exit 1
fi

echo
echo "Done. Open http://n8n.boniato.ln and create the owner account."
