#!/usr/bin/env bash
# Restores a Vaultwarden backup made by backup.sh onto boniato. Run on your
# computer, after ./install/vaultwarden/install.sh on the fresh server:
#   ./restore/vaultwarden/restore.sh path/to/vaultwarden-YYYYmmdd-HHMMSS.tar.gz
#
# Replaces the vault data and the admin token on the server with the ones in
# the backup. Restore Caddy (restore/caddy) too, so the devices keep trusting
# the same local CA.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/vaultwarden-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
