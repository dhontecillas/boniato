#!/usr/bin/env bash
# Installs beets_importer on boniato with docker compose: every 10 minutes it
# takes the music dropped in the "inbox_music" folder of the Samba share, tags
# it with beets (MusicBrainz, AcoustID, cover art) and moves it to "music",
# where Navidrome finds it. Run on your computer, after Docker, Samba and the
# registry (install/registry), and after building the image:
#   ./install/beets_importer/build.sh
#   ./install/beets_importer/install.sh
#
# The first run creates /srv/docker/beets_importer/.env on boniato (defaults
# fit boniato). To change a setting, edit that .env on the server and run this
# again: the .env is never overwritten. boniato pulls the image that matches
# the files in files/image/ (beets_importer:<hash>) from its registry; if
# build.sh was not run since they changed, the install stops and says so.
# The beets library is kept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"
# shellcheck source=../../lib/images.sh
. "$HERE/../../lib/images.sh"

tag="$(image_tag "$HERE/files/image")"
echo "==> Installing beets_importer:$tag"
run_on_server_with_files "$HERE/server.sh" "$HERE/files" "$tag"
