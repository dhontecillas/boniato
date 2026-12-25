#!/usr/bin/env bash
# Restores a Samba backup made by backup.sh onto boniato. Run on your computer,
# after ./install/samba/install.sh on the fresh server:
#   ./restore/samba/restore.sh path/to/samba-YYYYmmdd-HHMMSS.tar.gz
#
# 1. Uploads the archive with scp to /var/tmp on boniato.
# 2. Over SSH, restores config, Samba users and the dropbin files (server.sh).
# 3. Deletes the uploaded archive from the server, even if the restore failed.
#
# The SSH destination is BONIATO (default boniato.ln); you will be asked for
# your sudo password on the server.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/samba-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
