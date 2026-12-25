#!/usr/bin/env bash
# Backs up Vaultwarden from boniato to THIS computer. Run on your computer:
#   ./backup/vaultwarden/backup.sh [LOCAL_DIR]        (default: current folder)
#
# Saves /srv/docker/vaultwarden: compose.yaml, .env (admin token hash) and
# data/ (database, RSA keys that sign logins, attachments, sends).
# Vaultwarden is stopped for the few seconds the copy takes. Nothing is left
# on the server.
#
# The vault items are encrypted with each user's master password, but the
# archive still holds the server's signing keys: keep it private.
# Caddy's local CA is backed up by backup/caddy/backup.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server vaultwarden "$HERE/server.sh" "${1:-.}"
