#!/usr/bin/env bash
# Backs up the Docker configuration of boniato to THIS computer. Run on your
# computer:
#   ./backup/docker/backup.sh [LOCAL_DIR]        (default: current folder)
#
# Only the daemon configuration (/etc/docker) is backed up. Images are
# downloaded again, and the data of each service is backed up by that
# service's own backup script (backup/<service>/).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server docker "$HERE/server.sh" "${1:-.}"
