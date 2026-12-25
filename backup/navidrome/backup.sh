#!/usr/bin/env bash
# Backs up Navidrome from boniato to THIS computer. Run on your computer:
#   ./backup/navidrome/backup.sh [LOCAL_DIR]       (default: current folder)
#
# Saves Navidrome's data/ folder (the database: users, playlists, favorites,
# ratings, play counts) and its .env. Not saved:
#   - the music: it lives in the Samba share, backed up by backup/samba
#     (and it is not that important);
#   - data/cache: covers and transcoded files, which Navidrome rebuilds.
# Navidrome is stopped for the few seconds the copy takes. Nothing is left on
# the server.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server navidrome "$HERE/server.sh" "${1:-.}"
