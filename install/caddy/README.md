# Caddy: the entry point of boniato

Caddy listens on **port 80 of boniato**, reachable from the local network,
and sends each request to the right service according to the host name.
Every other service publishes its port **only on the server's 127.0.0.1**, so
it can be reached only through Caddy.

```
  laptop ──http://www.boniato.ln──▶ boniato:80  Caddy ──▶ /var/www/caddy
  laptop ──http://n8n.boniato.ln──▶ boniato:80  Caddy ──▶ 127.0.0.1:5678 (n8n)
```

Install (on your computer, after Docker):

```sh
./install/caddy/install.sh
```

It runs again safely: it updates `compose.yaml`, the `Caddyfile` and the site
files from this repository and reloads Caddy without stopping it.

## On the server

```
/srv/docker/caddy/
    compose.yaml
    conf/Caddyfile        global options + "import sites/*.caddy"
    conf/sites/*.caddy    one file per site/service
    data/ config/         Caddy's own state
/var/www/caddy/           static site of www.boniato.ln
```

Caddy runs with `network_mode: host`. A container on a normal Docker
network has its own 127.0.0.1 and cannot reach ports that other services
publish on the server's 127.0.0.1; with host networking it can.

## Static site

Put files in `/var/www/caddy` on boniato; they are served at
`http://www.boniato.ln/`. No reload is needed for new files.

The install script manages some of them:

- `index.html`: the home page, with the instructions to trust the local CA
  on each platform and its fingerprint. Generated from
  `files/www/index.html.tmpl` and **overwritten on every install**: change
  the template, not the file on the server.
- `boniato-ca.crt`: the CA certificate (served as
  `application/x-x509-ca-cert`, so phones offer to install it).
- `ca/trust-boniato-ca.sh`, `ca/trust-boniato-ca.ps1`: copies of the scripts
  in `clients/caddy/` (shown as text in the browser).
- `helloworld.html`: test page, only added if missing.

## Putting a service behind Caddy

1. In the service's `compose.yaml`, publish its port on 127.0.0.1 only, on
   a port other than 80 and 8080:
   ```yaml
   ports:
     - "127.0.0.1:5678:5678"
   ```
2. Give the service a Caddy site file. The usual way, as n8n does: keep it in
   `install/<service>/files/<service>.caddy` and let the service's install
   script copy it to `/srv/docker/caddy/conf/sites/` and reload Caddy
   (`install/caddy/install.sh` keeps site files it doesn't know). Example:
   ```
   http://n8n.boniato.ln {
   	reverse_proxy 127.0.0.1:5678
   }
   ```
3. To reload by hand, on the server:
   ```sh
   cd /srv/docker/caddy && docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
   ```
4. Make the name resolve to boniato on every device: a line in
   `/etc/hosts` (Linux) or `C:\Windows\System32\drivers\etc\hosts` (Windows),
   or better, one DNS entry in your router for all of them:
   ```
   192.168.1.79  boniato.ln www.boniato.ln n8n.boniato.ln vw.boniato.ln
   ```

## HTTPS

Each site chooses by its address in its `sites/*.caddy` file:

- `http://name.boniato.ln { ... }`: plain HTTP only (www, n8n).
- `name.boniato.ln { tls internal ... }`: HTTPS with a certificate signed by
  Caddy's own local CA, "boniato local CA" (vaultwarden). Plain HTTP requests
  are redirected to HTTPS.

`boniato.ln` is not a public domain, so Let's Encrypt can't be used. Devices
must trust the local CA once: [clients/caddy/README.md](../../clients/caddy/README.md).
The CA (and its private key) is in `/srv/docker/caddy/data/caddy/pki/`;
Caddy creates it on its first start.
Caddy listens on ports 80 and 443.

## Backup and restore

`backup/caddy/backup.sh` saves `/srv/docker/caddy` (including the local CA) and `/var/www/caddy`;
`restore/caddy/restore.sh` puts them back (after `install/caddy/install.sh`
on a fresh server).
