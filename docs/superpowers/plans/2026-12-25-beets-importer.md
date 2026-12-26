# beets_importer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A dockerized service on boniato that takes settled music from `/srv/samba/dropbin/inbox_music`, tags it with beets (MusicBrainz, AcoustID, cover art) and moves it into `/srv/samba/dropbin/music`, plus its install, backup and restore scripts.

**Architecture:** One container built on boniato (`python:3-alpine` + beets via pip + `chromaprint`), running `importer.py`: a loop that every `CHECK_INTERVAL` checks the internet, recovers unfinished batches, moves settled inbox entries into `inbox_music/tagging/<batch>/{singles,albums}`, runs `beet import -q` on them, then sorts leftovers into junk (deleted) and `not_imported/<batch>/`. Install/backup/restore follow the existing pattern: a workstation script that drives a `server.sh` on boniato through `lib/remote.sh`.

**Tech Stack:** bash, docker compose, Python 3 (stdlib only for `importer.py`), beets 2.15.0 with plugins `musicbrainz chroma fromfilename fetchart embedart lastgenre`, unittest.

**Spec:** `docs/superpowers/specs/2026-12-25-beets-importer-design.md`

## Global Constraints

- No Node or npm anywhere (image included).
- Repo is not under git: there are **no commit steps**. Never run anything against boniato (`boniato.ln`, 192.168.1.79); tests run locally only, with names pinned to local paths/containers.
- Service name and container name: `beets_importer`. Server folder: `/srv/docker/beets_importer`. Share: `/srv/samba/dropbin`, inbox `inbox_music`, library `music`.
- Container runs as the uid of user `dropbin` and the gid of group `sambashare` (looked up on the server at install), umask `002`: results are `664` files / `2775` folders.
- Defaults: `CHECK_INTERVAL=10m`, `SETTLE_TIME=2m`, `TZ=Europe/Madrid`, `BEETS_VERSION=2.15.0`.
- "Last changed" = max(mtime, ctime); for a folder, the max over the folder and everything inside it.
- Only `.mp3` (case-insensitive) is imported. Junk deleted after import: `.jpg .jpeg .png .gif .bmp .webp .nfo .m3u .m3u8 .cue .log .sfv`, names `.DS_Store`, `Thumbs.db`, `desktop.ini`, names starting with `._`, and empty folders. Everything else goes to `not_imported/<batch>/`, never deleted.
- beets import options: `move: yes`, `write: yes`, `quiet: yes`, `quiet_fallback: asis`, `timid: no`, `resume: no`, `incremental: no`, `duplicate_action: skip`, `log: /data/import.log`.
- Online check hosts: `https://musicbrainz.org/ws/2/` and `https://api.acoustid.org/v2/lookup`. Any HTTP answer below 500 = reachable.
- Existing scripts never prune Docker images; remove only test resources you created.

## Review Focus

1. **File names with spaces, accents, quotes or uppercase `.MP3`** (typical from Windows/macOS over Samba) must be batched, imported and swept like any other → test `test_sweep_odd_names` (Task 1) and the integration song `Señor "Ñu" 01.MP3` (Task 3).
2. **Copy tools that set an old mtime** on a file still being written must not make it "ready" → test `test_old_mtime_new_ctime_not_ready` (Task 1).
3. **A batch name that already exists** (two checks in the same second, or a leftover batch) must not merge or overwrite → test `test_make_batch_name_collision` (Task 1).
4. **Container stopped mid-import** leaves a batch in `tagging/`; the next run must finish it before taking new items → integration case "recovery" (Task 3).
5. **Inbox missing or not writable** (share not mounted, permissions changed) must log one error per check and keep looping, not crash-loop → test `test_check_once_missing_inbox` (Task 1).

---

### Task 1: `importer.py` core logic with unit tests

**Files:**
- Create: `install/beets_importer/files/image/importer.py`
- Create: `install/beets_importer/tests/test_importer.py`
- Create: `install/beets_importer/tests/run-unit.sh` (runs the tests in `python:3-alpine`, mounting `files/image` and `tests` read-only: `docker run --rm -v ...:/app:ro -v ...:/tests:ro -w /tests python:3-alpine python -m unittest -v test_importer` with `PYTHONPATH=/app`)

**Interfaces (Produces, all in `importer.py`):**
- `parse_duration(text: str) -> int` — seconds; accepts `90`, `30s`, `2m`, `1h`; raises `ValueError` otherwise.
- `last_change(path: Path) -> float` — max(mtime, ctime), recursive for folders, `lstat` (symlinks not followed).
- `ready_entries(inbox: Path, now: float, settle: int) -> list[Path]` — top-level entries of `inbox`, sorted by name, skipping names starting with `.`, `tagging`, `not_imported`, folders with no files at any depth, and anything with `now - last_change < settle`.
- `make_batch(inbox: Path, entries: list[Path], now: float) -> Path` — creates `inbox/tagging/<YYYYmmdd-HHMMSS>[-N]/` (local time; `-2`, `-3`… if taken), moves files into `singles/` and folders into `albums/` with `os.rename`, returns the batch path.
- `sweep(batch: Path, dest: Path, keep_mp3: bool) -> None` — walks `batch`; if `keep_mp3`, moves every file that is neither `.mp3` nor junk to `dest`, keeping its path relative to `batch`; else deletes junk and moves every remaining file to `dest`, then removes empty folders (not `batch` itself). Creates `dest` only when something is moved.
- `is_junk(name: str) -> bool`, `is_mp3(name: str) -> bool`.
- `online(urls: list[str], timeout: float = 10) -> bool`.
- `run_beets(args: list[str]) -> int` — `subprocess.run(["beet", "import", "-q", *args])`, returns the exit code.
- `process_batch(batch: Path, not_imported: Path) -> None` — `sweep(keep_mp3=True)`, then `run_beets(["-s", singles])` if `singles` has files, `run_beets([albums])` if `albums` has files, then `sweep(keep_mp3=False)`, then remove the batch folder. `not_imported` here is `inbox/not_imported/<batch name>`.
- `check_once(inbox: Path, settle: int, now: float | None = None, online_fn=online) -> None` — order: online check (skip with one log line if down), every folder in `tagging/` (oldest first) through `process_batch`, then `ready_entries` → `make_batch` → `process_batch`. Any `OSError` is logged and the check returns.
- `main(argv: list[str]) -> int` — reads env `INBOX_DIR`, `CHECK_INTERVAL`, `SETTLE_TIME`; `os.umask(0o002)`; takes an exclusive `fcntl.flock` on `/data/importer.lock` around each check; `--once` runs one check and exits; otherwise loops forever, sleeping `CHECK_INTERVAL` between checks. Logs to stdout, flushed, one line per event: `taken`, `batch`, `beets rc=N`, `not imported: <path>`, `deleted junk: <n> files`, `offline, skipping`.

- [ ] **Step 1: Write the failing tests** in `tests/test_importer.py` (unittest, temp dirs, `os.utime` to age files, `online_fn` and `run_beets` patched with `unittest.mock`):
  - `test_parse_duration`: `"90"→90`, `"30s"→30`, `"2m"→120`, `"1h"→3600`; `"2x"` and `""` raise `ValueError`.
  - `test_old_file_ready` / `test_new_file_not_ready`: file aged with `os.utime` to `now-300` is returned when `now` is passed as `time.time()+300`; a fresh file with `now=time.time()` and `settle=120` is not.
  - `test_old_mtime_new_ctime_not_ready`: create a file, `os.utime` it to 10 years ago, call with `now=time.time()`, `settle=120` → not ready (ctime is now).
  - `test_folder_waits_for_newest_file`: folder with an old file and a fresh file in a nested subfolder → not ready; both old (`now` in the future) → ready.
  - `test_skips_hidden_tagging_not_imported_and_empty_dirs`.
  - `test_make_batch_splits_singles_and_albums`: one file + one folder → `singles/<file>`, `albums/<folder>/...`, both gone from the inbox.
  - `test_make_batch_name_collision`: two calls with the same `now` → second batch ends with `-2`, first untouched.
  - `test_sweep_keep_mp3_moves_other_audio`: `a.mp3`, `b.flac`, `cover.jpg` → after `keep_mp3=True`: `a.mp3` and `cover.jpg` stay, `dest/<rel>/b.flac` exists.
  - `test_sweep_final_deletes_junk_moves_rest`: `x.mp3`, `cover.jpg`, `notes.nfo`, `._x.mp3`, `booklet.pdf`, `sub/empty/` → after `keep_mp3=False`: junk gone, `dest/x.mp3` and `dest/booklet.pdf` exist, no empty folders left under batch.
  - `test_sweep_odd_names`: `Señor "Ñu" 01.MP3` and `it's here.mp3` handled as mp3 and moved with names intact.
  - `test_process_batch_calls_beets`: patched `run_beets` records calls → `["-s", ".../singles"]` and `[".../albums"]`; skipped for an empty side; batch folder removed afterwards.
  - `test_check_once_offline_takes_nothing`: `online_fn` returns False → inbox unchanged, no `tagging/`.
  - `test_check_once_recovers_before_new`: an existing `tagging/old-batch` is processed before a new ready entry (order of patched `run_beets` calls).
  - `test_check_once_missing_inbox`: inbox path does not exist → returns without raising.

- [ ] **Step 2: Run `install/beets_importer/tests/run-unit.sh`** — Expected: errors, `importer` module not found.

- [ ] **Step 3: Implement `importer.py`** with the interfaces above, stdlib only. Shebang `#!/usr/bin/env python3`, executable.

- [ ] **Step 4: Run `install/beets_importer/tests/run-unit.sh`** — Expected: all tests `ok`.

### Task 2: Image, beets config and compose

**Files:**
- Create: `install/beets_importer/files/image/Dockerfile`
- Create: `install/beets_importer/files/config.yaml`
- Create: `install/beets_importer/files/compose.yaml`
- Create: `install/beets_importer/files/.env.example`

**Interfaces:**
- Consumes: `importer.py` (Task 1).
- Produces: image `beets_importer:local` with `/usr/local/bin/importer` (the script) as entrypoint and `beet` on PATH; env `BEETSDIR=/config`; volumes `/config` (ro), `/data` (rw), `${INBOX_DIR}` and `${MUSIC_DIR}` mounted at the same path inside; compose project `name: beets_importer`, service/container `beets_importer`, `user: "${PUID}:${PGID}"`, `restart: unless-stopped`, env `INBOX_DIR CHECK_INTERVAL SETTLE_TIME TZ`; `.env` keys `SAMBA_SHARE_DIR INBOX_DIR MUSIC_DIR CHECK_INTERVAL SETTLE_TIME PUID PGID BEETS_VERSION TZ` (PUID/PGID lines present with placeholder `0` and the comment "filled in by the installer").

- [ ] **Step 1: Dockerfile.** `FROM python:3-alpine`, `ARG BEETS_VERSION=2.15.0`, `apk add --no-cache chromaprint tzdata`, `pip install --no-cache-dir "beets[chroma,fetchart,embedart,lastgenre]==${BEETS_VERSION}"`, copy `importer.py` to `/usr/local/bin/importer`, `RUN beet version` as a build check, `ENV BEETSDIR=/config PYTHONUNBUFFERED=1`, `ENTRYPOINT ["importer"]`. compose passes `BEETS_VERSION` as a build arg.
- [ ] **Step 2: `config.yaml`** with `directory: /srv/samba/dropbin/music`, `library: /data/library.db`, `statefile: /data/state.pickle` (config dir is read-only), the import options from Global Constraints, `plugins: musicbrainz chroma fromfilename fetchart embedart lastgenre`, `fetchart: {sources: [filesystem, coverart, itunes, amazon, albumart]}`, `embedart: {auto: yes}`, `ignore` = beets defaults (`.*`, `*~`, `System Volume Information`, `lost+found`) plus `Thumbs.db`, `desktop.ini`. Paths: beets defaults (no `paths:` key). Note in a comment that `directory` must equal `MUSIC_DIR` (server.sh rewrites it, Task 4).
- [ ] **Step 3: Verify the image builds and beets loads every plugin:** `docker build -t beets_importer:local install/beets_importer/files/image && docker run --rm -v $PWD/install/beets_importer/files/config.yaml:/config/config.yaml:ro -e BEETSDIR=/config --tmpfs /data --entrypoint beet beets_importer:local version` — Expected: output lists `plugins: chroma, embedart, fetchart, fromfilename, lastgenre, musicbrainz`, and `docker run --rm --entrypoint sh beets_importer:local -c 'command -v node npm fpcalc'` prints only the `fpcalc` path.

### Task 3: Integration test against the real image

**Files:**
- Create: `install/beets_importer/tests/integration.sh`

**Interfaces:**
- Consumes: image and config from Task 2, `importer --once` from Task 1.
- Produces: a script that exits 0 only if every case passes, and cleans up its containers and scratch folder (files created as other uids are chowned back with a container before removal; no `rm -rf` inside `sh -c`).

- [ ] **Step 1: Write `integration.sh`**: scratch folder under `$TMPDIR` (scratchpad), test share `share/{inbox_music,music}` owned `966:<gid>` mode 2775 (set via a root container), MP3 test tones generated in a throwaway `alpine` container with `ffmpeg` (`sine` source, 5 s, id3 tags with artist `Zzqx Test Artist`, so no online match). Runs `docker run --rm --user 966:<gid> --network host -e SETTLE_TIME=5s ... beets_importer:local --once` with the inbox and music mounted at the same paths. Cases, each with assertions on the file tree:
  - **album**: folder `Album One/` with 2 tracks + `cover.jpg` + `info.nfo`, aged with `touch -d` and waited past 5 s of ctime → both tracks under `music/Zzqx Test Artist/<album>/`, embedded cover present (`beet`-free check: file size grew or `ffprobe` shows an attached picture), inbox and `tagging/` empty, no `not_imported`.
  - **loose song** `Señor "Ñu" 01.MP3` → under `music/Non-Album/Zzqx Test Artist/`.
  - **not settled**: a file written 1 s before the run → still in the inbox.
  - **other formats/unknown**: `x.flac` and `booklet.pdf` inside an album folder → in `not_imported/<batch>/albums/...`.
  - **duplicate**: the same album dropped again → its tracks in `not_imported/`.
  - **recovery**: a pre-made `tagging/20200101-000000/albums/Album Two/` → imported in the same run.
  - **permissions**: every new file under `music/` is `664` and owned `966:<gid>`; folders `2775`.
  - **offline**: run with `--network none` → inbox untouched, log contains `offline, skipping`.
- [ ] **Step 2: Run `install/beets_importer/tests/integration.sh`** — Expected: each case prints `PASS`, script exits 0. Fix `importer.py`/`config.yaml` until it does (re-run `run-unit.sh` after any change to `importer.py`).
- [ ] **Step 3: One real lookup (manual, once):** put a short public-domain MP3 with correct tags in the test inbox and run `--once` with network; check `data/import.log` shows a match rather than `asis`. If no such file is at hand, record "not tested with a real match" in the final report.

### Task 4: Install scripts and README

**Files:**
- Create: `install/beets_importer/install.sh` (workstation; same shape as `install/navidrome/install.sh`: sources `lib/remote.sh`, `run_on_server_with_files "$HERE/server.sh" "$HERE/files"`)
- Create: `install/beets_importer/server.sh` (boniato, root)
- Create: `install/beets_importer/README.md`
- Modify: `README.md` (services table row), `install/navidrome/README.md` ("Adding music": mention `inbox_music`), `.gitignore` only if a new private path appears.

**Interfaces:**
- Consumes: `files/` from Task 2.
- Produces: on the server `/srv/docker/beets_importer/{compose.yaml,.env,.env.example,config/config.yaml,image/,data/}`; `data/` owned `PUID:PGID` `0750`; `.env` mode `600`; inbox folders `inbox_music`, `inbox_music/tagging`, `inbox_music/not_imported` created `dropbin:sambashare 2775` if missing.

- [ ] **Step 1: Write `server.sh`** following `install/navidrome/server.sh` (root check, Docker check, `.env` created once from `.env.example`, `set -a; . ./.env`). Specific to this service: fail with "Install Samba first (install/samba/install.sh)" if user `dropbin`, group `sambashare` or `SAMBA_SHARE_DIR` is missing; on first creation of `.env` write `PUID=$(id -u dropbin)` and `PGID=$(getent group sambashare | cut -d: -f3)` into it with `sed`; install `config.yaml` into `config/` with its `directory:` line set to `MUSIC_DIR`; check `MUSIC_DIR` exists; `setpriv --reuid=$PUID --regid=$PGID --clear-groups test -w` on inbox and music (fail with the path if not); `docker compose build --pull` then `up -d --remove-orphans`; wait up to 20 s for `docker inspect -f '{{.State.Running}}' beets_importer` = `true` and no restart loop (`RestartCount` unchanged over 5 s); print the inbox path, the settings path and the log command.
- [ ] **Step 2: Test `server.sh` in the fake-server container** (as done for Navidrome: `alpine` + `bash docker-cli docker-cli-compose iproute2 setpriv coreutils findutils`, Docker socket mounted, a test copy of `server.sh` with `DIR=` pointed at the scratch folder, and a `dropbin` user (uid 966) and `sambashare` group created in that container). Expected: (a) without the share → exits 1 with the Samba message; (b) with the share → `PUID=966` and the right `PGID` in `.env`, container running, inbox folders `2775`; (c) re-run keeps `.env` and `data/`; (d) a test MP3 dropped in the inbox and `docker exec beets_importer importer --once` imports it.
- [ ] **Step 3: Write `install/beets_importer/README.md`**: what it does (one paragraph), how to use the inbox (albums in folders, loose songs at the top, wait ~10 min), what happens to unmatched (imported with their own tags), duplicates and non-MP3 (`not_imported/`, empty it by hand), the 2-minute rule, "process now" (`ssh boniato.ln sudo docker exec beets_importer importer --once`), logs (`docker logs beets_importer`, `data/import.log`), settings table (`.env` keys and defaults), changing settings (edit `.env` on boniato, re-run install), music already in `music/` is unknown to beets so it can be duplicated, layout on the server, backup/restore commands.
- [ ] **Step 4: Update the main `README.md` table and Navidrome's "Adding music"** (one bullet: drop into `inbox_music` to have it tagged; `music/` still works for already-tagged files).

### Task 5: Backup and restore

**Files:**
- Create: `backup/beets_importer/backup.sh`, `backup/beets_importer/server.sh`
- Create: `restore/beets_importer/restore.sh`, `restore/beets_importer/server.sh`

**Interfaces:**
- Consumes: `lib/remote.sh` `backup_from_server NAME SCRIPT LOCAL_DIR` / `restore_to_server ARCHIVE SCRIPT`; server layout from Task 4.
- Produces: archive containing `data/` and `.env` relative to `/srv/docker/beets_importer` (no music, no inbox, no `image/`, no `config/`: those come from the repo).

- [ ] **Step 1: Write the four scripts** mirroring `backup/navidrome` and `restore/navidrome`, with `DIR=/srv/docker/beets_importer` fixed instead of the container label lookup. Backup stops the container while copying (trap restarts it). Restore requires an existing install, checks the archive has `data/library.db`, runs `docker compose down`, keeps `.env` as `.env.before-restore`, replaces `data/` and `.env` (`--same-owner --numeric-owner`), `up -d`, and checks the container is running.
- [ ] **Step 2: Test in the fake-server container** after Task 4's install with one imported song: backup → archive lists only `data/…` and `.env`, container running afterwards; delete `data/library.db`, restore → `docker exec beets_importer beet ls` lists the song again.
- [ ] **Step 3: Clean up**: remove test containers, the `beets_importer:local` image, the fake-server image and scratch folders. Do not prune.

### Final report to the user

List what was tested and how, what was not (anything on boniato; the SSH step of `lib/remote.sh`; real MusicBrainz match if Task 3 Step 3 was skipped), and the commands to run: `./install/beets_importer/install.sh`.
