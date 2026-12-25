# Docker on boniato

`./install/docker/install.sh` (run on your computer) installs on boniato:

- `docker`, the `docker compose` command (package `docker-compose`) and
  `docker-buildx`;
- `/etc/docker/daemon.json`: container logs rotated at 10 MB × 3 files, and
  `live-restore`, so containers keep running while the daemon restarts;
- `/srv/docker`, the folder for all services;
- your SSH user in the `docker` group, so `docker` works without sudo
  (after logging in again). Note that this group is equivalent to root.

## How services are laid out

Every service that runs in Docker gets one folder:

```
/srv/docker/<service>/
    compose.yaml      what to run
    .env              settings and secrets for compose.yaml (if needed)
    data/             everything the service stores, bind-mounted into
                      the containers
```

Services keep their data in **bind mounts under their own folder**
(`./data:/var/lib/whatever`), not in named Docker volumes. That way one
service is one folder: backing it up is archiving that folder, and restoring
it on a fresh install is putting the folder back and running
`docker compose up -d`. Images are not backed up; they are downloaded again.

Each service still gets its own `install/`, `backup/` and `restore/`
subfolders in this repository, like Samba.

To manage a service on the server:

```sh
cd /srv/docker/<service>
docker compose up -d        # start, or apply changes to compose.yaml
docker compose logs -f      # follow logs
docker compose pull && docker compose up -d   # update images
docker compose down         # stop
```

Containers with `restart: unless-stopped` in `compose.yaml` start again on
boot by themselves, because `docker.service` is enabled.

## Backup and restore

Docker itself has almost nothing to back up: `backup/docker/backup.sh` saves
only `/etc/docker`, and `restore/docker/restore.sh` puts it back. The data of
the services is backed up by each service's own scripts.

## Things to know

- **Firewall:** Docker writes its own firewall rules. A port published with
  `ports: - "8080:80"` is reachable from the whole network even if ufw
  says otherwise. To keep a port only on the server, publish it as
  `"127.0.0.1:8080:80"`.
- **Kernel upgrades:** after `pacman -Syu` upgrades the kernel, reboot before
  restarting docker; until then the kernel modules it needs are gone. The
  install script checks for this.
