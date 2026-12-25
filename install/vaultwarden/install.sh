#!/usr/bin/env bash
# Installs Vaultwarden on boniato with docker compose, served by Caddy at
# https://vw.boniato.ln with a certificate from Caddy's local CA. Run on your
# computer, after Docker and Caddy:
#   ./install/vaultwarden/install.sh
# The first time it asks for a password for the admin page (/admin).
# Running it again updates compose.yaml and the Caddy site and pulls the
# latest image; the vault and the admin password are kept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

run_on_server_with_files "$HERE/server.sh" "$HERE/files"
