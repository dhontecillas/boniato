#!/usr/bin/env bash
# Installs Samba on boniato with the "dropbin" share. Run on your computer:
#   ./install/samba/install.sh
# It connects over SSH (BONIATO=boniato.ln by default) and runs server.sh there
# with sudo. You will be asked for your sudo password and for the new Samba
# password of the dropbin user (the one clients use to mount the share).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

run_on_server "$HERE/server.sh"
