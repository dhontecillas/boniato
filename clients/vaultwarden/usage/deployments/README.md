# Deployment secrets from Vaultwarden

Keep each project's `.env` in Vaultwarden, and run a deployment script with
those variables loaded after typing **one password** (the vault's master
password). The secrets are never written to disk, and neither Node nor npm is
installed on the server: the Bitwarden CLI runs inside a throwaway container.

```sh
with-secrets myproject -- ./deploy.sh
# Vaultwarden master password: ********
# with-secrets: loaded 4 variables from env/myproject
# ... deploy.sh runs with DB_PASSWORD, API_TOKEN, ... in its environment
```

## How it works

```
with-secrets myproject -- ./deploy.sh            (on boniato)
  │  master password ──stdin──▶ docker run --rm bw-env myproject
  │                               │ bw login --apikey      (API key from /etc/bw-env.conf)
  │                               │ bw unlock              (master password)
  │                               │ bw get notes env/myproject
  │  .env text ◀──stdout──────────┘ container exits, its /tmp (tmpfs) is gone
  │  parse KEY=VALUE lines, export them
  └▶ exec ./deploy.sh
```

- **The API key** (stored on the server) only lets the CLI *log in* without
  the new-device check. It **can't decrypt anything**: the vault contents are
  end-to-end encrypted, and only the master password unlocks them.
- **The master password** is asked on the terminal, or taken from the
  `BW_PASSWORD` environment variable (for a UI, see below). It reaches the
  container through a pipe, so it doesn't appear in `ps` or `docker inspect`.
  It is removed from the environment before your command runs.
- **The container** runs read-only, with no capabilities, and keeps the CLI's
  state in a `tmpfs`, so no vault data or session is left behind on disk. It
  uses the host network and pins `vw.boniato.ln` to `127.0.0.1`, so it goes
  through Caddy on boniato itself and trusts Caddy's local CA.
- **The `.env` text** is parsed literally, never executed: `$(...)`, backticks
  or `$VAR` in a value stay as text.

## Files

| File | Where it goes | What it does |
|---|---|---|
| `Dockerfile` | built on boniato as the image `bw-env` | Bitwarden CLI + Node runtime, only inside the image (npm is only used while building, and is not in the final image) |
| `get-env.sh` | inside the image, as `get-env` | logs in, unlocks, prints the notes of the item `env/PROJECT` |
| `with-secrets.sh` | boniato, `/usr/local/bin/with-secrets` | runs the container, loads the variables, runs your command |
| `/etc/bw-env.conf` | boniato, created by you | the API key (see setup step 3) |

## Store a project's secrets

In the web vault (<https://vw.boniato.ln>):

1. **New** → **Secure note**.
2. **Name**: `env/<project>`, e.g. `env/myproject`. The name must match exactly;
   `env/myproject-staging` is a different project.
3. **Notes**: the `.env` content:

   ```sh
   # comments and blank lines are ignored
   DB_PASSWORD=s3cr3t
   API_TOKEN="value with spaces"
   export REGION=eu-west-1        # "export " is allowed and removed
   ```

   One `KEY=VALUE` per line. One pair of surrounding `"` or `'` is removed;
   nothing else is interpreted. Multi-line values aren't supported.

### Use a separate Vaultwarden account for deployments (recommended)

Whoever has the master password can open **the whole vault**. If the account
you use for deployments only holds the `env/*` notes, a deployment UI, a
script or a leaked password can't reach your personal passwords. In the admin
page (<https://vw.boniato.ln/admin>) invite e.g. `deploy@boniato.ln`, create
that account (see `install/vaultwarden/README.md`), and keep the `env/*` notes
there. If you want to see them from your own account too, share them through
an organization.

## Setup on boniato (once)

All commands run **from this repository on your computer**, except where it
says *on boniato*. They need Docker installed on boniato (`install/docker`), a
user in the `docker` group, and Vaultwarden behind Caddy (`install/vaultwarden`).

1. **Get the API key** of the deployment account: web vault → **Settings** →
   **Security** → **Keys** → **View API key**. You need `client_id` and
   `client_secret`.

2. **Build the image on boniato**, sending this folder as the build context:

   ```sh
   tar --create --directory=clients/vaultwarden/usage/deployments . \
       | ssh boniato.ln docker build -t bw-env -
   ```

3. **Store the API key** in `/etc/bw-env.conf`, *on boniato*. `read` keeps the
   secret out of the shell history:

   ```sh
   read -rp 'client_id: ' id; read -rsp 'client_secret: ' secret; echo
   printf 'BW_CLIENTID=%s\nBW_CLIENTSECRET=%s\n' "$id" "$secret" \
       | sudo install -m 640 -o root -g docker /dev/stdin /etc/bw-env.conf
   unset id secret
   ```

   The file is readable by root and the `docker` group only. Anyone in the
   `docker` group is root-equivalent anyway, and is also who can run the tool.
   Other optional settings (`BW_SERVER`, `BW_RESOLVE`, `BW_CA`, `BW_IMAGE`) are
   described at the top of `with-secrets.sh`; the defaults fit boniato.

4. **Install the wrapper**:

   ```sh
   scp clients/vaultwarden/usage/deployments/with-secrets.sh boniato.ln:/var/tmp/
   ssh -t boniato.ln 'sudo install -m 755 /var/tmp/with-secrets.sh /usr/local/bin/with-secrets && rm /var/tmp/with-secrets.sh'
   ```

5. **Try it**, *on boniato*, after creating a note `env/test` with `HELLO=world`:

   ```sh
   with-secrets test -- printenv HELLO
   ```

## Use

```sh
with-secrets PROJECT -- COMMAND [ARGS...]
```

- The exit code is your command's, or `2` if the secrets couldn't be loaded
  (wrong password, no item `env/PROJECT`, server down). In that case the
  command doesn't run.
- The variables are only in the environment of `COMMAND` and its children.
  If the deploy script runs `docker compose`, compose sees them too and can use
  them in `compose.yaml` (`${DB_PASSWORD}`) or pass them to containers.

### From a deployment UI

The UI asks for the master password and starts `with-secrets` with it in the
`BW_PASSWORD` environment variable **of that child process only**. Don't put it
on the command line (visible in `ps`), and don't set it in the UI's own
environment. For example, in Python:

```python
import os, subprocess

env = {k: v for k, v in os.environ.items() if not k.startswith("BW_")}
env["BW_PASSWORD"] = password_from_the_form
result = subprocess.run(
    ["with-secrets", project, "--", "./deploy.sh"],
    env=env, cwd=project_dir, capture_output=True, text=True,
)
del env, password_from_the_form
```

- Serve the UI over HTTPS (behind Caddy with `tls internal`, like
  Vaultwarden), since the password travels in the form.
- Don't log the request body.
- **Rate limit:** each run logs in to Vaultwarden once. By default Vaultwarden
  allows a burst of 10 logins, then one per minute per IP. Every run on
  boniato counts as the same IP. That's plenty for deployments, but a UI
  shouldn't retry in a loop. If needed, raise it with `LOGIN_RATELIMIT_SECONDS`
  and `LOGIN_RATELIMIT_MAX_BURST` in Vaultwarden's `.env`.

## Maintenance

- **Update the Bitwarden CLI**: rebuild with a newer version (step 2 with
  `docker build --build-arg BW_VERSION=x.y.z -t bw-env -`). The version is
  pinned in the `Dockerfile` because new CLI releases occasionally need a newer
  Vaultwarden: update Vaultwarden first, then the CLI, and run step 5 again.
- **Rotate the API key**: web vault → **Settings** → **Security** → **Keys** →
  **Rotate API key**, then repeat step 3.
- **Changing the master password** needs no change here.
- **Remove**: `sudo rm /usr/local/bin/with-secrets /etc/bw-env.conf` and
  `docker image rm bw-env`, on boniato.

## Alternative: rbw (not used for now)

[`rbw`](https://github.com/doy/rbw) is an unofficial Bitwarden client written in
Rust, in Arch's repositories (`pacman -S rbw`). It works with Vaultwarden and
needs no Node, even inside a container. It's nice for interactive use: an
agent keeps the vault unlocked for a while, like `ssh-agent`, and
`rbw get env/myproject` prints the note.

It fits a UI badly, though. `rbw unlock` only accepts the password through
**pinentry** (there's no option to pass it in an environment variable or on
stdin), so a UI would need a fake pinentry program. Also, the long-running
agent keeps the keys in memory between runs, which is the opposite of
"unlocked only while the script runs".

**For now we prefer option 1, the `bw` CLI in a throwaway container (this
folder).**
