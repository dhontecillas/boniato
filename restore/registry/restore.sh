#!/usr/bin/env bash
# Restores a registry backup made by backup.sh onto boniato. Run on your
# computer, after ./install/docker/install.sh on the fresh server:
#   ./restore/registry/restore.sh path/to/registry-YYYYmmdd-HHMMSS.tar.gz
# (./install/registry/install.sh CREDENTIALS_FILE gets to the same result from
# the credentials file instead.)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

restore_to_server "${1:?usage: restore.sh path/to/registry-YYYYmmdd-HHMMSS.tar.gz}" "$HERE/server.sh"
