#!/usr/bin/env bash
# Backs up the registry configuration of boniato to THIS computer. Run on your
# computer:
#   ./backup/registry/backup.sh [LOCAL_DIR]      (default: current folder)
#
# Only /srv/docker/registry (compose.yaml and .env, which holds the S3
# credentials) is backed up. The images live in the S3 bucket, not on boniato.
# The archive contains the S3 secret key: keep it safe.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

backup_from_server registry "$HERE/server.sh" "${1:-.}"
