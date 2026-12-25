#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR      (FILES_DIR: copy of install/registry/files,
#                                  plus registry.env when credentials are given)
#
#   /srv/docker/registry/compose.yaml   from files/compose.yaml (registry + UI)
#   /srv/docker/registry/.env           S3 credentials and HTTP secret (mode 600)
#   /srv/docker/caddy/conf/sites/registry.caddy
#                                       https://registry.boniato.ln, with the
#                                       UI user and its password hash
#
# The registry keeps nothing on boniato: the images are in the S3 bucket.
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR}"
DIR=/srv/docker/registry
PORT=5000
UI_PORT=5080
URL="http://127.0.0.1:$PORT"
HOST=registry.boniato.ln
CADDY_DIR=/srv/docker/caddy
SITE="$CADDY_DIR/conf/sites/registry.caddy"
CA_CERT="$CADDY_DIR/data/caddy/pki/authorities/local/root.crt"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi
if [[ ! -d "$CADDY_DIR/conf/sites" ]] || ! grep -q 'skip_install_trust' "$CADDY_DIR/conf/Caddyfile"; then
    echo "Caddy (with its local CA) is not installed. Run install/caddy/install.sh first." >&2
    exit 1
fi
if [[ ! -f "$FILES/registry.env" && ! -f "$DIR/.env" ]]; then
    echo "No S3 credentials yet: run  ./install/registry/install.sh CREDENTIALS_FILE" >&2
    exit 1
fi
# The ports must be free, or already ours.
for p in "$PORT:registry" "$UI_PORT:registry-ui"; do
    port="${p%%:*}" name="${p#*:}"
    if ss -Htln "sport = :$port" | grep -q . &&
        [[ "$(docker ps --filter name="^$name\$" --format '{{.Names}}')" != "$name" ]]; then
        echo "Port $port is already in use:" >&2
        ss -Htlnp "sport = :$port" >&2
        exit 1
    fi
done

wait_for() {
    local url="$1"; shift
    for _ in $(seq 1 30); do
        curl -fsS --max-time 2 "$@" "$url" >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

echo "==> Installing configuration in $DIR"
install -d -m 0700 "$DIR"
install -m 0644 "$FILES/compose.yaml" "$DIR/compose.yaml"
if [[ -f "$FILES/registry.env" ]]; then
    # Keep the HTTP secret across reinstalls; create one the first time. The
    # registry only uses it for uploads, which read-only mode refuses anyway,
    # but it warns at startup without one.
    secret="$(sed -n "s/^REGISTRY_HTTP_SECRET='\(.*\)'$/\1/p" "$DIR/.env" 2>/dev/null || true)"
    secret="${secret:-$(openssl rand -hex 32)}"
    umask 077
    { cat "$FILES/registry.env"; echo "REGISTRY_HTTP_SECRET='$secret'"; } > "$DIR/.env.new"
    mv "$DIR/.env.new" "$DIR/.env"
    umask 022
    echo "    S3 credentials updated"
fi
chmod 600 "$DIR/.env"

echo "==> Starting the registry and its UI"
cd "$DIR"
docker compose pull --quiet
docker compose up -d --force-recreate --remove-orphans

echo "==> Waiting for the registry on 127.0.0.1:$PORT"
if ! wait_for "$URL/v2/"; then
    echo "!! The registry did not start; see: cd $DIR && docker compose logs registry" >&2
    exit 1
fi

echo "==> Reading the bucket (checks the S3 credentials)"
if ! catalog="$(curl -fsS --max-time 30 "$URL/v2/_catalog?n=1000")"; then
    echo "!! The registry cannot read the bucket. Wrong key, region or bucket?" >&2
    docker compose logs --tail 20 registry >&2
    exit 1
fi
repos="$(printf '%s' "$catalog" | sed 's/.*"repositories":\[\(.*\)\].*/\1/' | tr -d '"' | tr ',' ' ')"
for r in $repos; do
    tags="$(curl -fsS --max-time 30 "$URL/v2/$r/tags/list" | sed 's/.*"tags":\[\(.*\)\].*/\1/' | tr -d '"' | sed 's/,/, /g')"
    echo "    $r: $tags"
done
[[ -n "$repos" ]] || echo "    (the bucket has no images yet)"

echo "==> Checking that pushes are refused"
code="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/v2/readonly-check/blobs/uploads/")"
if [[ "$code" == 202 ]]; then
    echo "!! The registry accepted an upload: it is NOT read-only." >&2
    exit 1
fi
echo "    refused (HTTP $code)"

echo "==> Waiting for the UI on 127.0.0.1:$UI_PORT"
if ! wait_for "http://127.0.0.1:$UI_PORT/v2/"; then
    echo "!! The UI did not start; see: cd $DIR && docker compose logs ui" >&2
    exit 1
fi

# The UI's user and password. Asked the first time only: the bcrypt hash is
# kept in the Caddy site file. To change them, delete that file and run the
# install again.
ui_user="" ui_hash="" ui_pass=""
if [[ -f "$SITE" ]]; then
    read -r ui_user ui_hash < <(awk '/basic_auth/ {getline; print $1, $2; exit}' "$SITE")
fi
if [[ -z "$ui_user" || -z "$ui_hash" || "$ui_hash" != \$2* ]]; then
    echo "==> Choose the user and password for https://$HOST"
    while true; do
        read -rp "    User [admin]: " ui_user
        ui_user="${ui_user:-admin}"
        [[ "$ui_user" =~ ^[A-Za-z0-9._-]+$ ]] && break
        echo "    Only letters, digits, '.', '_' and '-'."
    done
    while true; do
        read -rsp "    Password: " ui_pass; echo
        read -rsp "    Password again: " pass2; echo
        if [[ -z "$ui_pass" ]]; then
            echo "    The password can't be empty."
        elif [[ "$ui_pass" != "$pass2" ]]; then
            echo "    They don't match."
        else
            break
        fi
    done
    unset pass2
    # Hashed by Caddy itself (bcrypt), reading the password from stdin so it
    # never appears on a command line.
    ui_hash="$(printf '%s\n' "$ui_pass" | docker exec -i caddy caddy hash-password)"
    [[ "$ui_hash" == \$2* ]] || { echo "!! Could not hash the password." >&2; exit 1; }
else
    echo "==> Keeping the UI user '$ui_user' (delete $SITE to change it)"
fi

echo "==> Adding https://$HOST to Caddy"
site="$(cat "$FILES/registry.caddy")"
site="${site//@@USER@@/$ui_user}"
site="${site//@@HASH@@/$ui_hash}"
printf '%s\n' "$site" > "$SITE.new"
chmod 644 "$SITE.new"
mv "$SITE.new" "$SITE"
docker exec caddy caddy reload --config /etc/caddy/Caddyfile
if [[ ! -f "$CA_CERT" ]]; then
    echo "!! Caddy has no local CA; run install/caddy/install.sh again." >&2
    exit 1
fi

echo "==> Testing https://$HOST through Caddy"
via_caddy=(--cacert "$CA_CERT" --resolve "$HOST:443:127.0.0.1")
# Caddy issues the certificate right after the reload: retry for a while.
for _ in $(seq 1 30); do
    code="$(curl -s -o /dev/null -w '%{http_code}' "${via_caddy[@]}" "https://$HOST/" || true)"
    [[ "$code" == 000 ]] || break
    sleep 1
done
if [[ "$code" != 401 ]]; then
    echo "!! Expected 401 without a password, got $code; see: docker logs caddy" >&2
    exit 1
fi
echo "    without password: refused (401)"
if [[ -n "$ui_pass" ]]; then
    # The Authorization header goes through stdin (-H @-), not the command line.
    auth="Authorization: Basic $(printf '%s:%s' "$ui_user" "$ui_pass" | base64 -w0)"
    if printf '%s\n' "$auth" | curl -fsS -o /dev/null -H @- "${via_caddy[@]}" "https://$HOST/v2/_catalog"; then
        echo "    with password: OK"
    else
        echo "!! The password does not work through Caddy; see: docker logs caddy" >&2
        exit 1
    fi
    unset auth ui_pass
fi

echo
echo "Done."
echo "  On boniato:   docker pull localhost:$PORT/<repository>:<tag>"
echo "  In a browser: https://$HOST  (user '$ui_user'; the device must trust"
echo "                Caddy's local CA: see http://www.boniato.ln)"
