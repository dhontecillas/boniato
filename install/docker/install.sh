#!/usr/bin/env bash
# Installs Docker and Docker Compose on boniato. Run on your computer:
#   ./install/docker/install.sh
# It connects over SSH (BONIATO=boniato.ln by default) and runs server.sh there
# with sudo.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

run_on_server "$HERE/server.sh"
