#!/usr/bin/env bash
# Restores an n8n backup made by backup.sh onto boniato. Run on your computer,
# after ./install/n8n/install.sh on the fresh server:
#   ./restore/n8n/restore.sh path/to/n8n-YYYYmmdd-HHMMSS.tar.gz
#
# Replaces the n8n data on the server (workflows, credentials, users) with the
# one in the backup.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/n8n-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
