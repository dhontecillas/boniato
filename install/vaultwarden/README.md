# Vaultwarden

Password manager compatible with the Bitwarden apps, at
<https://vw.boniato.ln>.

## Why HTTPS, and which certificate

The web vault encrypts and decrypts in the browser with the Web Crypto API,
which browsers only allow on HTTPS pages: over plain HTTP the web vault can't
log in. The Bitwarden apps also expect HTTPS.

`boniato.ln` is local, so Let's Encrypt can't issue certificates for it.
Caddy signs the certificate with **its own local CA** (`tls internal`), and
each device trusts that CA once: see
[clients/caddy/README.md](../../clients/caddy/README.md).
`http://vw.boniato.ln` redirects to HTTPS. The other sites (www, n8n) stay
plain HTTP.

## Install

On your computer, after Docker and Caddy (re-run `install/caddy/install.sh`
first if Caddy was installed before HTTPS support):

```sh
./install/vaultwarden/install.sh
```

The first time it asks for an **admin page password**; only an Argon2 hash
of it is stored (`ADMIN_TOKEN` in `.env`). At the end it prints the CA's
fingerprint. The instructions to trust the CA are on <http://www.boniato.ln>.

## First account

Nobody can sign up on their own (`SIGNUPS_ALLOWED=false`). To create your
account:

1. Trust the CA on your computer (`clients/caddy/`).
2. <https://vw.boniato.ln/admin> → admin password → **Users** → **Invite
   User** → your email. There is no mail server, so no email is sent; the
   invitation only allows that address to register.
3. <https://vw.boniato.ln> → **Create account** with that email, and pick
   your **master password**. It can't be recovered: if you lose it, the
   vault is lost.

If registration still refuses, in the admin page turn on General settings →
"Allow new signups", create the account, and turn it off again.

Then, in each Bitwarden app or browser extension: on the login screen choose
**self-hosted** and enter `https://vw.boniato.ln` as the server URL.

## On the server

```
/srv/docker/vaultwarden/
    compose.yaml      image vaultwarden/server:latest, port 127.0.0.1:8222
    .env              TZ, ADMIN_TOKEN (Argon2 hash)
    data/             db.sqlite3, rsa_key* (sign logins), attachments/,
                      sends/, icon_cache/, config.json (admin page settings)
/srv/docker/caddy/conf/sites/vaultwarden.caddy
```

To change the admin password: delete the `ADMIN_TOKEN` line from `.env` and
re-run the install script. Note that settings saved from the admin page go
to `data/config.json`, which takes precedence over `compose.yaml`.

## Secrets for deployment scripts

To run deployment scripts on boniato with a project's `.env` stored in
Vaultwarden, unlocked with one password, see
[`clients/vaultwarden/usage/deployments`](../../clients/vaultwarden/usage/deployments/README.md).

## Away from home

The apps keep an encrypted offline copy of the vault: away from your network
you can read and use your passwords, but not save changes until boniato is
reachable again (at home, or through a VPN).

## Updating

Re-run `./install/vaultwarden/install.sh`, or on the server:

```sh
cd /srv/docker/vaultwarden && docker compose pull && docker compose up -d
```

## Backup and restore

`backup/vaultwarden/backup.sh` stops Vaultwarden for the few seconds the copy
takes and downloads `/srv/docker/vaultwarden`. Items in the vault are
encrypted with each user's master password, but the archive also holds the
server's signing keys and admin token hash: keep it private.

`restore/vaultwarden/restore.sh <archive>` (after
`install/vaultwarden/install.sh` on a fresh server) replaces the data. Also
restore **Caddy's** backup: it contains the local CA, so the devices keep
trusting the server.
