#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by restore.sh from your computer.
# Usage: server.sh ARCHIVE
# Puts back /srv/docker/registry from ARCHIVE and starts the registry.
set -euo pipefail

ARCHIVE="${1:?usage: server.sh ARCHIVE}"
DIR=/srv/docker/registry

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Docker is not installed. Run install/docker/install.sh first." >&2
    exit 1
fi

if [[ -f "$DIR/compose.yaml" ]]; then
    echo "==> Stopping the registry"
    (cd "$DIR" && docker compose down)
fi
echo "==> Restoring $DIR"
tar --extract --gzip --file "$ARCHIVE" --same-permissions --same-owner --directory=/
echo "==> Starting the registry"
cd "$DIR"
docker compose pull --quiet
docker compose up -d
for _ in $(seq 1 30); do
    curl -fsS --max-time 2 http://127.0.0.1:5000/v2/ >/dev/null 2>&1 && break
    sleep 1
done
if curl -fsS --max-time 30 http://127.0.0.1:5000/v2/_catalog; then
    echo
    echo "Done."
else
    echo "!! The registry does not answer or cannot read the bucket; see: cd $DIR && docker compose logs" >&2
    exit 1
fi
