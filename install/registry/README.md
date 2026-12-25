# Docker registry (read-only, images in S3)

A private Docker registry on boniato that **only serves** the images kept in an
S3 bucket. Images are pushed to the bucket from elsewhere, for example with
videotag's `scripts/push-image.sh`, which runs a temporary registry on your
computer. boniato pulls them:

```sh
docker pull localhost:5000/<repository>:<tag>
```

and a service's `compose.yaml` can use `image: localhost:5000/<repository>:<tag>`.

- **Read-only.** The registry refuses pushes and deletes (maintenance
  read-only mode), so nothing on boniato can change the bucket.
- **Pulls only from boniato**, on `127.0.0.1:5000`. Docker trusts
  plain-HTTP registries on localhost, so neither TLS nor a daemon setting is
  needed.
- **A web UI to browse it**, [Joxit Docker Registry UI](https://github.com/Joxit/docker-registry-ui),
  at <https://registry.boniato.ln>, behind a user and password (see
  [Web UI](#web-ui)).
- **Nothing stored on boniato** except `compose.yaml` and the credentials.
  Layers are read from S3 on every pull and cached only by Docker's image store.

## The S3 key

The registry needs an access key for the bucket. Use a key that can **only
read** it. The read-only mode already refuses writes through the registry,
but a write key stored on an always-on server could still be used directly
against S3 if it ever leaked.

The IAM policy for the reader (replace `<bucket>`):

```json
{"Version": "2012-10-17", "Statement": [
  {"Effect": "Allow", "Action": ["s3:ListBucket", "s3:GetBucketLocation"],
   "Resource": "arn:aws:s3:::<bucket>"},
  {"Effect": "Allow", "Action": ["s3:GetObject"], "Resource": "arn:aws:s3:::<bucket>/*"}]}
```

In the AWS console: **IAM** → **Users** → **Create user** (no console access)
→ attach that policy as an inline policy → **Security credentials** →
**Create access key** ("Application running outside AWS").

## Install

Put the key in a file on **your computer**, in the format of videotag's
`s3_docker_registry.sh` (`export ` and quotes are optional, other lines are
ignored, and the file is read, never executed):

```sh
REGISTRY_S3_BUCKET=<bucket>
REGISTRY_S3_REGION=eu-west-3
REGISTRY_S3_KEY=<access key id>
REGISTRY_S3_SECRET=<secret access key>
# REGISTRY_S3_ENDPOINT=https://...    only for S3-compatible storage other than AWS
```

`chmod 600` it, keep it out of git, and run, after `install/docker` and
`install/caddy`:

```sh
./install/registry/install.sh path/to/credentials-file
```

The script:
1. Copies the credentials to boniato through SSH, in a temporary folder that is
   removed afterwards.
2. Writes them to `/srv/docker/registry/.env` (mode 600), with a new random
   `REGISTRY_HTTP_SECRET`.
3. Starts the registry and the UI, lists the repositories and tags in the
   bucket (which checks the key), and checks that a push is refused.
4. The first time, asks for the **user and password of the web UI** (user
   `admin` by default), and adds `https://registry.boniato.ln` to Caddy.
5. Checks the site through Caddy: refused without the password, working with it.

```
==> Reading the bucket (checks the S3 credentials)
    bjjref: latest, d56ebc7
==> Checking that pushes are refused
    refused (HTTP 405)
==> Choose the user and password for https://registry.boniato.ln
    User [admin]:
    Password:
    Password again:
==> Adding https://registry.boniato.ln to Caddy
==> Testing https://registry.boniato.ln through Caddy
    without password: refused (401)
    with password: OK
```

Running it again **without** the file updates `compose.yaml` and the images, and
keeps the credentials and the UI password. Running it **with** a file replaces them, for example
to rotate the key.

## Web UI

<https://registry.boniato.ln> lists the repositories, their tags, sizes,
digests and build history, and the `docker pull` command for each image (with
`localhost:5000`, the address on boniato).

- **Read-only**: the UI has no delete buttons; Caddy only lets `GET`, `HEAD`
  and `OPTIONS` through (anything else gets `405`); and the registry itself
  refuses writes.
- **Password**: Caddy asks for it (HTTP basic auth) before anything reaches the
  UI or the registry. Only its bcrypt hash is stored, in Caddy's site file.
- **HTTPS** with Caddy's local CA, like Vaultwarden, so the password isn't sent
  in clear over the network. `http://registry.boniato.ln` redirects to HTTPS.
  Each device must trust the CA: see <http://www.boniato.ln>.
- **Name**: devices that use `/etc/hosts` for the `*.boniato.ln` names need
  `registry.boniato.ln` added to the boniato line, e.g.
  `192.168.1.79 boniato.ln www.boniato.ln n8n.boniato.ln vw.boniato.ln registry.boniato.ln`.

To **change the user or password**, on boniato:

```sh
sudo rm /srv/docker/caddy/conf/sites/registry.caddy
```

then run `./install/registry/install.sh` again from your computer. It asks for
them again.

## On the server

```
/srv/docker/registry/          root only (700)
  compose.yaml                 from install/registry/files/compose.yaml:
                               registry (127.0.0.1:5000) and UI (127.0.0.1:5080)
  .env                         S3 bucket, region, key, HTTP secret (600)
/srv/docker/caddy/conf/sites/registry.caddy
                               https://registry.boniato.ln: UI user and password
                               hash, read-only methods, proxy to 127.0.0.1:5080
```

The UI's nginx serves the page and forwards `/v2/` to the registry over the
compose network, so the browser only talks to `registry.boniato.ln`.

- Logs: `cd /srv/docker/registry && docker compose logs [registry|ui]`
- `401`/`403`, `AccessDenied` or `NoSuchBucket` in the logs mean a wrong key,
  region or bucket.

## Listing the images

The registry API, on boniato:

```sh
curl -s http://127.0.0.1:5000/v2/_catalog                 # repositories
curl -s http://127.0.0.1:5000/v2/<repository>/tags/list   # tags of one
```

### Open-source tools

| Tool | Kind | Notes |
|---|---|---|
| [**regctl**](https://github.com/regclient/regclient) (regclient) | CLI | `regctl repo ls localhost:5000`, `regctl tag ls localhost:5000/<repo>`, `regctl image inspect ...` (size, layers, build date). Runs from its image `ghcr.io/regclient/regctl`, so there's nothing to install. Apache 2.0. |
| [**crane**](https://github.com/google/go-containerregistry/tree/main/cmd/crane) | CLI | `crane catalog localhost:5000`, `crane ls localhost:5000/<repo>`. Apache 2.0. |
| [**skopeo**](https://github.com/containers/skopeo) | CLI | `skopeo list-tags --tls-verify=false docker://localhost:5000/<repo>`. In Arch's repositories. Apache 2.0. |
| [**Joxit Docker Registry UI**](https://github.com/Joxit/docker-registry-ui) | Web UI | **Installed** at <https://registry.boniato.ln> (see [Web UI](#web-ui)). AGPL-3.0. |
| [**docker-registry-browser**](https://github.com/klausmeyer/docker-registry-browser) | Web UI | Similar, written in Ruby on Rails. MIT. |
| [**Harbor**](https://goharbor.io/) | Full registry | Users, image scanning, replication. Overkill here: it replaces the registry and needs a database. |

## Updating

```sh
./install/registry/install.sh
```

The images are `registry:2`, the same major version as the registry that
pushes to the bucket, so both read and write the same layout, and
`joxit/docker-registry-ui:2`.

## Backup and restore

```sh
./backup/registry/backup.sh [LOCAL_DIR]
./restore/registry/restore.sh registry-YYYYmmdd-HHMMSS.tar.gz
```

The backup holds only `/srv/docker/registry`, which includes **the S3 secret
key**: keep the archive safe. The UI's Caddy site, with the password hash, is in
Caddy's backup (`backup/caddy`). The images aren't in it; they stay in the S3
bucket. Instead of restoring, you can also run `install.sh` with the
credentials file again.
