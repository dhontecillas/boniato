#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
#
# Installs Samba and sets up the "dropbin" share:
#   - folder /srv/samba/dropbin
#   - user "dropbin": a system user that cannot log in (no shell, locked
#     password). It only exists to own the files and to log in to Samba,
#     with its own Samba password, set below.
#   - group "sambashare": the users allowed to open the share.
set -euo pipefail

SHARE_NAME=dropbin
SHARE_PATH=/srv/samba/dropbin
SHARE_GROUP=sambashare
SAMBA_USER=dropbin

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

echo "==> Installing packages"
pacman -S --needed --noconfirm samba

echo "==> Creating group '$SHARE_GROUP' and user '$SAMBA_USER'"
getent group "$SHARE_GROUP" >/dev/null || groupadd --system "$SHARE_GROUP"
if ! id "$SAMBA_USER" &>/dev/null; then
    useradd --system --no-create-home --home-dir "$SHARE_PATH" \
        --shell /usr/bin/nologin --gid "$SHARE_GROUP" "$SAMBA_USER"
fi
usermod -aG "$SHARE_GROUP" "$SAMBA_USER"
# Lock the Linux password: no SSH or console login, only Samba.
passwd -l "$SAMBA_USER" >/dev/null

echo "==> Creating share folder '$SHARE_PATH'"
mkdir -p "$SHARE_PATH"
chown "$SAMBA_USER:$SHARE_GROUP" "$SHARE_PATH"
# setgid bit: new files inherit the group, so every member can edit them.
chmod 2775 "$SHARE_PATH"

echo "==> Writing /etc/samba/smb.conf"
mkdir -p /etc/samba
if [[ -f /etc/samba/smb.conf ]]; then
    cp /etc/samba/smb.conf "/etc/samba/smb.conf.bak.$(date +%Y%m%d-%H%M%S)"
fi
cat > /etc/samba/smb.conf <<EOF
[global]
    workgroup = WORKGROUP
    server string = boniato
    server role = standalone server
    # Only SMB2/3: SMB1 is insecure and disabled on modern Windows.
    server min protocol = SMB2_10
    # Only TCP 445; no NetBIOS (nmb) needed. Clients use the hostname or IP.
    disable netbios = yes
    smb ports = 445
    map to guest = never
    logging = file
    log file = /var/log/samba/%m.log
    max log size = 1000
    # No printers on this server.
    load printers = no
    printing = bsd
    printcap name = /dev/null
    disable spoolss = yes

[${SHARE_NAME}]
    path = ${SHARE_PATH}
    valid users = @${SHARE_GROUP}
    read only = no
    browseable = yes
    force group = ${SHARE_GROUP}
    create mask = 0664
    directory mask = 2775
EOF
testparm -s /etc/samba/smb.conf >/dev/null

echo "==> Setting the Samba password for '$SAMBA_USER' (the one clients use to mount the share)"
if pdbedit -L 2>/dev/null | cut -d: -f1 | grep -qx "$SAMBA_USER"; then
    echo "    '$SAMBA_USER' already has a Samba password, keeping it (change it with: sudo smbpasswd $SAMBA_USER)."
else
    smbpasswd -a "$SAMBA_USER"
fi

echo "==> Enabling services"
systemctl enable --now smb.service

if systemctl is-active --quiet ufw 2>/dev/null; then
    echo "==> ufw is active: allowing SMB (445/tcp)"
    ufw allow 445/tcp
fi

echo
# uname -n, not hostname: the hostname command (inetutils) is not in a base Arch install.
echo "Done. Share: //$(uname -n)/${SHARE_NAME}  ->  ${SHARE_PATH}"
