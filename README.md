# boniato server

Setup scripts for **boniato**, a headless Arch Linux server on the local network
(no X, no Wayland), administered over SSH.

## Layout

```
install/   # fresh install of software from scratch
backup/    # back up the data/config of each running service
restore/   # restore a backup after a fresh install
clients/   # scripts for the computers that use each service
```

Each piece of software gets **one subfolder in each of the three folders**, all
with the same name:

```
install/<software>/
backup/<software>/
restore/<software>/
```

The scripts in `install/`, `backup/` and `restore/` are run **on your
computer**. They connect to boniato over SSH and run the matching `server.sh`
there with sudo, so nothing needs to be copied to the server first:

```
install/samba/install.sh   ->  runs install/samba/server.sh on boniato
backup/samba/backup.sh     ->  runs backup/samba/server.sh, downloads the result
restore/samba/restore.sh   ->  uploads the archive, runs restore/samba/server.sh
lib/remote.sh              ->  the shared SSH helper
lib/images.sh              ->  builds an image here and pushes it to the registry's
                               bucket (used by install/beets_importer/build.sh)
```

The SSH destination is `boniato.ln`. Override it with the `BONIATO`
variable (a host, `user@host` or an alias from `~/.ssh/config`):
`BONIATO=me@192.168.1.10 ./backup/samba/backup.sh`.

Backups are never kept on the server: the archive is built in `/var/tmp`,
downloaded with `scp` and then deleted from the server.

Client-side setup for each service lives in `clients/<software>/`.

## Services

| Service | What it is | Clients |
|---|---|---|
| [samba](clients/samba/README.md) | shared folder for Windows and Linux devices | Linux auto-mount, Windows drive Z: |
| [docker](install/docker/README.md) | runs the other services, one folder each in `/srv/docker/<service>` | none |
| [caddy](install/caddy/README.md) | entry point on port 80: static site `www.boniato.ln`, proxy to the other services | browser |
| [n8n](install/n8n/README.md) | workflow automation at `n8n.boniato.ln` | browser |
| [vaultwarden](install/vaultwarden/README.md) | password manager at `https://vw.boniato.ln` (HTTPS, Caddy's local CA) | Bitwarden apps; [trust the CA](clients/caddy/README.md); [deployment secrets](clients/vaultwarden/usage/deployments/README.md) |
| [navidrome](install/navidrome/README.md) | music library at `http://192.168.1.79:8081`, music in the Samba share | browser; Subsonic apps on phones |
| [beets_importer](install/beets_importer/README.md) | tags music dropped in the share's `inbox_music` (MusicBrainz, cover art) and moves it to `music` | Samba: copy into `dropbin/inbox_music` |
| [registry](install/registry/README.md) | read-only Docker registry on `localhost:5000`, images kept in an S3 bucket; web UI at `https://registry.boniato.ln` (password) | `docker pull localhost:5000/<repo>` on boniato; browser (needs the CA) |

## Typical flow

1. Fresh Arch install on boniato.
2. Run `install/<software>/install.sh` for each service.
3. Run `restore/<software>/restore.sh <archive>` with a backup made earlier by
   `backup/<software>/backup.sh [local folder]`.
