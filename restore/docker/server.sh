#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
# Puts back /etc/docker from ARCHIVE and restarts docker.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v dockerd >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi

echo "==> Restoring /etc/docker"
tar --extract --gzip --file "$ARCHIVE" --same-permissions --directory=/
echo "==> Restarting docker"
systemctl restart docker.service
docker info --format 'docker {{.ServerVersion}} running'
