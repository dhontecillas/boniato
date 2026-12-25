#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by backup.sh from your computer,
# which downloads the result and then deletes it from the server.
#
# Usage: server.sh OUTPUT_FILE OWNER
# Writes one tar.gz with:
#   - etc/samba                Samba configuration
#   - var/lib/samba/private    Samba users and their passwords
#   - the folders of every share (e.g. srv/samba/dropbin)
#   - samba-users.txt, unix-groups.txt, share-paths.txt: what restore needs
#     to recreate the Linux users and groups the share depends on
# and makes OWNER its owner, so it can be downloaded with scp.
set -euo pipefail

OUT="${1:?usage: server.sh OUTPUT_FILE OWNER}"
OWNER="${2:?usage: server.sh OUTPUT_FILE OWNER}"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

# Share folders as configured right now.
mapfile -t SHARE_PATHS < <(testparm -s 2>/dev/null | sed -n 's/^\s*path = //p')

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Collecting Samba config and users"
pdbedit -L | cut -d: -f1 > "$WORK/samba-users.txt"
: > "$WORK/unix-groups.txt"
while read -r user; do
    id -nG "$user" | tr ' ' '\n' | sed "s/^/$user /" >> "$WORK/unix-groups.txt"
done < "$WORK/samba-users.txt"
printf '%s\n' "${SHARE_PATHS[@]}" > "$WORK/share-paths.txt"

# Stop Samba only for the instant the user database is copied, so it is not
# copied half-written. The share files are archived afterwards, with Samba up.
mkdir -p "$WORK/etc" "$WORK/var/lib/samba"
systemctl stop smb.service
cp -a /etc/samba "$WORK/etc/"
cp -a /var/lib/samba/private "$WORK/var/lib/samba/"
systemctl start smb.service

DATA=()
for p in "${SHARE_PATHS[@]}"; do
    [[ -d "$p" ]] && DATA+=("${p#/}")
done

echo "==> Creating $OUT"
umask 077
tar --create --gzip --file "$OUT" --acls --xattrs \
    -C "$WORK" samba-users.txt unix-groups.txt share-paths.txt etc var \
    -C / "${DATA[@]}"
chown "$OWNER" "$OUT"
chmod 600 "$OUT"
echo "    $(du -h "$OUT" | cut -f1)"
