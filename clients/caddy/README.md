# Trusting boniato's local CA

HTTPS sites on boniato (for now only `https://vw.boniato.ln`) use certificates
signed by **Caddy's own certificate authority**, "boniato local CA". Every
device has to trust that CA **once**; after that, all current and future
`tls internal` sites work without warnings. Plain-HTTP sites (www, n8n) don't
need it.

**<http://www.boniato.ln>** has these same instructions for every platform,
with the download links and the CA's fingerprint, so devices without this
repository (phones, other computers) can follow them. `install/caddy/install.sh`
generates that page. The CA certificate is at
**<http://www.boniato.ln/boniato-ca.crt>**, and the scripts at
`http://www.boniato.ln/ca/`. It is public: only the CA's
private key, which never leaves Caddy's data folder, must stay secret.

**Check the fingerprint.** The certificate is downloaded over plain HTTP, so
before trusting it compare its SHA256 fingerprint with the one that
`install/caddy/install.sh` prints, or with this command on boniato:

```sh
sudo openssl x509 -noout -fingerprint -sha256 -in /srv/docker/caddy/data/caddy/pki/authorities/local/root.crt
```

The scripts below show it and ask before installing anything.

## Linux

```sh
./clients/caddy/linux/trust-boniato-ca.sh      # as your user, not with sudo
# or, without this repository:
curl -fsSO http://www.boniato.ln/ca/trust-boniato-ca.sh && bash trust-boniato-ca.sh
```

Linux has no single certificate store. The script adds the CA to:
- the system store (curl and other command line tools);
- `~/.pki/nssdb` (Chrome, Chromium, Brave, Bitwarden desktop app);
- every Firefox profile (Firefox doesn't use the system store).

It installs `certutil` if missing. Restart the browsers afterwards. Run it
again after creating a new Firefox profile.

## Windows

```powershell
powershell -ExecutionPolicy Bypass -File .\clients\caddy\windows\trust-boniato-ca.ps1
```

Adds the CA to your user's Trusted Root store (no admin needed; Windows asks
you to confirm). Edge, Chrome and the Bitwarden desktop app use it. If
Firefox still warns, set `security.enterprise_roots.enabled` to `true` in
`about:config`.

On a **company-managed computer** this may be blocked by policy, or not
allowed: check with IT first.

## Android

1. Open <http://www.boniato.ln/boniato-ca.crt> in the browser; it downloads.
2. Settings → Security & privacy → More security settings → Encryption &
   credentials → Install a certificate → **CA certificate** → Install anyway
   → pick `boniato-ca.crt`. (Menu names vary by manufacturer; search
   settings for "CA certificate".)
3. Check it under Trusted credentials → User: "boniato local CA".

The Bitwarden Android app accepts user-installed CAs.

## iPhone / iPad

1. Open <http://www.boniato.ln/boniato-ca.crt> in **Safari** → Allow (it
   downloads a profile).
2. Settings → General → VPN & Device Management → "boniato local CA" →
   Install.
3. Settings → General → About → **Certificate Trust Settings** → turn on full
   trust for "boniato local CA". Without this step it is installed but not
   trusted.

## Checking

Open <https://vw.boniato.ln>: the page loads without a warning. On Linux:

```sh
curl -sS https://vw.boniato.ln/alive      # prints a date, no certificate error
```

## If the CA changes

The CA lives in `/srv/docker/caddy/data` and is included in Caddy's backup.
After a fresh install, **restore Caddy's backup** (`restore/caddy`) and the
devices keep working. If Caddy creates a new CA instead (no backup
restored), every device has to trust the new one: run the scripts again and,
on phones, remove the old certificate.
