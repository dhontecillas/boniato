#!/usr/bin/env bash
# Backs up Caddy from boniato to THIS computer. Run on your computer:
#   ./backup/caddy/backup.sh [LOCAL_DIR]        (default: current folder)
#
# Saves /srv/docker/caddy (compose.yaml, Caddyfile, sites/, Caddy's data) and
# the static site in /var/www/caddy. Nothing is left on the server.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server caddy "$HERE/server.sh" "${1:-.}"
