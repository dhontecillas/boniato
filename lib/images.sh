# Helpers sourced by the scripts that build images on your computer and push
# them to the S3 bucket that boniato's read-only registry serves
# (install/registry). boniato then pulls them from localhost:5000.

# The port of the temporary, writable registry on your computer.
BUILD_REGISTRY_PORT="${BUILD_REGISTRY_PORT:-5000}"
BUILD_REGISTRY_IMAGE="registry:2"
# boniato is x86_64.
BUILD_PLATFORM="${BUILD_PLATFORM:-linux/amd64}"

# image_tag DIR
# Prints a 12-character tag made from the names and contents of the files in
# DIR (the build context). Same files, same tag; any change, a new tag.
# __pycache__ folders and .pyc files are left out.
image_tag() {
    local dir="$1"
    (
        cd "$dir" &&
        find . -type f ! -path '*/__pycache__/*' ! -name '*.pyc' -print0 |
            LC_ALL=C sort -z |
            xargs -0 sha256sum
    ) | sha256sum | cut -c1-12
}

# _s3_registry_env CREDENTIALS_FILE OUTPUT_FILE
# Reads the registry's S3 credentials (format: see install/registry/install.sh;
# the file is read, not executed) and writes them to OUTPUT_FILE as a docker
# --env-file for registry:2. Prints nothing secret.
_s3_registry_env() {
    local creds="$1" out="$2" line key val k
    [[ -r "$creds" ]] || { echo "Cannot read $creds" >&2; return 1; }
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
        [[ -n "${v[$k]:-}" ]] || { echo "$creds: $k is missing" >&2; return 1; }
    done
    # docker --env-file takes the rest of the line literally: no quotes.
    (
        umask 077
        {
            echo "REGISTRY_STORAGE_S3_BUCKET=${v[REGISTRY_S3_BUCKET]}"
            echo "REGISTRY_STORAGE_S3_REGION=${v[REGISTRY_S3_REGION]}"
            echo "REGISTRY_STORAGE_S3_ACCESSKEY=${v[REGISTRY_S3_KEY]}"
            echo "REGISTRY_STORAGE_S3_SECRETKEY=${v[REGISTRY_S3_SECRET]}"
            if [[ -n "${v[REGISTRY_S3_ENDPOINT]:-}" ]]; then
                echo "REGISTRY_STORAGE_S3_REGIONENDPOINT=${v[REGISTRY_S3_ENDPOINT]}"
            fi
        } > "$out"
    )
    echo "==> Bucket ${v[REGISTRY_S3_BUCKET]} (${v[REGISTRY_S3_REGION]}), key ${v[REGISTRY_S3_KEY]:0:4}..."
}

# _registry_has REGISTRY REPOSITORY TAG
# True if http://REGISTRY has REPOSITORY:TAG.
_registry_has() {
    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' -I \
        -H 'Accept: application/vnd.oci.image.index.v1+json' \
        -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
        -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' \
        -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
        "http://$1/v2/$2/manifests/$3")"
    [[ "$code" == 200 ]]
}

# build_and_push REPOSITORY CONTEXT_DIR CREDENTIALS_FILE
# Builds CONTEXT_DIR and pushes it as REPOSITORY:<image_tag> and
# REPOSITORY:latest to the S3 bucket of CREDENTIALS_FILE, through a temporary
# registry on 127.0.0.1:$BUILD_REGISTRY_PORT that is removed afterwards. Does
# nothing if the bucket already has REPOSITORY:<image_tag>.
build_and_push() {
    local repo="$1" context="$2" creds="$3"
    local tag reg="127.0.0.1:$BUILD_REGISTRY_PORT" push="localhost:$BUILD_REGISTRY_PORT"
    tag="$(image_tag "$context")"
    echo "==> $repo:$tag (from the files in $context)"

    if ss -ltnH "sport = :$BUILD_REGISTRY_PORT" 2>/dev/null | grep -q .; then
        echo "Port $BUILD_REGISTRY_PORT is in use on this computer. Stop what uses it" >&2
        echo "(docker ps), or pick another port: BUILD_REGISTRY_PORT=5001 $0" >&2
        return 1
    fi

    _BUILD_TMP="$(mktemp -d)"
    _BUILD_REGISTRY="build-registry-$$"
    trap '_build_cleanup' EXIT
    _s3_registry_env "$creds" "$_BUILD_TMP/registry.env"

    echo "==> Starting a temporary registry on $reg"
    docker run -d --rm --name "$_BUILD_REGISTRY" -p "$reg:5000" \
        --env-file "$_BUILD_TMP/registry.env" \
        -e REGISTRY_STORAGE=s3 \
        -e REGISTRY_STORAGE_REDIRECT_DISABLE=true \
        -e REGISTRY_LOG_ACCESSLOG_DISABLED=true \
        "$BUILD_REGISTRY_IMAGE" >/dev/null
    rm -f "$_BUILD_TMP/registry.env"
    local up=
    for _ in $(seq 1 30); do
        if curl -sf -o /dev/null "http://$reg/v2/"; then up=1; break; fi
        sleep 1
    done
    if [[ -z "$up" ]]; then
        echo "!! The temporary registry does not answer. Its log:" >&2
        docker logs "$_BUILD_REGISTRY" 2>&1 | tail -20 >&2
        return 1
    fi
    if ! curl -sf -o /dev/null "http://$reg/v2/_catalog"; then
        echo "!! The registry cannot list the bucket (wrong credentials?). Its log:" >&2
        docker logs "$_BUILD_REGISTRY" 2>&1 | tail -20 >&2
        return 1
    fi

    if _registry_has "$reg" "$repo" "$tag"; then
        echo "==> Already in the registry: $repo:$tag. Nothing to build."
        return 0
    fi

    echo "==> Building $repo:$tag for $BUILD_PLATFORM"
    docker build --pull --platform "$BUILD_PLATFORM" \
        -t "$push/$repo:$tag" -t "$push/$repo:latest" "$context"
    echo "==> Pushing $repo:$tag and $repo:latest"
    docker push --quiet "$push/$repo:$tag" >/dev/null
    docker push --quiet "$push/$repo:latest" >/dev/null
    if ! _registry_has "$reg" "$repo" "$tag"; then
        echo "!! The push finished but the registry does not list $repo:$tag." >&2
        return 1
    fi
    # The local copies are not needed: boniato pulls from its own registry.
    docker image rm "$push/$repo:$tag" "$push/$repo:latest" >/dev/null
    echo "Done: $repo:$tag (and latest) is in the bucket."
}

_build_cleanup() {
    docker rm -f "$_BUILD_REGISTRY" >/dev/null 2>&1 || true
    rm -rf "$_BUILD_TMP"
}
