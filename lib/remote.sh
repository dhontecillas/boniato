# Helpers sourced by the install/backup/restore scripts, which run on your
# computer and drive boniato over SSH.
#
# BONIATO is the SSH destination: a host, user@host, or an alias from
# ~/.ssh/config. Default: boniato.ln

BONIATO="${BONIATO:-boniato.ln}"

# All ssh/scp calls of one script share a single connection: with password
# logins the password is asked once, not once per call. The connection closes
# by itself 60 s after the script ends.
_BONIATO_SSH_OPTS=(
    -o ControlMaster=auto
    -o "ControlPath=${XDG_RUNTIME_DIR:-/tmp}/boniato-ssh-%C"
    -o ControlPersist=60
)
_ssh() { ssh "${_BONIATO_SSH_OPTS[@]}" "$@"; }
_scp() { scp "${_BONIATO_SSH_OPTS[@]}" "$@"; }

# run_on_server SCRIPT [ARGS...]
# Copies a local script to the server and runs it there as root (sudo), with
# a terminal attached, so sudo and smbpasswd can ask for passwords.
run_on_server() {
    local script="$1"; shift
    local b64 args=""
    b64="$(base64 -w0 < "$script")"
    for a in "$@"; do args+=" $(printf '%q' "$a")"; done
    # The script is written to a temp file (not piped into bash) so that its
    # stdin stays the terminal, which interactive prompts need.
    _ssh -t "$BONIATO" "f=\$(mktemp) && echo $b64 | base64 -d > \"\$f\" && sudo bash \"\$f\"$args; rc=\$?; rm -f \"\$f\"; exit \$rc"
}

# run_on_server_with_files SCRIPT LOCAL_DIR [ARGS...]
# Like run_on_server, but first copies LOCAL_DIR (config files, templates...)
# to a temporary folder on the server, and passes that folder to SCRIPT as its
# first argument. The temporary folder is removed afterwards.
run_on_server_with_files() {
    local script="$1" local_dir="$2"; shift 2
    local remote_dir rc=0
    remote_dir="$(tar --create --gzip --file - --directory="$local_dir" . |
        _ssh "$BONIATO" 'd=$(mktemp -d) && tar --extract --gzip --file - --directory="$d" && echo "$d"')"
    run_on_server "$script" "$remote_dir" "$@" || rc=$?
    _ssh "$BONIATO" rm -rf "$remote_dir"
    return $rc
}

# backup_from_server NAME SERVER_SCRIPT LOCAL_DIR
# Runs SERVER_SCRIPT on boniato as "server.sh OUTPUT_FILE OWNER", which must
# write a tar.gz to OUTPUT_FILE (in /var/tmp) owned by OWNER. Downloads it to
# LOCAL_DIR/NAME-YYYYmmdd-HHMMSS.tar.gz and deletes it from the server, even
# if something failed. Nothing is left on the server.
backup_from_server() {
    local name="$1" script="$2" local_dir="$3"
    local file remote_user
    file="$name-$(date +%Y%m%d-%H%M%S).tar.gz"
    # /var/tmp is on disk; /tmp on Arch is in RAM, too small for big backups.
    _BONIATO_REMOTE_FILE="/var/tmp/$file"
    mkdir -p "$local_dir"
    remote_user="$(_ssh "$BONIATO" id -un)"
    trap _boniato_remove_remote_file EXIT

    run_on_server "$script" "$_BONIATO_REMOTE_FILE" "$remote_user"
    echo "==> Downloading to $local_dir/$file"
    _scp "$BONIATO:$_BONIATO_REMOTE_FILE" "$local_dir/$file"
    chmod 600 "$local_dir/$file"
    echo "Done: $local_dir/$file"
}

# restore_to_server ARCHIVE SERVER_SCRIPT
# Uploads ARCHIVE to /var/tmp on boniato, runs "SERVER_SCRIPT ARCHIVE" there
# as root and deletes the uploaded copy, even if the restore failed.
restore_to_server() {
    local archive="$1" script="$2"
    [[ -f "$archive" ]] || { echo "No such file: $archive" >&2; return 1; }
    _BONIATO_REMOTE_FILE="/var/tmp/$(basename "$archive")"
    trap _boniato_remove_remote_file EXIT

    echo "==> Uploading $archive"
    _scp "$archive" "$BONIATO:$_BONIATO_REMOTE_FILE"
    run_on_server "$script" "$_BONIATO_REMOTE_FILE"
}

_boniato_remove_remote_file() {
    echo "==> Deleting $_BONIATO_REMOTE_FILE from the server"
    _ssh "$BONIATO" rm -f "$_BONIATO_REMOTE_FILE"
}
