#!/usr/bin/env bash
# Runs ON boniato, as root. Normally started by install.sh from your computer.
#
# - installs docker, docker-compose (the "docker compose" plugin) and
#   docker-buildx (needed to build images from a Dockerfile)
# - writes /etc/docker/daemon.json (log rotation, live restore)
# - creates /srv/docker, where each service gets its own folder with its
#   compose.yaml and the data it keeps (see install/docker/README.md)
# - lets the user who ran sudo use docker without sudo
set -euo pipefail

SERVICES_DIR=/srv/docker
ADMIN_USER="${SUDO_USER:-}"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

echo "==> Installing packages"
pacman -S --needed --noconfirm docker docker-compose docker-buildx

# Docker needs kernel modules (overlay, bridge, netfilter). Arch removes the
# modules of the running kernel when the kernel package is upgraded, so after
# a kernel upgrade without a reboot the daemon cannot start.
if [[ ! -d "/usr/lib/modules/$(uname -r)" ]]; then
    echo "!! The running kernel ($(uname -r)) has no modules installed: the kernel" >&2
    echo "!! was upgraded and boniato has not been rebooted since. Reboot and run" >&2
    echo "!! this script again." >&2
    exit 1
fi

echo "==> Writing /etc/docker/daemon.json"
mkdir -p /etc/docker
if [[ -f /etc/docker/daemon.json ]]; then
    cp /etc/docker/daemon.json "/etc/docker/daemon.json.bak.$(date +%Y%m%d-%H%M%S)"
fi
# log-opts: without them container logs grow forever and fill the disk.
# live-restore: containers keep running while the docker daemon restarts
# (for example during a package upgrade).
cat > /etc/docker/daemon.json <<'JSON'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "live-restore": true
}
JSON

echo "==> Creating $SERVICES_DIR"
getent group docker >/dev/null || groupadd --system docker
mkdir -p "$SERVICES_DIR"
chown root:docker "$SERVICES_DIR"
# setgid: folders created inside belong to the docker group too.
chmod 2775 "$SERVICES_DIR"

if [[ -n "$ADMIN_USER" ]]; then
    echo "==> Adding $ADMIN_USER to the docker group"
    # Members of the docker group are effectively root on this machine.
    usermod -aG docker "$ADMIN_USER"
fi

echo "==> Starting docker"
systemctl enable docker.service
systemctl restart docker.service

echo "==> Checking"
docker version --format 'docker {{.Server.Version}}'
docker compose version
if docker run --rm hello-world >/dev/null; then
    echo "    test container ran fine"
    docker image rm hello-world >/dev/null
else
    echo "!! could not run the hello-world test container (no internet access?)" >&2
fi

echo
echo "Done. Services go in $SERVICES_DIR/<service>/compose.yaml"
if [[ -n "$ADMIN_USER" ]]; then
    echo "$ADMIN_USER can use docker without sudo after logging in again."
fi
