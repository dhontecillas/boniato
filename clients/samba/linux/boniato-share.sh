#!/usr/bin/env bash
# Mounts the boniato Samba share when the server is reachable and unmounts it
# when it is not. Safe to run repeatedly: the systemd timer runs it every 2 minutes.
#
# Usage: boniato-share.sh [check|mount|umount|status]   (default: check)
#   check   mount if server up and not mounted; unmount if server down
#   mount   mount now (fails if the server is down)
#   umount  unmount now
#   status  print whether the server is up and the share mounted
#
# Configuration: /etc/boniato-share.conf (see boniato-share.conf.example).
set -euo pipefail

CONF="${BONIATO_SHARE_CONF:-/etc/boniato-share.conf}"
# shellcheck source=/dev/null
[[ -f "$CONF" ]] && . "$CONF"

SERVER="${SERVER:-boniato.ln}"
SHARE="${SHARE:-dropbin}"
MOUNT_POINT="${MOUNT_POINT:-/mnt/dropbin}"
CREDENTIALS="${CREDENTIALS:-/etc/samba/credentials/boniato}"
LOCAL_USER="${LOCAL_USER:-}"   # owner of the files on this machine
PROBE_TIMEOUT="${PROBE_TIMEOUT:-2}"

log() { echo "boniato-share: $*"; }

server_up() {
    # SMB listens on TCP 445. Opening the port is the real test: ping can
    # succeed while Samba is down, and some networks block ICMP.
    timeout "$PROBE_TIMEOUT" bash -c "exec 3<>/dev/tcp/$SERVER/445" 2>/dev/null
}

is_mounted() { mountpoint -q "$MOUNT_POINT"; }

do_mount() {
    local uid gid
    if [[ -n "$LOCAL_USER" ]]; then
        uid="$(id -u "$LOCAL_USER")"
        gid="$(id -g "$LOCAL_USER")"
    else
        uid=0 gid=0
    fi
    mkdir -p "$MOUNT_POINT"
    mount -t cifs "//$SERVER/$SHARE" "$MOUNT_POINT" -o \
"credentials=$CREDENTIALS,uid=$uid,gid=$gid,file_mode=0664,dir_mode=0775,\
vers=3.0,soft,echo_interval=10,actimeo=1,_netdev"
    log "mounted //$SERVER/$SHARE on $MOUNT_POINT"
}

do_umount() {
    # Lazy + forced: a vanished server must not leave processes hanging.
    umount -l -f "$MOUNT_POINT"
    log "unmounted $MOUNT_POINT"
}

case "${1:-check}" in
    check)
        if server_up; then
            is_mounted || do_mount
        else
            is_mounted && do_umount
        fi
        ;;
    mount)   is_mounted || do_mount ;;
    umount)  ! is_mounted || do_umount ;;
    status)
        if server_up; then echo "server: up"; else echo "server: down"; fi
        if is_mounted; then echo "share:  mounted on $MOUNT_POINT"; else echo "share:  not mounted"; fi
        ;;
    *) echo "Usage: $0 [check|mount|umount|status]" >&2; exit 2 ;;
esac
