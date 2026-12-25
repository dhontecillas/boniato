#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
# Usage: server.sh FILES_DIR      (FILES_DIR: copy of install/caddy/files,
#                                  plus www/ca/ with the CA trust scripts)
#
#   /srv/docker/caddy/compose.yaml     from files/compose.yaml
#   /srv/docker/caddy/conf/            from files/conf (Caddyfile, sites/)
#   /srv/docker/caddy/{data,config}    Caddy's own state, including the local
#                                      CA (created on Caddy's first start)
#   /var/www/caddy/                    static site of www.boniato.ln:
#     index.html                       instructions to trust the CA, made from
#                                      files/www/index.html.tmpl (overwritten)
#     boniato-ca.crt                   the CA certificate (public part only)
#     ca/trust-boniato-ca.{sh,ps1}     scripts from clients/caddy
#     helloworld.html                  test page, only added if missing
set -euo pipefail

FILES="${1:?usage: server.sh FILES_DIR}"
DIR=/srv/docker/caddy
WWW=/var/www/caddy

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi

# Ports 80 (HTTP) and 443 (HTTPS) must be free, unless it is Caddy itself
# (when re-running).
for port in 80 443; do
    if ss -Htlnp "sport = :$port" | grep -v caddy | grep -q .; then
        echo "!! Something else is already listening on port $port:" >&2
        ss -tlnp "sport = :$port" >&2
        exit 1
    fi
done

echo "==> Installing configuration in $DIR"
mkdir -p "$DIR/conf/sites" "$DIR/data" "$DIR/config"
install -m 0644 "$FILES/compose.yaml" "$DIR/compose.yaml"
install -m 0644 "$FILES/conf/Caddyfile" "$DIR/conf/Caddyfile"
# Sites from the repository; site files added on the server are kept.
for f in "$FILES"/conf/sites/*.caddy; do
    install -m 0644 "$f" "$DIR/conf/sites/"
done

echo "==> Static site in $WWW"
mkdir -p "$WWW"
chmod 755 "$WWW"
if [[ ! -e "$WWW/helloworld.html" ]]; then
    install -m 0644 "$FILES/www/helloworld.html" "$WWW/helloworld.html"
fi

echo "==> Checking the Caddyfile"
cd "$DIR"
docker compose pull --quiet
docker compose run --rm --no-deps caddy caddy validate --config /etc/caddy/Caddyfile

echo "==> Starting Caddy"
docker compose up -d
# "up -d" does not notice changes in conf/ (it is a mounted folder): reload
# so a re-run applies the new configuration without restarting.
sleep 2
docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile

echo "==> Publishing the local CA on http://www.boniato.ln"
CA_CERT="$DIR/data/caddy/pki/authorities/local/root.crt"
for _ in $(seq 1 15); do [[ -f "$CA_CERT" ]] && break; sleep 1; done
if [[ ! -f "$CA_CERT" ]]; then
    echo "!! Caddy did not create its local CA; see: docker logs caddy" >&2
    exit 1
fi
# Only the certificate: the CA's private key (root.key) stays in data/.
install -m 0644 "$CA_CERT" "$WWW/boniato-ca.crt"
install -d -m 0755 "$WWW/ca"
install -m 0644 "$FILES/www/ca/trust-boniato-ca.sh" "$FILES/www/ca/trust-boniato-ca.ps1" "$WWW/ca/"
subject="$(openssl x509 -in "$CA_CERT" -noout -subject | sed 's/^subject= *//')"
fingerprint="$(openssl x509 -in "$CA_CERT" -noout -fingerprint -sha256 | cut -d= -f2)"
notafter="$(openssl x509 -in "$CA_CERT" -noout -enddate | cut -d= -f2)"
sed -e "s|@@SUBJECT@@|$subject|" -e "s|@@FINGERPRINT@@|$fingerprint|" -e "s|@@NOTAFTER@@|$notafter|" \
    "$FILES/www/index.html.tmpl" > "$WWW/index.html"
chmod 0644 "$WWW/index.html"

echo "==> Testing http://www.boniato.ln on the server"
if curl -fsS --max-time 5 -H 'Host: www.boniato.ln' http://127.0.0.1/ | grep -q "$fingerprint"; then
    echo "    OK"
else
    echo "!! the page did not load; see: cd $DIR && docker compose logs" >&2
    exit 1
fi

echo
echo "Done. Devices can trust the local CA from http://www.boniato.ln"
echo "Its fingerprint, to compare with the one they show:"
echo "    $fingerprint"
