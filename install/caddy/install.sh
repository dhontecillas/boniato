#!/usr/bin/env bash
# Installs Caddy on boniato, running with docker compose, as the single entry
# point (ports 80 and 443) for the other services. Run on your computer, after
# ./install/docker/install.sh:
#   ./install/caddy/install.sh
# It copies the files/ folder (plus the CA trust scripts from clients/caddy,
# published on http://www.boniato.ln) to the server and runs server.sh there
# with sudo. Running it again updates the configuration from this repository.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck source=../../lib/remote.sh
. "$ROOT/lib/remote.sh"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -r "$HERE/files/." "$STAGE/"
mkdir -p "$STAGE/www/ca"
cp "$ROOT/clients/caddy/linux/trust-boniato-ca.sh" \
   "$ROOT/clients/caddy/windows/trust-boniato-ca.ps1" "$STAGE/www/ca/"

run_on_server_with_files "$HERE/server.sh" "$STAGE"
