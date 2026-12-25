#!/usr/bin/env bash
# Backs up the Samba service of boniato to THIS computer. Run on your computer:
#   ./backup/samba/backup.sh [LOCAL_DIR]        (default: current folder)
#
# 1. Over SSH, creates samba-YYYYmmdd-HHMMSS.tar.gz in /var/tmp on boniato
#    (config, Samba users and passwords, and all files in the dropbin share).
# 2. Downloads it with scp to LOCAL_DIR.
# 3. Deletes it from the server, even if the download failed.
#
# Nothing stays on the server. The SSH destination is BONIATO (default
# boniato.ln); you will be asked for your sudo password on the server.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server samba "$HERE/server.sh" "${1:-.}"
