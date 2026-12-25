# n8n

Workflow automation, at <http://n8n.boniato.ln>.

Install (on your computer, after Docker and Caddy):

```sh
./install/n8n/install.sh
```

Then open <http://n8n.boniato.ln> and create the owner account (the first
visit asks for it).

## On the server

```
/srv/docker/n8n/
    compose.yaml       image docker.n8n.io/n8nio/n8n:latest
    .env               timezone (taken from boniato at install time)
    data/              mounted at /home/node/.n8n: SQLite database
                       (workflows, executions, credentials, users), the
                       encryption key ("config"), event logs
/srv/docker/caddy/conf/sites/n8n.caddy    http://n8n.boniato.ln -> 127.0.0.1:5678
```

- n8n listens only on `127.0.0.1:5678`, so it can only be reached through
  Caddy.
- `N8N_SECURE_COOKIE=false` because the site is plain HTTP; without it n8n
  does not let you log in. If HTTPS is added later, remove it and set
  `N8N_PROTOCOL=https` and `WEBHOOK_URL=https://...`.
- `WEBHOOK_URL` is `http://n8n.boniato.ln/`: webhooks work from your local
  network only. Services on the internet (for example GitHub or Telegram) can't
  reach boniato.
- Usage data sent to n8n is turned off (`N8N_DIAGNOSTICS_ENABLED=false`).
- The `data/` folder belongs to uid 1000 (the `node` user in the image).

## Updating

Re-run `./install/n8n/install.sh`, or on the server:

```sh
cd /srv/docker/n8n && docker compose pull && docker compose up -d
```

n8n migrates its database on the first start of a new version. Take a backup
first: after a migration, the old version can't open the database.

## Backup and restore

`backup/n8n/backup.sh` stops n8n for the few seconds the copy takes (so the
SQLite database is consistent), archives `/srv/docker/n8n` and downloads it.

The archive holds the **encryption key together with the credentials it
decrypts**: treat it as secret. Without that key, restored credentials can't
be decrypted.

`restore/n8n/restore.sh <archive>` (after `install/n8n/install.sh` on a fresh
server) replaces the data folder with the one in the backup and restarts
n8n.
