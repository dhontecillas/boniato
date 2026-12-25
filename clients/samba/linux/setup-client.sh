#!/usr/bin/env bash
# Sets up a Linux computer to mount the boniato share automatically whenever
# the server is reachable. Run from this folder with sudo:
#   sudo ./setup-client.sh
# Re-running it is safe; it keeps an existing config and credentials file.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

echo "==> Installing cifs-utils"
if   command -v pacman  >/dev/null; then pacman -S --needed --noconfirm cifs-utils
elif command -v apt-get >/dev/null; then apt-get install -y cifs-utils
elif command -v dnf     >/dev/null; then dnf install -y cifs-utils
else echo "Install cifs-utils with your package manager, then re-run." >&2; exit 1
fi

echo "==> Configuration: /etc/boniato-share.conf"
if [[ ! -f /etc/boniato-share.conf ]]; then
    sed "s/^LOCAL_USER=/LOCAL_USER=${SUDO_USER:-}/" \
        "$HERE/boniato-share.conf.example" > /etc/boniato-share.conf
    echo "    created; edit it if the server name or share differ."
else
    echo "    exists, keeping it."
fi
# shellcheck source=/dev/null
. /etc/boniato-share.conf

echo "==> Credentials: $CREDENTIALS"
if [[ ! -f "$CREDENTIALS" ]]; then
    read -rp "    Samba user on boniato [dropbin]: " smb_user
    smb_user="${smb_user:-dropbin}"
    read -rsp "    Samba password: " smb_pass; echo
    mkdir -p "$(dirname "$CREDENTIALS")"
    umask 077
    printf 'username=%s\npassword=%s\n' "$smb_user" "$smb_pass" > "$CREDENTIALS"
    chmod 600 "$CREDENTIALS"
else
    echo "    exists, keeping it."
fi

echo "==> Installing script and systemd units"
install -m 0755 "$HERE/boniato-share.sh"      /usr/local/bin/boniato-share.sh
install -m 0644 "$HERE/boniato-share.service" /etc/systemd/system/boniato-share.service
install -m 0644 "$HERE/boniato-share.timer"   /etc/systemd/system/boniato-share.timer
if [[ -d /etc/NetworkManager/dispatcher.d ]]; then
    install -m 0755 "$HERE/90-boniato-share" /etc/NetworkManager/dispatcher.d/90-boniato-share
    echo "    NetworkManager hook installed (reacts immediately to network changes)."
fi
systemctl daemon-reload
systemctl enable --now boniato-share.timer

echo "==> Checking now"
/usr/local/bin/boniato-share.sh check || true
/usr/local/bin/boniato-share.sh status
