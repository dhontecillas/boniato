# beets_importer: drop music, get it tagged

Copy music into the `inbox_music` folder of the Samba share and, a few minutes later, it is
in `music`, tagged, with cover art, in `Artist/Album/` folders, and Navidrome shows it. Under
the hood, [beets](https://beets.io) looks every song up in MusicBrainz (and AcoustID, by
the sound itself), writes the tags, fetches the cover and embeds it in the files.
There is no interface: the folders are the interface.

## Using it

```
dropbin/
  inbox_music/      ← drop here
    tagging/        what is being processed right now (don't touch)
    not_imported/   what could not be imported: check it and empty it by hand
  music/            the library (Navidrome)
```

- **Albums:** copy the album folder into `inbox_music`. A folder with several albums inside
  (e.g. `Artist/Album 1`, `Artist/Album 2`) is fine: every folder with songs is an album.
- **Loose songs:** copy them straight into `inbox_music`. Each one is matched on its own and
  ends up in `music/Non-Album/<Artist>/<Title>.mp3`.
- **When:** every 10 minutes the service takes what has not changed for 2 minutes. A folder
  is taken only when nothing inside it changed for 2 minutes, so a copy in progress is left
  alone. To process right away:
  `ssh -t boniato.ln sudo docker exec beets_importer importer --once`.
- **Only MP3.** FLAC, M4A, OGG and other formats are not converted: they go to
  `not_imported`.

What happens to each file:

| Case | Result |
|---|---|
| MusicBrainz finds a good match | Tags corrected, cover embedded, moved to `music/Artist/Album/NN Title.mp3`. |
| No confident match | Imported **with the tags it already had** (and the cover, if one is found). |
| Already imported before through the inbox | Not imported again: moved to `not_imported/`. |
| Other audio formats, PDFs, archives, videos, anything unknown | Moved to `not_imported/<batch>/`, never deleted. |
| Covers, `.nfo`, `.m3u`, `.cue`, `.log`, `.sfv`, `.DS_Store`, `Thumbs.db` | Deleted after the import (beets fetches or embeds the cover itself). |
| MusicBrainz or AcoustID unreachable | Nothing is taken: everything waits in the inbox for the next check. |

Things to know:

- beets only knows what came through the inbox. Music copied straight into `music` is not
  in its database: dropping the same album in the inbox imports it a second time, and
  Navidrome shows it twice.
- Files without tags get a title and track number from the file name (`fromfilename`).
  Fix wrong results by hand, e.g. with MusicBrainz Picard on a computer.
- The results belong to `dropbin:sambashare` with mode `664` (folders `2775`), like files
  copied through Samba: you can rename, move or delete them from any computer.

## Install

From **your computer**, at the root of the repo, after Docker, Samba and the registry
(`install/registry`):

```bash
./install/beets_importer/build.sh     # builds the image here, pushes it to the registry's bucket
./install/beets_importer/install.sh   # installs on boniato, pulling that image
```

### The image

`build.sh` builds the image on your computer (Python, beets and its plugins; no Node) and
pushes it to the S3 bucket that boniato's registry serves, as
`beets_importer:<tag>` and `beets_importer:latest`. `<tag>` is a hash of the files in
`files/image/`: the same files always give the same tag.

- It reads the bucket's credentials from `install/registry/s3_docker_registry`, or from the
  file given as its argument (`build.sh FILE`, same format). The key must be able to write.
- To push, it starts a temporary registry on `127.0.0.1:5000` of your computer, removed at
  the end. If port 5000 is taken: `BUILD_REGISTRY_PORT=5001 ./install/beets_importer/build.sh`.
- If the bucket already has the tag, it builds nothing. Run it again after changing
  `files/image/`: `importer.py`, or `BEETS_VERSION` in the `Dockerfile` to upgrade beets.
- It builds for `linux/amd64` (boniato).

### On boniato

`install.sh` computes the same tag and passes it to boniato. There, `server.sh` checks that
boniato's registry (`localhost:5000`) has `beets_importer:<tag>`; if it doesn't, it stops
and asks you to run `build.sh`. Then it creates the `inbox_music` folders in the share and
`/srv/docker/beets_importer`, writes the tag into `compose.yaml`, pulls the image and starts
the service. It asks for your sudo password on boniato. Run it again to apply setting changes
or a new image: the beets library and the settings are kept. Nothing is built on boniato.

## Logs

```bash
ssh -t boniato.ln sudo docker logs -f beets_importer  # what was taken, batches, not imported
ssh -t boniato.ln sudo cat /srv/docker/beets_importer/data/import.log  # beets' decisions (as-is, skipped)
ssh -t boniato.ln sudo docker exec beets_importer beet ls             # what beets has imported
```

## Settings (`/srv/docker/beets_importer/.env`)

Edit on boniato (`ssh -t boniato.ln sudo nano /srv/docker/beets_importer/.env`), then run
`./install/beets_importer/install.sh` again.

| Variable | Default | Meaning |
|---|---|---|
| `SAMBA_SHARE_DIR` | `/srv/samba/dropbin` | The Samba share. |
| `INBOX_DIR` | `${SAMBA_SHARE_DIR}/inbox_music` | Where music is dropped. |
| `MUSIC_DIR` | `${SAMBA_SHARE_DIR}/music` | The library, same folder Navidrome reads. |
| `CHECK_INTERVAL` | `10m` | Time between checks (`s`, `m`, `h`). |
| `SETTLE_TIME` | `2m` | How long nothing must change before a file or folder is taken. |
| `PUID` / `PGID` | ids of `dropbin` / `sambashare` | Set by the installer. |
| `TZ` | `Europe/Madrid` | Time zone of the logs. |

The beets configuration (plugins, folder layout) is `files/config.yaml` in this repo,
installed on every run.

## Files

| In this folder | Purpose |
|---|---|
| `build.sh` | Run on your computer: builds the image and pushes it to the registry's bucket (uses `lib/images.sh`). |
| `install.sh` | Run on your computer: sends `files/` and the image tag to boniato and runs `server.sh` there with sudo. |
| `server.sh` | Runs on boniato: checks the image is in the registry, installs, checks the share folders, pulls and starts the service. |
| `files/compose.yaml` | The container (`@IMAGE_TAG@` is replaced on install). |
| `files/.env.example` | All settings with their defaults. |
| `files/config.yaml` | beets configuration. |
| `files/image/` | `Dockerfile` (with `BEETS_VERSION`) and `importer.py`, the script that watches the inbox. Their hash is the image tag. |
| `tests/` | `run-unit.sh` (unit tests of `importer.py`) and `integration.sh` (end-to-end test of the image with generated MP3s). Both run locally in containers. |

On boniato, in `/srv/docker/beets_importer`: `compose.yaml`, `.env`, `.env.example`,
`config/config.yaml`, and `data/` (beets library `library.db`, `import.log`).

## Backup and restore

From your computer (nothing is left on the server):

```bash
./backup/beets_importer/backup.sh [LOCAL_DIR]
./restore/beets_importer/restore.sh beets_importer-YYYYmmdd-HHMMSS.tar.gz
```

Saved: `data/` (the beets library) and `.env`. Not saved: the music and the inbox (in the
Samba share, `backup/samba`), the config (installed from this repo) and the image (in the
registry's bucket). On a fresh server: restore Samba, install the registry, run `install.sh`,
then `restore.sh`.
