#!/usr/bin/env bash
# Backs up beets_importer from boniato to THIS computer. Run on your computer:
#   ./backup/beets_importer/backup.sh [LOCAL_DIR]       (default: current folder)
#
# Saves data/ (the beets library: what was imported, used to spot duplicates,
# and the import log) and .env. Not saved: the music and the inbox (in the
# Samba share, backup/samba), the beets config (installed from the repo by
# install.sh) and the image (in the registry's bucket). The service is stopped for the few seconds the copy
# takes. Nothing is left on the server.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server beets_importer "$HERE/server.sh" "${1:-.}"
