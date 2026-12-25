# Samba share: clients

How Linux and Windows computers use the share created by
`install/samba/install.sh`, and how they mount it automatically when boniato is
up.

| | |
|---|---|
| Server | `boniato.ln`, or the server's IP |
| Share | `dropbin`, i.e. `\\boniato.ln\dropbin` / `//boniato.ln/dropbin` |
| Port | TCP 445 only (SMB2/3, no NetBIOS) |
| Login | user `dropbin` with its Samba password (see [Users and passwords](#users-and-passwords)) |

## Quick setup

**Linux** (as root, from `clients/samba/linux/`):

```sh
sudo ./setup-client.sh
```

The share is mounted on `/mnt/dropbin`. Check it with
`boniato-share.sh status`. Settings live in `/etc/boniato-share.conf`.

**Windows** (normal PowerShell, not administrator, from `clients\samba\windows\`):

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1
```

The share appears as drive `Z:`. Log:
`%LOCALAPPDATA%\boniato\mount-boniato.log`.

To mount it by hand once, with no automation:

```sh
# Linux
sudo mount -t cifs //boniato.ln/dropbin /mnt/dropbin -o username=dropbin,uid=$(id -u),gid=$(id -g)
```
```powershell
# Windows
net use Z: \\boniato.ln\dropbin /user:dropbin
```

## Users and passwords

Clients log in as the **`dropbin`** user, with its **Samba password** (the one
`install.sh` asked for). This is what `setup-client.sh` and
`setup-windows.ps1` ask you for.

Samba does not have users of its own: every Samba account is a Linux user on
boniato, with a **separate password** kept in Samba's own database
(`/var/lib/samba/private/passdb.tdb`). Nothing syncs the two passwords.

`dropbin` is a Linux user that only exists for this:

- it cannot log in: no shell (`/usr/bin/nologin`), no home, locked Linux
  password. SSH and the console reject it;
- it owns the files in `/srv/samba/dropbin`;
- its Samba password is the only one that works with it.

On the server:

- `sudo smbpasswd dropbin`: change the Samba password (then update the
  clients: `/etc/samba/credentials/boniato` on Linux, re-run
  `setup-windows.ps1` on Windows).
- `sudo pdbedit -L`: list Samba users.

Logging in with a Samba password lets a user in to Samba. The share's
`valid users = @sambashare` line then decides **which shares** that user may
open: members of the `sambashare` group (only `dropbin` for now). This matters
only if more shares or users are added later.

## How the client detects that the server is up

The difficult part is not mounting but **when** to mount. Boniato can be off,
or the laptop can be on another network, and a network mount whose server has
gone away can freeze any program that touches it. The approach is the same on
both systems:

1. **Probe the real service, not the host.** The client opens a TCP
   connection to port **445** with a short timeout (2 s). If the connection
   opens, Samba is answering; if not, the server is treated as down. This is
   better than `ping`: ping can answer while Samba is stopped, some networks
   block ICMP, and name resolution failures (away from home, `boniato.ln`
   does not resolve) count as "down" too.
   - Linux: `timeout 2 bash -c 'exec 3<>/dev/tcp/boniato.ln/445'`
   - Windows: `System.Net.Sockets.TcpClient.ConnectAsync(...).Wait(2000)`

2. **Run the probe on events and on a timer.**
   - **When the network changes**, for an immediate reaction: on Linux a
     NetworkManager dispatcher hook (`90-boniato-share`) starts the check when
     a connection goes up or down. On Windows the scheduled task fires on
     event 10000 of `Microsoft-Windows-NetworkProfile/Operational` ("network
     connected").
   - **Periodically**, to catch the server being switched on while the
     network stays the same: every 2 minutes (a systemd timer on Linux, a
     task repetition on Windows). A probe of a closed port costs
     almost nothing.
   - **At boot / logon.**

3. **Act on the result, idempotently.** The check is safe to run at any time:
   - server up and share not mounted → mount it;
   - server up and already mounted → do nothing;
   - server down and mounted → on **Linux**, unmount it lazily
     (`umount -l -f`), so file managers and shells do not hang on a dead
     mount. On **Windows** the mapping is left alone: Explorer shows it as
     disconnected and reconnects it, and a stale mapping is replaced the next
     time the server is up.

Mount options that also help when the server disappears without warning
(Linux): `soft` (I/O returns an error instead of retrying forever) and
`echo_interval=10` (the kernel notices a dead server in about 20 s instead of
60 s).

### Why not the simpler alternatives?

- **`/etc/fstab` with `x-systemd.automount`** mounts the share the first
  time a path under it is opened. It is simpler, but it never checks the
  server: if boniato is off, opening the folder blocks until the mount times
  out, and a mount that is already active is never removed when the server
  goes away. It works well on a desktop that is always at home with the
  server always on:
  ```
  //boniato.ln/dropbin /mnt/dropbin cifs credentials=/etc/samba/credentials/boniato,uid=1000,gid=1000,soft,_netdev,noauto,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=5s 0 0
  ```
- **A persistent drive in Windows** (`net use ... /persistent:yes`, or
  "Reconnect at sign-in" in Explorer) shows a "could not reconnect all network
  drives" notification at every logon when the server is off, and does not
  map the drive when the server comes up later.

## Files

```
linux/
  setup-client.sh               installs everything below (run with sudo)
  boniato-share.sh              check | mount | umount | status
  boniato-share.conf.example    -> /etc/boniato-share.conf
  boniato-share.service         oneshot unit that runs "boniato-share.sh check"
  boniato-share.timer           runs the service every 2 minutes
  90-boniato-share              NetworkManager dispatcher hook
windows/
  setup-windows.ps1             stores credentials, registers the scheduled task
  mount-boniato.ps1             probe + map the drive (what the task runs)
```

## Removing it

Linux:
```sh
sudo systemctl disable --now boniato-share.timer
sudo boniato-share.sh umount
sudo rm /etc/systemd/system/boniato-share.{service,timer} /usr/local/bin/boniato-share.sh \
        /etc/NetworkManager/dispatcher.d/90-boniato-share /etc/boniato-share.conf \
        /etc/samba/credentials/boniato
```

Windows:
```powershell
Unregister-ScheduledTask -TaskName "Mount boniato share" -Confirm:$false
net use Z: /delete
cmdkey /delete:boniato.ln
Remove-Item -Recurse "$env:LOCALAPPDATA\boniato"
```

## Troubleshooting

- `boniato-share.sh status` says server down but the server is on: check
  the name with `getent hosts boniato.ln`. If it does not resolve, add it to
  your router's DNS or `/etc/hosts`, or set `SERVER=` to the IP in
  `/etc/boniato-share.conf`. On the server, check `ss -tlnp | grep 445`.
- `mount error(13): Permission denied`: wrong user or password in the
  credentials file, or the user is not in the `sambashare` group on the
  server (`id dropbin` on boniato).
- Windows maps nothing: read `mount-boniato.log`, then try `Test-NetConnection
  boniato.ln -Port 445`. If the name does not resolve, re-run
  `setup-windows.ps1 -Server <IP>`.
