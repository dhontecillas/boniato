#!/usr/bin/env bash
# Makes this Linux computer trust Caddy's local CA on boniato, so that
# https://vw.boniato.ln (and any other "tls internal" site) is accepted.
# Run as your normal user (NOT with sudo; it asks for sudo when needed):
#   ./trust-boniato-ca.sh
#
# Linux has several certificate stores; it adds the CA to all it finds:
#   - the system store         curl, wget, most command line tools
#   - ~/.pki/nssdb             Chrome, Chromium, Brave, Bitwarden desktop app
#   - every Firefox profile    Firefox (it does not use the system store)
# Run it again after creating a new Firefox profile. Restart the browsers.
set -euo pipefail

URL="${CA_URL:-http://www.boniato.ln/boniato-ca.crt}"
NAME="boniato local CA"

if [[ $EUID -eq 0 ]]; then
    echo "Run as your normal user, not root: the browser stores are in your home." >&2
    exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CRT="$TMP/boniato-ca.crt"

echo "==> Downloading $URL"
curl -fsS --max-time 10 "$URL" -o "$CRT"
openssl x509 -in "$CRT" -noout >/dev/null 2>&1 || { echo "Not a certificate: $URL" >&2; exit 1; }

echo
openssl x509 -in "$CRT" -noout -subject -enddate -fingerprint -sha256 | sed 's/^/    /'
echo
echo "It was downloaded over plain HTTP: compare the SHA256 fingerprint with the"
echo "one printed by install/caddy/install.sh (or, on boniato:"
echo "  sudo openssl x509 -noout -fingerprint -sha256 -in /srv/docker/caddy/data/caddy/pki/authorities/local/root.crt )"
read -rp "Does it match? Trust it? [y/N] " answer
[[ "$answer" == [yY]* ]] || { echo "Nothing installed."; exit 1; }

echo "==> System store"
if [[ -d /usr/local/share/ca-certificates ]] && command -v update-ca-certificates >/dev/null; then
    # Debian, Ubuntu
    sudo install -m 0644 "$CRT" /usr/local/share/ca-certificates/boniato-ca.crt
    sudo update-ca-certificates >/dev/null
elif command -v trust >/dev/null; then
    # Arch, Fedora (p11-kit)
    sudo trust anchor --store "$CRT"
else
    echo "    unknown distribution: add $URL to the system store by hand"
fi

echo "==> Browser stores (NSS)"
if ! command -v certutil >/dev/null; then
    echo "    installing certutil"
    if   command -v apt-get >/dev/null; then sudo apt-get install -y libnss3-tools >/dev/null
    elif command -v pacman  >/dev/null; then sudo pacman -S --needed --noconfirm nss >/dev/null
    elif command -v dnf     >/dev/null; then sudo dnf install -y nss-tools >/dev/null
    fi
fi
if command -v certutil >/dev/null; then
    dbs=()
    # Chrome/Chromium/Electron apps share ~/.pki/nssdb; create it if missing.
    if [[ ! -f "$HOME/.pki/nssdb/cert9.db" ]]; then
        mkdir -p "$HOME/.pki/nssdb"
        certutil -N -d "sql:$HOME/.pki/nssdb" --empty-password
    fi
    dbs+=("$HOME/.pki/nssdb")
    # Firefox (deb, snap, flatpak) and snap Chromium profiles.
    while IFS= read -r db; do
        dbs+=("$(dirname "$db")")
    done < <(find "$HOME/.mozilla/firefox" \
                  "$HOME/snap/firefox/common/.mozilla/firefox" \
                  "$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox" \
                  "$HOME/snap/chromium/current/.pki/nssdb" \
                  -maxdepth 2 -name cert9.db 2>/dev/null)
    for db in "${dbs[@]}"; do
        certutil -D -d "sql:$db" -n "$NAME" 2>/dev/null || true
        certutil -A -d "sql:$db" -n "$NAME" -t "C,," -i "$CRT"
        echo "    $db"
    done
else
    echo "    certutil not available: browsers will not trust the CA" >&2
fi

echo
echo "Done. Restart your browsers, then open https://vw.boniato.ln"
