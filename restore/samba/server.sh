#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer,
# after install.sh has installed Samba on a fresh system.
#
# Usage: server.sh ARCHIVE
# Overwrites /etc/samba, the Samba user database and the files in the share
# folders with the ones in ARCHIVE (made by backup.sh). Files in the share that
# are not in the archive are left in place.
set -euo pipefail

ARCHIVE="${1:-}"
META=(samba-users.txt unix-groups.txt share-paths.txt)

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if [[ -z "$ARCHIVE" || ! -f "$ARCHIVE" ]]; then
    echo "Usage: server.sh /path/to/samba-YYYYmmdd-HHMMSS.tar.gz" >&2
    exit 1
fi
if ! command -v smbd >/dev/null; then
    echo "Samba is not installed. Run install/samba/install.sh first." >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
tar --extract --gzip --file "$ARCHIVE" -C "$WORK" "${META[@]}"

echo "==> Recreating Linux users and groups the share needs"
# Samba accounts are Linux accounts: they must exist, with the same names,
# before the files are extracted, so file ownership is restored by name.
while read -r user group; do
    [[ -z "$group" || "$group" == "$user" ]] && continue
    getent group "$group" >/dev/null || groupadd --system "$group"
done < "$WORK/unix-groups.txt"
while read -r user; do
    [[ -z "$user" ]] && continue
    if ! id "$user" &>/dev/null; then
        # Same kind of user as install.sh creates: Samba only, no login.
        echo "    creating user $user (no login; its Samba password comes from the backup)"
        useradd --system --no-create-home --shell /usr/bin/nologin "$user"
        passwd -l "$user" >/dev/null
    fi
done < "$WORK/samba-users.txt"
while read -r user group; do
    [[ -z "$group" || "$group" == "$user" ]] && continue
    id -nG "$user" | tr ' ' '\n' | grep -qx "$group" || usermod -aG "$group" "$user"
done < "$WORK/unix-groups.txt"

echo "==> Restoring configuration, Samba users and shared files"
systemctl stop smb.service
trap 'systemctl start smb.service; rm -rf "$WORK"' EXIT
tar --extract --gzip --file "$ARCHIVE" \
    --acls --xattrs --same-permissions \
    "${META[@]/#/--exclude=}" \
    -C /
testparm -s >/dev/null
systemctl enable smb.service
systemctl start smb.service
trap 'rm -rf "$WORK"' EXIT

echo "==> Samba users now on the server:"
pdbedit -L
echo "Done. Shares restored:"
sed 's/^/    /' "$WORK/share-paths.txt"
