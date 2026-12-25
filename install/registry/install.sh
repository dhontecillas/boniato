#!/usr/bin/env bash
# Installs a read-only Docker registry on boniato, with docker compose, that
# serves the images stored in an S3 bucket, and a web UI to browse it at
# https://registry.boniato.ln (behind a user and password, asked the first
# time). Run on your computer, after Docker and Caddy:
#   ./install/registry/install.sh CREDENTIALS_FILE
#
# CREDENTIALS_FILE is a file with these lines (the format of videotag's
# s3_docker_registry.sh; "export " and quotes are optional):
#   REGISTRY_S3_BUCKET=docker.example.com
#   REGISTRY_S3_REGION=eu-west-3
#   REGISTRY_S3_KEY=AKIA...                 access key id
#   REGISTRY_S3_SECRET=...                  secret access key
#   REGISTRY_S3_ENDPOINT=https://...        optional, only for non-AWS S3
# Other lines are ignored, and the file is read, not executed. Use a key that
# can only READ the bucket (see install/registry/README.md).
#
# Running it again without CREDENTIALS_FILE updates compose.yaml and pulls the
# images, keeping the credentials and the UI password already on boniato.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../lib/remote.sh
. "$HERE/../../lib/remote.sh"

creds="${1:-}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -r "$HERE/files/." "$stage/"

if [[ -n "$creds" ]]; then
    [[ -r "$creds" ]] || { echo "Cannot read $creds" >&2; exit 1; }
    declare -A v=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?(REGISTRY_S3_(BUCKET|REGION|KEY|SECRET|ENDPOINT))=(.*)$ ]]; then
            key="${BASH_REMATCH[2]}" val="${BASH_REMATCH[4]}"
            if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
            v[$key]="$val"
        fi
    done < "$creds"
    for k in REGISTRY_S3_BUCKET REGISTRY_S3_REGION REGISTRY_S3_KEY REGISTRY_S3_SECRET; do
        [[ -n "${v[$k]:-}" ]] || { echo "$creds: $k is missing" >&2; exit 1; }
    done
    for k in "${!v[@]}"; do
        [[ "${v[$k]}" != *"'"* ]] || { echo "$creds: $k contains a single quote" >&2; exit 1; }
    done

    # Single quotes: docker compose takes the value literally (no ${...}).
    umask 077
    {
        echo "REGISTRY_STORAGE_S3_BUCKET='${v[REGISTRY_S3_BUCKET]}'"
        echo "REGISTRY_STORAGE_S3_REGION='${v[REGISTRY_S3_REGION]}'"
        echo "REGISTRY_STORAGE_S3_ACCESSKEY='${v[REGISTRY_S3_KEY]}'"
        echo "REGISTRY_STORAGE_S3_SECRETKEY='${v[REGISTRY_S3_SECRET]}'"
        if [[ -n "${v[REGISTRY_S3_ENDPOINT]:-}" ]]; then
            echo "REGISTRY_STORAGE_S3_REGIONENDPOINT='${v[REGISTRY_S3_ENDPOINT]}'"
        fi
    } > "$stage/registry.env"
    echo "==> Using bucket ${v[REGISTRY_S3_BUCKET]} (${v[REGISTRY_S3_REGION]}), key ${v[REGISTRY_S3_KEY]:0:4}..."
fi

run_on_server_with_files "$HERE/server.sh" "$stage"
