# Navidrome on the boniato server

Self-hosted music library with a Spotify-like web UI. Phones use Subsonic-compatible
apps that download playlists and albums for offline playback while at home.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Server | **Navidrome** in Docker | Light, music-only, Subsonic API supported by many mobile apps. |
| Access | **`http://192.168.1.79:8081`**, plain HTTP, LAN only | Simple and nothing exposed to the internet. Phones sync at home and play offline elsewhere. |
| Names / DNS | **No DNS service.** Phones use the IP. Computers may add a hosts entry. | Phones can't edit `/etc/hosts`, the Movistar router (Askey RTF series) can't hold custom DNS records, and a DNS server on this machine would leave the whole home without DNS whenever the server is down. |
| Remote access | None (no Tailscale/VPN) | Downloads happen at home. |
| Library | `music` folder in the server's Samba share, mounted **read-only** | Files are added over Samba, and Navidrome never modifies them. |
| Server IP | `192.168.1.79`, already set statically on the server | Apps are configured with this IP. |

## Files

In this folder:

| File | Purpose |
|---|---|
| `install.sh` | Run on your computer: sends `files/` to boniato and runs `server.sh` there with sudo, like the other installers. |
| `server.sh` | Runs on boniato: installs the files, checks the settings and the music folder, starts Navidrome and confirms it responds. |
| `files/compose.yaml` | The Navidrome container. |
| `files/.env.example` | All settings with their defaults. |

On boniato:

| Path | Purpose |
|---|---|
| `/srv/docker/navidrome/compose.yaml` | From `files/compose.yaml`, replaced on every install. |
| `/srv/docker/navidrome/.env` | The settings. Created from `.env.example` on the first install, never overwritten. |
| `/srv/docker/navidrome/.env.example` | Current defaults, to compare with `.env` after an update. |
| `/srv/docker/navidrome/data/` | Database, cache, covers, owned by `PUID:PGID`. Backed up by `backup/navidrome` (see [Backup and restore](#backup-and-restore)). |

## Settings (`/srv/docker/navidrome/.env`)

To change a setting, edit the file on boniato and run `./install/navidrome/install.sh` again:

```bash
ssh boniato.ln sudo nano /srv/docker/navidrome/.env
```

| Variable | Default | Meaning |
|---|---|---|
| `SERVER_IP` | `192.168.1.79` | Server LAN IP, used for the checks and printed URLs. |
| `HTTP_PORT` | `8081` | Port published on the server. |
| `SAMBA_SHARE_DIR` | `/srv/samba/dropbin` | Folder of the Samba share on the server: the `dropbin` share created by `install/samba`. |
| `MUSIC_DIR` | `${SAMBA_SHARE_DIR}/music` | MP3 library. |
| `SCANNER_WATCHER_WAIT` | `10s` | Delay after the last file change before new files are scanned. `0` turns the watcher off. |
| `SCANNER_SCHEDULE` | `@every 24h` | Periodic full rescan as a safety net (cron syntax or `@every …`). `0` turns it off. |
| `NAVIDROME_VERSION` | `latest` | Image tag. Set a fixed version to control upgrades. |
| `PUID` / `PGID` | `1000` | User the container runs as. Must be able to read `MUSIC_DIR`; the installer makes it the owner of `data/`. |
| `TZ` | `Europe/Madrid` | Time zone. |
| `LOG_LEVEL` | `info` | `error`, `warn`, `info` or `debug`. |

## Install

From **your computer**, at the root of the repo, after Docker and Samba:

```bash
./install/navidrome/install.sh
```

It asks for your sudo password on boniato, then:

1. Installs `compose.yaml` in `/srv/docker/navidrome`, and creates `.env` with the defaults
   if there isn't one.
2. Creates the `music` folder in the `dropbin` share if it doesn't exist (owner
   `dropbin:sambashare`, mode `2775`, like the share), and checks that `PUID` can read it.
   It warns if some files inside can't be read.
3. Checks the port, pulls the image, starts Navidrome and waits until it answers.

Open `http://192.168.1.79:8081` and create the admin user, then add a user for each person.

Run it again to apply changes to `.env` or `compose.yaml`, or to upgrade (it pulls the
image). Users, playlists and settings are kept.

## Adding music

To have songs tagged and organized for you, copy them into the `inbox_music` folder of the
share instead: [beets_importer](../beets_importer/README.md) tags them, adds the cover and
moves them into `music` within about 10 minutes.

Copy files into the `music` folder of the Samba share, from any computer. Navidrome picks
them up automatically in three ways:

1. **Folder watcher (main mechanism).** Navidrome watches the music folder. About
   `SCANNER_WATCHER_WAIT` (10 s) after the last change it scans only what changed, so new
   songs appear within seconds of the copy finishing. Samba writes to the server's local
   disk, so the watcher sees those changes.
2. **Scheduled rescan.** Once a day (`SCANNER_SCHEDULE`) it rescans everything in case the
   watcher missed something.
3. **Manual.** In the web UI, as admin, use the scan button for a quick or full scan.
   Navidrome also scans on startup.

Tips:

- **Tags decide how the library looks**, not folder names: artist, album artist, album,
  track number, year and embedded cover art. Clean them with MusicBrainz Picard or beets
  before copying. A layout like `music/Artist/Album/01 - Title.mp3` helps but isn't required.
- **Permissions:** files must be readable by `PUID`. The share's masks (`create mask = 0664`,
  `directory mask = 2775`) already make everything copied through Samba readable. Files
  put there some other way may not be: the installer warns about them.
- **Playlists:** create them in the web UI or the apps. `.m3u` files in the music folder are
  also imported.
- Deleted or moved files are removed from the library on the next scan.

## Connecting

**Phones.** Add a Subsonic/Navidrome server with URL `http://192.168.1.79:8081` plus your
username and password, then mark playlists or albums for offline download.

- Android: Symfonium (paid, best offline sync), Tempus or Ultrasonic (open source).
- iPhone: Amperfy (open source), play:Sub, substreamer.
- iPhone: when the app asks to **find devices on your local network**, tap **Allow**. If
  you denied it, turn it on in Settings → Privacy & Security → Local Network.

**Computers.** Use the IP, or add a name to the hosts file:

```
192.168.1.79  music.boniato.ln
```

Then open `http://music.boniato.ln:8081`. A hosts file maps names to IPs only, so the port
stays in the URL. On Windows the file is `C:\Windows\System32\drivers\etc\hosts`, edited as
administrator.

**When the server is down**, the apps can't connect and play what's already downloaded.
Nothing else on the network is affected.

## Maintenance

Upgrade: run `./install/navidrome/install.sh` again. On boniato:

```bash
cd /srv/docker/navidrome
sudo docker compose logs -f navidrome     # logs
sudo docker compose restart navidrome     # restart
sudo docker compose down                  # stop (start again: install.sh, or "up -d")
```

## Moving an old install

Before this installer, `install.sh` ran on the server from a copy of the repo, with `data/`
and `.env` in that copy. If Navidrome runs like that, the installer stops and says where.
To move it to `/srv/docker/navidrome` keeping users and playlists:

```bash
./backup/navidrome/backup.sh                                # 1. your computer
ssh -t boniato.ln 'cd OLD_FOLDER && sudo docker compose down'   # 2. stop the old one
./install/navidrome/install.sh                              # 3. fresh install
./restore/navidrome/restore.sh navidrome-YYYYmmdd-HHMMSS.tar.gz  # 4. old data and .env
```

Then delete the old copy on the server when everything works.

## Backup and restore

From **your computer**, like the other services (the archive is downloaded and nothing is
left on the server):

```bash
./backup/navidrome/backup.sh [LOCAL_DIR]
./restore/navidrome/restore.sh navidrome-YYYYmmdd-HHMMSS.tar.gz
```

- **Saved:** `data/` (users, playlists, favorites, ratings, play counts) and `.env`.
- **Not saved:** the music, which is in the Samba share (`backup/samba`), and `data/cache`
  (covers and transcoded files, rebuilt by Navidrome).
- Navidrome is stopped for the few seconds the copy takes, so the database is consistent.
- The scripts find the folder through the `navidrome` container, so they also work with an
  install made by the old `install.sh` from a copy of the repo on the server.

To restore on a fresh server:

1. Restore the Samba share (`restore/samba`), so the music folder exists.
2. Run `./install/navidrome/install.sh`, as in [Install](#install).
3. Run `./restore/navidrome/restore.sh <archive>` from your computer. It replaces `data/`
   and `.env` (the current `.env` is kept as `.env.before-restore`). If the music folder of
   the restored `.env` doesn't exist, it stops before starting Navidrome.
