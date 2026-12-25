#!/usr/bin/env bash
# Restores a Docker backup made by backup.sh onto boniato. Run on your
# computer, after ./install/docker/install.sh on the fresh server:
#   ./restore/docker/restore.sh path/to/docker-YYYYmmdd-HHMMSS.tar.gz
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/docker-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
