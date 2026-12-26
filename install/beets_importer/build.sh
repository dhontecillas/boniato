#!/usr/bin/env bash
# Builds the beets_importer image on your computer and pushes it to the S3
# bucket that boniato's registry serves, as beets_importer:<tag> and
# beets_importer:latest. <tag> is a hash of the files in files/image/, so it
# only builds when they changed. Run it before install.sh, and again after
# changing files/image/ (importer.py, or BEETS_VERSION in the Dockerfile):
#   ./install/beets_importer/build.sh [CREDENTIALS_FILE]
#
# CREDENTIALS_FILE: the bucket's credentials, with write access (format: see
# install/registry/install.sh). Default: install/registry/s3_docker_registry.
# Needs Docker and port 5000 free on this computer, for a temporary registry
# that is removed at the end (another port: BUILD_REGISTRY_PORT=5001).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/images.sh
. "$HERE/../../lib/images.sh"

build_and_push beets_importer "$HERE/files/image" "${1:-$HERE/../registry/s3_docker_registry}"
