#!/usr/bin/env bash
# Runs the unit tests of importer.py in a throwaway python:3-alpine container,
# so nothing is installed on this computer. No network needed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
docker run --rm --network none \
    -v "$HERE/../files/image:/app:ro" -v "$HERE:/tests:ro" \
    -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 -w /tests \
    python:3-alpine python -m unittest -v test_importer "$@"
