#!/usr/bin/env bash
# Installs n8n on boniato with docker compose, served by Caddy at
# http://n8n.boniato.ln. Run on your computer, after Docker and Caddy:
#   ./install/n8n/install.sh
# Running it again updates compose.yaml and the Caddy site and pulls the
# latest n8n image. Workflows and credentials are kept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

run_on_server_with_files "$HERE/server.sh" "$HERE/files"
