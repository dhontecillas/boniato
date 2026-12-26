#!/usr/bin/env bash
# End-to-end test of the beets_importer image on THIS computer (never boniato).
# Needs the image: docker build -t beets_importer:local install/beets_importer/files/image
# (or another one: IMAGE=localhost:5000/beets_importer:<tag> integration.sh)
#
# Builds a fake share in a scratch folder (under $TMPDIR), generates tagged MP3
# tones with ffmpeg in a throwaway image, runs "importer --once" as uid 966 /
# gid 950 (like dropbin:sambashare), and checks the resulting file tree.
# The test artist is made up, so beets finds no match and imports as-is.
# It does contact musicbrainz.org and api.acoustid.org (a few requests).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
IMAGE="${IMAGE:-beets_importer:local}"
TOOLS=beets-it-tools:local
UID_=966 GID_=950
ARTIST="Zzqx Test Artist"

T="$(mktemp -d "${TMPDIR:-/tmp}/beets-it.XXXXXX")"
SHARE="$T/share" INBOX="$T/share/inbox_music" MUSIC="$T/share/music"
fails=0

# Runs a command as root in a container that sees the scratch folder.
asroot() { docker run --rm -i -v "$T:$T" -w "$T" "$TOOLS" "$@"; }

cleanup() {
    local rc=$?
    if [[ $rc -ne 0 ]]; then
        echo "Exit code $rc. Logs:"
        for f in "$T"/run*.log; do [[ -f "$f" ]] && { echo "--- $f"; cat "$f"; }; done
        echo "--- tree"; asroot find "$SHARE" 2>/dev/null | sed "s|$T/||" || true
    fi
    # Files belong to 966/950 or root: give them back before removing.
    if [[ -n "${KEEP:-}" ]]; then echo "KEEP set: leaving $T"; return; fi
    asroot chown -R "$(id -u):$(id -g)" "$T" 2>/dev/null || true
    [[ "$T" == */beets-it.* ]] && rm -rf -- "$T"
    docker image rm "$TOOLS" >/dev/null 2>&1 || true
}
trap cleanup EXIT

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; fails=$((fails + 1)); }
check() { local what="$1"; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }

echo "==> Preparing tools image and fake share in $T"
printf 'FROM alpine:3\nRUN apk add --no-cache ffmpeg\n' | docker build -q -t "$TOOLS" - >/dev/null
mkdir -p "$T/config" "$T/data"
sed "s|^directory: .*|directory: $MUSIC|" "$HERE/../files/config.yaml" > "$T/config/config.yaml"
asroot sh -c "mkdir -p '$INBOX' '$MUSIC' && chown -R $UID_:$GID_ '$SHARE' '$T/data' && chmod 2775 '$SHARE' '$INBOX' '$MUSIC'"

# tone OUT FREQ TITLE ALBUM TRACK — a 5 s tagged MP3, owned by 966:950.
tone() {
    asroot ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=$2:duration=5" \
        -metadata artist="$ARTIST" -metadata album_artist="$ARTIST" \
        -metadata title="$3" -metadata album="$4" -metadata track="$5" \
        -id3v2_version 3 "$1"
    asroot chown "$UID_:$GID_" "$1"
}
# mkd DIR... — folders (parents included) owned by 966:950, mode 2775.
mkd() { asroot sh -c 'for d in "$@"; do mkdir -p "$d"; done; chown -R '"$UID_:$GID_"' "$0"; chmod -R 2775 "$0"' "$INBOX" "$@"; }
put() { printf '%s' "$2" | asroot sh -c "cat > '$1' && chown $UID_:$GID_ '$1'"; }

# run_importer LOGFILE [docker options...]
run_importer() {
    local logf="$1"; shift
    docker run --rm --user "$UID_:$GID_" "$@" \
        -e INBOX_DIR="$INBOX" -e SETTLE_TIME=30s -e TZ=UTC \
        -v "$T/config:/config:ro" -v "$T/data:/data" \
        -v "$SHARE:$SHARE" \
        "$IMAGE" --once > "$logf" 2>&1 || { echo "importer failed, log:"; cat "$logf"; return 1; }
}
has_pic() { asroot ffprobe -v error -show_streams "$1" | grep -q 'codec_type=video'; }
no_output() { local out; out="$("$@")"; [[ -z "$out" ]] || { echo "      unexpected: $out" | head -5; return 1; }; }

echo "==> Run 1: album, loose song, recovery, other formats, not settled"
A1="$INBOX/Album One"
mkd "$A1"
tone "$A1/01 first.mp3" 440 "First Song" "Album One" 1
tone "$A1/02 second.mp3" 550 "Second Song" "Album One" 2
asroot ffmpeg -loglevel error -f lavfi -i "color=c=red:s=300x300" -frames:v 1 "$A1/cover.jpg"
asroot chown "$UID_:$GID_" "$A1/cover.jpg"
put "$A1/info.nfo" "rip info"
put "$A1/x.flac" "not really flac"
put "$A1/booklet.pdf" "pdf"
tone "$INBOX/Señor \"Ñu\" 01.MP3" 660 "Señor Ñu" "" 1
REC="$INBOX/tagging/20200101-000000"
mkd "$REC/singles" "$REC/albums/Album Two"
tone "$REC/albums/Album Two/01 third.mp3" 770 "Third Song" "Album Two" 1
# What a killed import leaves: the album already in the beets library, at its
# paths in tagging/ (beets adds items before moving them).
# (An extra config turns moving off: "move: yes" wins over -C.)
printf 'import:\n  move: no\n  copy: no\n  write: no\n' > "$T/config/seed.yaml"
docker run --rm --user "$UID_:$GID_" -v "$T/config:/config:ro" -v "$T/data:/data" \
    -v "$SHARE:$SHARE" --entrypoint beet "$IMAGE" -c /config/seed.yaml import -q -A "$REC/albums/Album Two" >/dev/null 2>&1
check "seed: Album Two in the library, files still in tagging" test -f "$REC/albums/Album Two/01 third.mp3"
sleep 32   # older than SETTLE_TIME (30 s), by ctime too
tone "$INBOX/fresh.mp3" 880 "Fresh Song" "" 1
run_importer "$T/run1.log" --network host

ALB="$MUSIC/$ARTIST/Album One"
check "album imported (2 tracks)" test "$(find "$ALB" -name '*.mp3' | wc -l)" -eq 2
check "cover embedded in album tracks" has_pic "$ALB/01 First Song.mp3"
check "loose song imported as a single" test -f "$MUSIC/Non-Album/$ARTIST/Señor Ñu.mp3"
check "recovered batch imported first" test -f "$MUSIC/$ARTIST/Album Two/01 Third Song.mp3"
check "killed import's leftovers not taken as a duplicate" no_output find "$INBOX/not_imported" -path '*Album Two*'
check "library has Album Two once" test "$(docker run --rm --user "$UID_:$GID_" -v "$T/config:/config:ro" -v "$T/data:/data" -v "$SHARE:$SHARE" --entrypoint beet "$IMAGE" ls -a 'album:Album Two' | wc -l)" -eq 1
check "not settled file left in the inbox" test -f "$INBOX/fresh.mp3"
NI="$(find "$INBOX/not_imported" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1 || true)"
check "flac moved to not_imported" test -f "$NI/albums/Album One/x.flac"
check "pdf moved to not_imported" test -f "$NI/albums/Album One/booklet.pdf"
check "junk not kept in not_imported" no_output find "$INBOX/not_imported" \( -name '*.nfo' -o -name 'cover.jpg' \)
check "tagging folder empty" no_output find "$INBOX/tagging" -mindepth 1
check "album folder gone from the inbox" test ! -e "$A1"
check "music files 664 owned $UID_:$GID_" no_output find "$MUSIC" -type f \( ! -perm 664 -o ! -uid "$UID_" -o ! -gid "$GID_" \)
check "music folders 2775" no_output find "$MUSIC" -mindepth 1 -type d ! -perm 2775

echo "==> Run 2: the same album again (duplicate)"
asroot rm -rf "$INBOX/not_imported"
mkd "$A1"
tone "$A1/01 first.mp3" 440 "First Song" "Album One" 1
tone "$A1/02 second.mp3" 550 "Second Song" "Album One" 2
sleep 32
run_importer "$T/run2.log" --network host
check "duplicate album moved to not_imported" test "$(find "$INBOX/not_imported" -name '*.mp3' -path '*Album One*' | wc -l)" -eq 2
check "library still has one copy" test "$(find "$MUSIC/$ARTIST/Album One" -name '*.mp3' | wc -l)" -eq 2
check "fresh song imported now" test -f "$MUSIC/Non-Album/$ARTIST/Fresh Song.mp3"

echo "==> Run 3: no internet"
tone "$INBOX/offline.mp3" 990 "Offline Song" "" 1
sleep 32
run_importer "$T/run3.log" --network none
check "offline: file left in the inbox" test -f "$INBOX/offline.mp3"
check "offline: logged" grep -q 'offline, skipping' "$T/run3.log"

echo
if [[ $fails -gt 0 ]]; then
    echo "$fails check(s) failed."
    exit 1
fi
echo "All checks passed."
