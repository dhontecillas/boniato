#!/usr/bin/env bash
# Restores a Navidrome backup made by backup.sh onto boniato. Run on your
# computer, after install/navidrome/install.sh has been run on the fresh
# server (and the music folder is back in the Samba share, restore/samba):
#   ./restore/navidrome/restore.sh path/to/navidrome-YYYYmmdd-HHMMSS.tar.gz
#
# Replaces Navidrome's database (users, playlists, favorites, play counts) and
# its .env with the ones in the backup. The current .env is kept as
# .env.before-restore.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/navidrome-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
