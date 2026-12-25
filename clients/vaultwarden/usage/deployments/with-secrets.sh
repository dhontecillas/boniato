#!/usr/bin/env bash
# with-secrets PROJECT -- COMMAND [ARGS...]
#
# Fetches the .env of PROJECT from Vaultwarden (item "env/PROJECT") with the
# bw-env container, exports its variables and runs COMMAND with them. The
# secrets are never written to disk: they only live in COMMAND's environment.
#
# The master password is read from BW_PASSWORD if it is set (for a UI or another
# program), otherwise it is asked on the terminal.
#
# Configuration: /etc/bw-env.conf (or the file in BW_ENV_CONF), shell syntax:
#   BW_CLIENTID=user.xxxxxxxx-...        API key of the Vaultwarden account
#   BW_CLIENTSECRET=xxxxxxxx...
#   BW_SERVER=https://vw.boniato.ln      optional
#   BW_RESOLVE=127.0.0.1                 optional: IP for BW_SERVER's host name
#                                        inside the container ("" = use DNS)
#   BW_CA=/srv/docker/caddy/data/caddy/pki/authorities/local/root.crt   optional
#   BW_IMAGE=bw-env                      optional
set -euo pipefail

die() { echo "with-secrets: $*" >&2; exit 2; }

project="${1:-}"
[[ -n "$project" && "${2:-}" == "--" && -n "${3:-}" ]] \
    || die "usage: with-secrets PROJECT -- COMMAND [ARGS...]"
shift 2

conf="${BW_ENV_CONF:-/etc/bw-env.conf}"
[[ -r "$conf" ]] || die "cannot read $conf"
# shellcheck source=/dev/null
source "$conf"
BW_SERVER="${BW_SERVER:-https://vw.boniato.ln}"
BW_RESOLVE="${BW_RESOLVE-127.0.0.1}"
BW_CA="${BW_CA:-/srv/docker/caddy/data/caddy/pki/authorities/local/root.crt}"
BW_IMAGE="${BW_IMAGE:-bw-env}"
[[ -n "${BW_CLIENTID:-}" && -n "${BW_CLIENTSECRET:-}" ]] \
    || die "BW_CLIENTID and BW_CLIENTSECRET must be set in $conf"

if [[ -z "${BW_PASSWORD:-}" ]]; then
    [[ -r /dev/tty ]] || die "BW_PASSWORD is not set and there is no terminal to ask for it"
    read -rsp "Vaultwarden master password: " BW_PASSWORD < /dev/tty
    echo >&2
fi
export BW_SERVER BW_CLIENTID BW_CLIENTSECRET

run=(docker run --rm --interactive
    --network host
    --read-only --tmpfs /tmp:mode=1777
    --cap-drop ALL --security-opt no-new-privileges
    --volume "$BW_CA:/ca.crt:ro"
    # Bare -e VAR: docker copies the value from this environment, so the
    # API key never appears on a command line (ps, /proc/*/cmdline). The
    # master password goes through stdin, so it is not in `docker inspect`.
    -e BW_SERVER -e BW_CLIENTID -e BW_CLIENTSECRET)
if [[ -n "$BW_RESOLVE" ]]; then
    host="${BW_SERVER#*://}"; host="${host%%[:/]*}"
    run+=(--add-host "$host:$BW_RESOLVE")
fi

env_text="$(printf '%s\n' "$BW_PASSWORD" | "${run[@]}" "$BW_IMAGE" "$project")" || die "could not get env/$project from $BW_SERVER"
unset BW_PASSWORD BW_CLIENTID BW_CLIENTSECRET

# Parse KEY=VALUE lines literally (no shell expansion), like docker compose
# .env files: blank lines and # comments are skipped, an "export " prefix and
# one pair of surrounding quotes are removed.
n=0 lineno=0
while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    line="${line#export }"
    [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] \
        || die "env/$project: line $lineno is not KEY=VALUE"
    key="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
    if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then
        value="${BASH_REMATCH[1]}"
    fi
    export "$key=$value"
    n=$((n + 1))
done < <(printf '%s\n' "$env_text")   # a pipe: here-strings may use a temp file
unset env_text line value

echo "with-secrets: loaded $n variables from env/$project" >&2
exec "$@"
