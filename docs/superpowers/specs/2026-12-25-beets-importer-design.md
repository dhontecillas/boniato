# beets_importer: automatic tagging of music dropped in the Samba share

Date: 2026-12-25. Status: draft for approval (builder check done, answers included).

## Intent

Music is added to boniato by copying it into the Samba share `dropbin`. Navidrome
(`install/navidrome`) serves `/srv/samba/dropbin/music` and shows the library by its tags,
so badly tagged files make a messy library. Tagging by hand with Picard on a computer is
work. The goal: **drop files in a folder and find them, some minutes later, tagged, with
cover art, and organized in `music/`**, with nothing else to do. No user interface.

## Goals

- A folder `inbox_music` in the share, next to `music`: `/srv/samba/dropbin/inbox_music`.
- Accepts whole albums (a folder, or a folder tree with several albums) and loose songs.
- **Only MP3 files are imported.** Other audio formats (FLAC, M4A, OGG...) are not
  converted: they go to `not_imported/` (user's decision).
- Every 10 minutes (configurable) a service checks the inbox:
  - **Loose file** at the top of the inbox: taken if it was last changed more than
    2 minutes ago (configurable). Otherwise it waits for the next check.
    "Last changed" is the newer of the file's modification time (mtime) and change time
    (ctime). The user asked for mtime; ctime is added as builder's call because some copy
    tools (Windows Explorer, `cp -p`, `rsync -t`) set the source's old mtime on the copy,
    and Samba's "sticky write time" can stop mtime from moving during a copy. ctime can't
    be set by the client and every write updates it, so the 2-minute rule can't be fooled.
  - **Folder** at the top of the inbox: taken only when **every** file and folder inside
    it, at any depth, is older than 2 minutes. It is then processed whole, as an album, or
    as several albums if it has several album folders inside.
  - What is taken is moved to `inbox_music/tagging`, where beets works on it.
- beets fetches metadata online (MusicBrainz), writes the tags, fetches cover art and
  embeds it in the files, and moves the result into `music/`.
- **Files without a confident match are imported with the tags they already have**
  (beets `quiet_fallback: asis`), so they still end up in `music/`.
- Navidrome picks up the new files by itself (its folder watcher), with no extra step.

## Non-goals

- No web interface, no API, no notifications.
- No retagging of music that is already in `music/`. Only what goes through the inbox.
- No backup of the music itself (the Samba share has its own backup).
- No interactive matching. Corrections are done by hand afterwards (Picard on a computer).
- No knowledge of the music already in `music/`: it is **not** registered in the beets
  database (user's decision). Duplicates are only detected among files that came through
  the inbox; dropping an album that was copied straight into `music/` earlier imports it
  again (Navidrome would show it twice). Accepted.
- No conversion between formats.

## Anti-goals (would be a failure even if it "works")

- Taking a file or album while it is still being copied over Samba. (Accepted residual
  risk: a copy that pauses longer than `SETTLE_TIME`, e.g. a laptop going to sleep mid-copy.)
- Importing albums with their old tags because MusicBrainz or AcoustID was unreachable.
- Losing a file: anything that can't be imported must stay somewhere visible in the share.
- Files in `music/` that can't be renamed, edited or deleted through Samba.
- Node or npm on the server (standing rule for boniato).

## Constraints from the existing setup

- Repo layout: `install/beets_importer/`, `backup/beets_importer/`,
  `restore/beets_importer/`. Scripts run on the workstation and drive boniato over SSH with
  `lib/remote.sh`: `install.sh` + `server.sh` with a `files/` folder sent by
  `run_on_server_with_files`, like `install/n8n` and `install/navidrome`.
- Service folder on boniato: `/srv/docker/beets_importer`, docker compose.
- Samba share (`install/samba/server.sh`): folder `/srv/samba/dropbin`, owner
  `dropbin` (uid 966 on boniato), `force group = sambashare`, `create mask = 0664`,
  `directory mask = 2775`. Samba users connect as `dropbin`.
- Navidrome mounts `music/` read-only and runs as uid 1000, reading through the "others"
  permissions, so imported files must stay world-readable.
- boniato is headless Arch, no X. Installs must be tested locally before handing over, and
  tests must never touch boniato.

## Approaches considered

- **A. Own small image + script (chosen).** Alpine with Python, beets and its plugins,
  and a small script implementing the rules above. Does exactly what is wanted, supports
  loose songs and audio fingerprinting, no extra services.
- **B. beets-flask in "auto" mode.** Rejected: it does not support loose songs ("won't
  fix"), only copies (the inbox never empties), has no "import as-is when no match"
  fallback (below-threshold behaviour is undocumented and meant to be resolved in its UI),
  its web UI can't be disabled (runs Redis and workers in the container), and fingerprinting
  (chroma) is incompatible.
- **C. A ready-made beets image (e.g. linuxserver/beets) + the same script.** Rejected:
  the script is still needed, and the image adds a web UI and a process supervisor that
  aren't wanted.

The user chose A.

## Design

### Folders

```
/srv/samba/dropbin/
  music/                     Navidrome's library (existing)
  inbox_music/               drop files here
    tagging/                 batches being processed (created by the service)
    not_imported/            what beets could not import, per batch (created when needed)
/srv/docker/beets_importer/
  compose.yaml
  .env                       settings (created once from .env.example, like Navidrome)
  .env.example
  config/config.yaml         beets configuration (from files/, replaced on every install)
  data/library.db            beets database
  data/import.log            beets import log (what was matched, skipped, imported as-is)
```

`inbox_music`, `tagging` and `not_imported` are created by the installer with the share's
owner, group and mode (`dropbin:sambashare`, `2775`), like Navidrome's installer does for
`music`.

### Container

- Image built on boniato from `install/beets_importer/files/` (Dockerfile sent with the
  other files; `docker compose build`). Base `python:3-alpine` or `alpine:3` with
  `py3-pip`, `chromaprint` (for `fpcalc`), `ffmpeg` only if a chosen plugin needs it.
  beets and plugin dependencies installed with pip at a pinned version
  (`BEETS_VERSION` build argument). No Node.
- Runs as `dropbin`'s uid and `sambashare`'s gid, looked up on boniato at install time and
  written to `.env` (`PUID`, `PGID`), with `umask 002`. So new files are
  `dropbin:sambashare` `664` and folders `2775`, the same as files created through Samba.
- Mounts: the whole share `/srv/samba/dropbin` read-write, at the same path inside the
  container (so the paths in logs and the beets database match the server), as ONE mount
  so beets moves files from the inbox to `music/` instead of copying them (changed during
  the build; inbox and music must be inside the share); `config/` read-only; `data/`
  read-write.
- `restart: unless-stopped`. One process: the script loops (check, sleep `CHECK_INTERVAL`).
  No cron, no supervisor.
- Logs go to `docker logs` (one line per batch and per item: taken, imported, imported
  as-is, not imported).

### Settings (`.env`)

| Variable | Default | Meaning |
|---|---|---|
| `SAMBA_SHARE_DIR` | `/srv/samba/dropbin` | The share. |
| `INBOX_DIR` | `${SAMBA_SHARE_DIR}/inbox_music` | Where files are dropped. |
| `MUSIC_DIR` | `${SAMBA_SHARE_DIR}/music` | Library, same folder Navidrome reads. |
| `CHECK_INTERVAL` | `10m` | Time between checks. |
| `SETTLE_TIME` | `2m` | Minimum age of every file before it is taken. |
| `PUID` / `PGID` | uid of `dropbin` / gid of `sambashare` | Filled in by the installer. |
| `BEETS_VERSION` | a pinned version | Changing it and re-running install rebuilds the image. |
| `TZ` | `Europe/Madrid` | Log times. |

### One check, step by step

0. **Online check.** If MusicBrainz (`musicbrainz.org`) or AcoustID (`api.acoustid.org`)
   does not answer, log it and skip this run: nothing is taken, everything waits for the
   next check. In quiet mode beets treats a failed lookup like "no match", so without this
   check an outage would import whole albums as-is (builder's call). A failure in the
   middle of an import is an accepted residual risk.
1. **Recovery first.** If `tagging/` has batches left from a previous run (container
   stopped or crashed mid-import), process them again before taking anything new.
2. **List the top of the inbox**, ignoring `tagging`, `not_imported` and hidden names
   (starting with `.`).
3. **Decide what is ready**, with the rules in Goals. For a folder, the newest modification
   time of everything inside it (files and folders, any depth, found with `find`) must be
   older than `SETTLE_TIME`. An empty folder is left alone.
4. **Create a batch** `tagging/<YYYYmmdd-HHMMSS>/` and move the ready items into it with
   `mv` (same filesystem, atomic, keeps names). Loose files go to
   `tagging/<batch>/singles/`, folders to `tagging/<batch>/albums/`.
5. **Import with beets** (quiet, no questions):
   - `beet import -q -s tagging/<batch>/singles` — loose songs, matched one by one as
     recordings (singletons).
   - `beet import -q tagging/<batch>/albums` — every folder that holds audio files is an
     album (beets' default grouping), so a tree with several albums gives several imports.
6. **Clean up the batch.** What beets did not take stays in the batch. Then:
   - **Deleted** (known junk only): images (`.jpg`, `.jpeg`, `.png`, `.gif`, `.bmp`,
     `.webp`; covers are fetched or embedded by beets), `.nfo`, `.m3u`, `.m3u8`, `.cue`,
     `.log`, `.sfv`, `.DS_Store`, `._*`, `Thumbs.db`, `desktop.ini`, and empty folders.
   - **Moved to `not_imported/<batch>/`**, keeping relative paths: everything else. That
     is MP3s beets did not import (duplicates, unreadable files, errors), other audio
     formats, and unknown files (zip/rar archives, PDF booklets, videos...).
     Nothing unknown is ever deleted (builder's call).
   - Then the batch folder is removed. `not_imported/` is emptied by hand.

Only one check runs at a time (single loop in one container).

### beets configuration (`files/config.yaml`)

- `directory: /srv/samba/dropbin/music`, `library: /data/library.db`.
- `import`: `move: yes`, `write: yes`, `quiet: yes`, `quiet_fallback: asis`,
  `timid: no`, `resume: no`, `incremental: no`, `log: /data/import.log`,
  `duplicate_action: skip` (a duplicate stays in the batch and ends in `not_imported/`;
  only files imported through the inbox are known, see Non-goals).
- Only MP3s reach beets: either `ignore` other audio extensions, or the script moves
  non-MP3 audio to `not_imported/` before importing (builder's choice).
- Plugins: `musicbrainz` (must be listed explicitly in beets 2.x), `chroma` (AcoustID
  fingerprints, identifies songs with bad or missing tags), `fromfilename` (guesses title
  and track from the file name when tags are empty), `fetchart`, `embedart`, `lastgenre`
  (genre tags, used by Navidrome).
- `fetchart`: sources include the cover image already in the album folder (`filesystem`)
  first, then online sources. `embedart: auto: yes`. The fetched `cover.jpg` is also kept
  next to the album in `music/` (Navidrome uses either).
- `paths`: beets defaults:
  - albums: `$albumartist/$album%aunique{}/$track $title`
  - singletons: `Non-Album/$artist/$title`
  - compilations: `Compilations/$album%aunique{}/$track $title`
- `ignore`: beets defaults plus macOS/Windows junk (`._*`, `.DS_Store`, `Thumbs.db`,
  `desktop.ini`).

### Install, backup, restore

- `install/beets_importer/install.sh` (workstation) → `server.sh` (boniato), like Navidrome:
  checks Docker and the share, creates the inbox folders, installs `compose.yaml`,
  `config/config.yaml`, the Dockerfile and script; creates `.env` once (filling `PUID` and
  `PGID` from `dropbin`/`sambashare`); builds the image; starts the container; checks it is
  running and that the inbox is writable as `PUID:PGID`. Re-running updates the files and
  rebuilds, keeping `.env` and `data/`.
- `backup/beets_importer`: `data/` (library database and import log) and `.env`, with the
  container stopped while copying, same pattern as Navidrome. Music and inbox not included.
- `restore/beets_importer`: puts back `data/` and `.env` and starts the service.
- READMEs: `install/beets_importer/README.md` (how to use the inbox, what happens to
  unmatched and duplicate files, how to read the log, how to change settings). Main
  `README.md` services table gets a row. Navidrome's README "Adding music" mentions the
  inbox.

### Testing (local, never on boniato)

- Same approach as Navidrome: run `server.sh` as root in a throwaway container driving the
  local Docker, paths pointed to a scratch folder.
- Test audio generated locally (short tones with `ffmpeg`, tagged with fake and real-looking
  metadata). Real matches against MusicBrainz are limited to a couple of lookups (public
  service, rate limited); the as-is fallback, the settle rule, folder trees, loose songs,
  duplicates, recovery after a stop, permissions of the results and junk cleanup are
  checked with local files.

## Left to the builder

- Script language (POSIX shell or Python) and exact structure.
- Exact base image and pip pinning, as long as there is no Node.
- Log format.
- The test files and test harness.

## Change (2026-12-26): image built once, pulled from the registry

Approved by the user. Supersedes the parts above that build the image on boniato and the
`BEETS_VERSION` setting in `.env`.

- `install/beets_importer/build.sh` runs on the user's computer. The tag is the first 12
  hex characters of a sha256 over the names and contents of `files/image/` (`lib/images.sh`,
  `image_tag`; `__pycache__`/`.pyc` left out). It starts a temporary writable `registry:2`
  on `127.0.0.1:5000` with S3 storage, using the credentials in
  `install/registry/s3_docker_registry` by default (or a file given as argument). If the tag
  is missing, it builds for `linux/amd64` and pushes `beets_importer:<tag>` and `:latest`.
  The registry is always removed afterwards.
- `install.sh` computes the same tag and passes it to `server.sh`, which checks
  `127.0.0.1:5000` (boniato's read-only registry, not changed) for `beets_importer:<tag>`.
  If it's missing, the install stops and says to run `build.sh`. Otherwise it writes the
  tag into `compose.yaml` (`@IMAGE_TAG@`) and pulls. The service is pinned to the hash,
  never to `latest`.
- `BEETS_VERSION` lives only in the Dockerfile. Old installs' `image/` folder and
  `beets_importer:local` image are removed.
