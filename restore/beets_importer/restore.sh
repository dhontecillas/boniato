#!/usr/bin/env bash
# Restores a beets_importer backup made by backup.sh onto boniato. Run on your
# computer, after install/beets_importer/install.sh on the fresh server:
#   ./restore/beets_importer/restore.sh path/to/beets_importer-YYYYmmdd-HHMMSS.tar.gz
#
# Replaces the beets library (data/) and .env with the ones in the backup. The
# current .env is kept as .env.before-restore.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/beets_importer-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
