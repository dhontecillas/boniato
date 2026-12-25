#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR      (FILES_DIR: copy of install/vaultwarden/files)
#
#   /srv/docker/vaultwarden/compose.yaml   from files/compose.yaml
#   /srv/docker/vaultwarden/.env           TZ and ADMIN_TOKEN (created once)
#   /srv/docker/vaultwarden/data/          everything Vaultwarden stores
#   /srv/docker/caddy/conf/sites/vaultwarden.caddy
# Caddy's local CA, and the page that tells devices how to trust it
# (http://www.boniato.ln), come from install/caddy.
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR}"
DIR=/srv/docker/vaultwarden
CADDY_DIR=/srv/docker/caddy
CA_CERT="$CADDY_DIR/data/caddy/pki/authorities/local/root.crt"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi
if [[ ! -d "$CADDY_DIR/conf/sites" ]]; then
    echo "Caddy is not installed. Run install/caddy/install.sh first." >&2
    exit 1
fi
if ! grep -q 'skip_install_trust' "$CADDY_DIR/conf/Caddyfile"; then
    echo "Caddy is older than the HTTPS support. Run install/caddy/install.sh again first." >&2
    exit 1
fi

wait_for() {   # URL [curl options...]
    local url="$1"; shift
    for _ in $(seq 1 60); do
        curl -fsS --max-time 2 "$@" "$url" >/dev/null 2>&1 && return 0
        sleep 2
    done
    return 1
}

echo "==> Installing configuration in $DIR"
mkdir -p "$DIR/data"
chmod 700 "$DIR/data"
install -m 0644 "$FILES/compose.yaml" "$DIR/compose.yaml"

if [[ ! -f "$DIR/.env" ]] || ! grep -q '^ADMIN_TOKEN=' "$DIR/.env"; then
    echo "==> Admin page password"
    echo "    The admin page (https://vw.boniato.ln/admin) is where you invite users"
    echo "    and change settings. Only an Argon2 hash of this password is stored."
    pacman -S --needed --noconfirm argon2 >/dev/null
    while true; do
        read -rsp "    Admin password: " pw1; echo
        read -rsp "    Repeat it: " pw2; echo
        if [[ -z "$pw1" ]]; then echo "    Empty password, try again."
        elif [[ "$pw1" != "$pw2" ]]; then echo "    They don't match, try again."
        else break
        fi
    done
    # Same Argon2id parameters as Bitwarden's defaults (Vaultwarden wiki).
    hash="$(printf '%s' "$pw1" | argon2 "$(openssl rand -base64 32)" -e -id -k 65540 -t 3 -p 4)"
    unset pw1 pw2
    tz="$(timedatectl show --property=Timezone --value 2>/dev/null || true)"
    # Single quotes: the hash contains "$", which compose would expand.
    printf "TZ=%s\nADMIN_TOKEN='%s'\n" "${tz:-UTC}" "$hash" > "$DIR/.env"
    chmod 600 "$DIR/.env"
fi

echo "==> Starting Vaultwarden"
cd "$DIR"
docker compose pull --quiet
docker compose up -d
if ! wait_for http://127.0.0.1:8222/alive; then
    echo "!! Vaultwarden did not start; see: cd $DIR && docker compose logs" >&2
    exit 1
fi

echo "==> Adding https://vw.boniato.ln to Caddy"
install -m 0644 "$FILES/vaultwarden.caddy" "$CADDY_DIR/conf/sites/vaultwarden.caddy"
docker exec caddy caddy reload --config /etc/caddy/Caddyfile

if [[ ! -f "$CA_CERT" ]]; then
    echo "!! Caddy has no local CA; run install/caddy/install.sh again." >&2
    exit 1
fi

echo "==> Testing https://vw.boniato.ln through Caddy"
if wait_for https://vw.boniato.ln/alive --cacert "$CA_CERT" --resolve vw.boniato.ln:443:127.0.0.1; then
    echo "    OK"
else
    echo "!! Caddy does not serve vw.boniato.ln; see: docker logs caddy" >&2
    exit 1
fi

echo
echo "Done. Before using https://vw.boniato.ln, make each device trust Caddy's"
echo "local CA: instructions on http://www.boniato.ln. Fingerprint:"
echo "    $(openssl x509 -in "$CA_CERT" -noout -fingerprint -sha256 | cut -d= -f2)"
echo
echo "Then: https://vw.boniato.ln/admin -> Users -> Invite user (your email),"
echo "and create that account at https://vw.boniato.ln (\"Create account\")."
