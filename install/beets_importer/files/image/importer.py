#!/usr/bin/env python3
"""Moves settled music from the inbox into batches and imports them with beets.

Every CHECK_INTERVAL:
  0. checks that MusicBrainz and AcoustID answer (otherwise does nothing);
  1. finishes batches left in INBOX_DIR/tagging by a previous run;
  2. takes the top-level files and folders of INBOX_DIR that have not changed
     for SETTLE_TIME (folders: nothing inside them changed), moves them to
     INBOX_DIR/tagging/<batch>/{singles,albums} and imports them with beets;
  3. deletes known junk left in the batch and moves everything else that beets
     did not take to INBOX_DIR/not_imported/<batch>/.

Environment: INBOX_DIR (required), CHECK_INTERVAL (10m), SETTLE_TIME (2m),
LOCK_FILE (/data/importer.lock). "importer --once" runs one check and exits.
"""
import argparse
import fcntl
import os
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ONLINE_URLS = ["https://musicbrainz.org/ws/2/", "https://api.acoustid.org/v2/lookup"]
SKIP_NAMES = {"tagging", "not_imported"}
JUNK_SUFFIXES = {".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp",
                 ".nfo", ".m3u", ".m3u8", ".cue", ".log", ".sfv"}
JUNK_NAMES = {".ds_store", "thumbs.db", "desktop.ini"}


def log(msg: str) -> None:
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


def parse_duration(text: str) -> int:
    m = re.fullmatch(r"(\d+)([smh]?)", text.strip())
    if not m:
        raise ValueError(f"not a duration: {text!r} (use e.g. 90, 30s, 2m, 1h)")
    return int(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600}[m.group(2)]


def _changed(path) -> float:
    st = os.lstat(path)
    return max(st.st_mtime, st.st_ctime)


def last_change(path: Path) -> float:
    """Newest of mtime and ctime of path and, for a folder, everything inside."""
    newest = _changed(path)
    if path.is_dir() and not path.is_symlink():
        for top, dirs, files in os.walk(path):
            for name in dirs + files:
                newest = max(newest, _changed(os.path.join(top, name)))
    return newest


def has_files(path: Path) -> bool:
    if not path.is_dir():
        return False
    return any(files for _, _, files in os.walk(path))


def ready_entries(inbox: Path, now: float, settle: int) -> list[Path]:
    ready = []
    for entry in sorted(inbox.iterdir(), key=lambda p: p.name):
        if entry.name.startswith(".") or entry.name in SKIP_NAMES:
            continue
        if entry.is_dir() and not entry.is_symlink() and not has_files(entry):
            continue
        if now - last_change(entry) >= settle:
            ready.append(entry)
    return ready


def make_batch(inbox: Path, entries: list[Path], now: float) -> Path:
    base = time.strftime("%Y%m%d-%H%M%S", time.localtime(now))
    tagging = inbox / "tagging"
    tagging.mkdir(exist_ok=True)
    batch, n = tagging / base, 1
    while True:
        try:
            batch.mkdir()
            break
        except FileExistsError:
            n += 1
            batch = tagging / f"{base}-{n}"
    for sub in ("singles", "albums"):
        (batch / sub).mkdir()
    for entry in entries:
        sub = "albums" if entry.is_dir() and not entry.is_symlink() else "singles"
        try:
            os.rename(entry, batch / sub / entry.name)
        except OSError as e:
            # Left in the inbox; the others go on.
            log(f"cannot take {entry.name}: {e}")
            continue
        log(f"taken: {entry.name} -> {batch.name}/{sub}")
    return batch


def is_mp3(name: str) -> bool:
    return name.lower().endswith(".mp3")


def is_junk(name: str) -> bool:
    low = name.lower()
    return (low in JUNK_NAMES or low.startswith("._")
            or os.path.splitext(low)[1] in JUNK_SUFFIXES)


def _move(src: Path, batch: Path, dest: Path) -> None:
    target = dest / src.relative_to(batch)
    target.parent.mkdir(parents=True, exist_ok=True)
    stem, suffix, n = target.stem, target.suffix, 1
    while target.exists() or target.is_symlink():
        n += 1
        target = target.with_name(f"{stem} ({n}){suffix}")
    os.rename(src, target)
    log(f"not imported: {target}")


def sweep(batch: Path, dest: Path, keep_mp3: bool) -> None:
    """keep_mp3: move out everything that is neither MP3 nor junk (before
    importing). Otherwise: delete junk and move out everything left."""
    deleted = 0
    for top, dirs, files in os.walk(batch, topdown=False):
        topp = Path(top)
        # Symlinks to folders are not walked into: treat them as files.
        names = files + [d for d in dirs if (topp / d).is_symlink()]
        for name in names:
            path = topp / name
            if keep_mp3:
                if not is_mp3(name) and not is_junk(name):
                    _move(path, batch, dest)
            elif is_junk(name):
                path.unlink()
                deleted += 1
            else:
                _move(path, batch, dest)
        if not keep_mp3:
            for d in dirs:
                p = topp / d
                if not p.is_symlink() and not any(p.iterdir()):
                    p.rmdir()
    if deleted:
        log(f"deleted junk: {deleted} files in {batch.name}")


def fix_modes(batch: Path) -> None:
    """Files 664, folders 2775, like files copied through Samba, so Navidrome
    (another user) can read the result. Files we don't own are left as they are."""
    for top, dirs, files in os.walk(batch):
        for name, mode in [(d, 0o2775) for d in dirs] + [(f, 0o664) for f in files]:
            path = os.path.join(top, name)
            if os.path.islink(path):
                continue
            try:
                os.chmod(path, mode)
            except PermissionError:
                log(f"cannot change permissions of {path}")


def online(urls: list[str], timeout: float = 10) -> bool:
    for url in urls:
        req = urllib.request.Request(url, headers={"User-Agent": "beets-importer/1.0"})
        try:
            urllib.request.urlopen(req, timeout=timeout).close()
        except urllib.error.HTTPError as e:
            if e.code >= 500:
                return False
        except (OSError, ValueError):
            return False
    # MusicBrainz allows one request per second: don't let beets' first
    # lookup come right after this one.
    time.sleep(1.5)
    return True


def run_beets(args: list[str]) -> int:
    return subprocess.run(["beet", "import", "-q", *args]).returncode


def forget(batch: Path) -> None:
    """Removes from the beets library (not from disk) what an interrupted
    import left there under the batch: whole albums, then loose items.
    Otherwise beets would skip the batch as a duplicate of itself."""
    subprocess.run(["beet", "remove", "-f", "-a", f"path:{batch}"])
    subprocess.run(["beet", "remove", "-f", f"path:{batch}"])


def process_batch(batch: Path, not_imported: Path) -> None:
    log(f"batch: {batch.name}")
    forget(batch)
    fix_modes(batch)
    sweep(batch, not_imported, keep_mp3=True)
    for args in (["-s", str(batch / "singles")], [str(batch / "albums")]):
        if has_files(Path(args[-1])):
            log(f"beets rc={run_beets(args)} for {Path(args[-1]).name}")
    sweep(batch, not_imported, keep_mp3=False)
    batch.rmdir()
    log(f"batch done: {batch.name}")


def check_once(inbox: Path, settle: int, now: float | None = None, online_fn=online) -> None:
    try:
        if not online_fn(ONLINE_URLS):
            log("offline, skipping (MusicBrainz or AcoustID do not answer)")
            return
        tagging = inbox / "tagging"
        if tagging.is_dir():
            for batch in sorted(p for p in tagging.iterdir() if p.is_dir()):
                log(f"resuming unfinished batch {batch.name}")
                try:
                    process_batch(batch, inbox / "not_imported" / batch.name)
                except OSError as e:
                    # Left in tagging/ and retried next time; new music goes on.
                    log(f"error in batch {batch.name}, left in tagging: {e}")
        now = time.time() if now is None else now
        entries = ready_entries(inbox, now, settle)
        if entries:
            batch = make_batch(inbox, entries, now)
            process_batch(batch, inbox / "not_imported" / batch.name)
    except OSError as e:
        log(f"error: {e}")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--once", action="store_true", help="run one check and exit")
    args = parser.parse_args(argv)
    inbox = Path(os.environ["INBOX_DIR"])
    interval = parse_duration(os.environ.get("CHECK_INTERVAL", "10m"))
    settle = parse_duration(os.environ.get("SETTLE_TIME", "2m"))
    os.umask(0o002)
    log(f"inbox {inbox}, check every {interval}s, settle time {settle}s")
    # docker stop sends SIGTERM: exit at once while waiting, or after the
    # check in progress (beets keeps running: it doesn't get the signal).
    state = {"busy": False, "stop": False}

    def on_term(signum, frame):
        if not state["busy"]:
            log("stopping")
            sys.exit(0)
        log("stopping after this check")
        state["stop"] = True

    signal.signal(signal.SIGTERM, on_term)
    with open(os.environ.get("LOCK_FILE", "/data/importer.lock"), "a") as lock:
        while True:
            state["busy"] = True
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                check_once(inbox, settle)
            finally:
                fcntl.flock(lock, fcntl.LOCK_UN)
                state["busy"] = False
            if args.once or state["stop"]:
                return 0
            time.sleep(interval)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
