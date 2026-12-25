#!/usr/bin/env bash
# Backs up n8n from boniato to THIS computer. Run on your computer:
#   ./backup/n8n/backup.sh [LOCAL_DIR]        (default: current folder)
#
# Saves /srv/docker/n8n: compose.yaml, .env and data/ (database with the
# workflows, executions and credentials, and the encryption key that
# credentials need). n8n is stopped for the few seconds the copy takes.
# Nothing is left on the server.
#
# The archive contains the encryption key next to the encrypted credentials:
# keep it as private as the credentials themselves.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server n8n "$HERE/server.sh" "${1:-.}"
