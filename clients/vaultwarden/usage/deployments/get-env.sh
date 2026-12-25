#!/bin/sh
# get-env PROJECT
#
# Runs inside the bw-env container. Logs in to Vaultwarden with the account's
# API key, unlocks the vault with the master password, and prints the notes of
# the item "env/PROJECT" (the project's .env) to stdout. Everything else goes
# to stderr, so stdout carries only the secrets.
#
# Environment:
#   BW_SERVER        Vaultwarden URL (image default: https://vw.boniato.ln)
#   BW_CLIENTID      API key client_id      (Account settings > Security > Keys)
#   BW_CLIENTSECRET  API key client_secret
#   BW_PASSWORD      master password; if unset, read from the first line of
#                    stdin (preferred: env vars show up in `docker inspect`)
set -eu

project="${1:-}"
case "$project" in
    "" | */* | .* ) echo "usage: get-env PROJECT   (reads the item env/PROJECT)" >&2; exit 2 ;;
esac
if [ -z "${BW_PASSWORD:-}" ]; then
    IFS= read -r BW_PASSWORD || true
    export BW_PASSWORD
fi
for v in BW_CLIENTID BW_CLIENTSECRET BW_PASSWORD; do
    eval "[ -n \"\${$v:-}\" ]" || { echo "get-env: $v is not set" >&2; exit 2; }
done

# Run a bw command quietly; show its output only if it fails.
quiet() {
    out="$("$@" 2>&1)" || { printf '%s\n' "$out" >&2; return 1; }
}

mkdir -p "$BITWARDENCLI_APPDATA_DIR"
quiet bw config server "$BW_SERVER"
quiet bw login --apikey
BW_SESSION="$(bw unlock --passwordenv BW_PASSWORD --raw 2>/dev/null)" \
    || { echo "get-env: unlock failed (wrong master password?)" >&2; exit 1; }
export BW_SESSION
unset BW_PASSWORD

# bw get matches names by substring; require an exact match.
id="$(bw list items --search "env/$project" \
    | node -e '
        let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
            const m = JSON.parse(s).filter(i => i.name === process.argv[1]);
            if (m.length !== 1) { console.error(`get-env: ${m.length} items named ${process.argv[1]}`); process.exit(1); }
            process.stdout.write(m[0].id);
        });' "env/$project")"

bw get notes "$id"
echo
quiet bw lock
