#!/usr/bin/env bash
# Installs Navidrome on boniato with docker compose. Apps connect to
# http://192.168.1.79:8081 (plain HTTP, LAN only). Run on your computer,
# after Docker and Samba:
#   ./install/navidrome/install.sh
#
# The first run creates /srv/docker/navidrome/.env on boniato from
# files/.env.example (the defaults fit boniato). To change a setting, edit that
# .env on the server and run this again: the .env is never overwritten.
# Running it again also updates compose.yaml and pulls the image. The database
# (users, playlists...) is kept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

run_on_server_with_files "$HERE/server.sh" "$HERE/files"
