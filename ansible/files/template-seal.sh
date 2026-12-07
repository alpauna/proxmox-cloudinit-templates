#!/bin/sh
# template-seal.sh -- make a VM safe to turn into a Proxmox template.
# Removes everything that must be UNIQUE per VM so clones never collide, then
# powers off. Used by Ansible (tasks/guest_seal.yml) and by the manual path
# (scripts/manual/). Run as root, detached:  systemd-run --no-block template-seal.sh <build-user>
#
# Why each step matters:
#  * /etc/machine-id  -> systemd-networkd derives the DHCP client ID/DUID from it.
#                        Identical IDs = clones fight over the SAME DHCP lease/IP,
#                        and journald/dbus treat them as one host. Leave it EMPTY
#                        (not deleted, not "uninitialized") so systemd makes a new
#                        one on first boot without triggering preset-all.
#  * SSH host keys    -> identical keys on every clone = MITM-able, known_hosts chaos.
#  * cloud-init state -> without "clean", clones think they already ran first boot
#                        and ignore the Proxmox user/keys/IP you give them.
#  * random-seed      -> clones must not start from the same entropy.
set -eu
BUILD_USER="${1:-debian}"
exec >/var/log/template-seal.log 2>&1
set -x

# 1. packages
if command -v apt-get >/dev/null; then
  apt-get -y autoremove --purge; apt-get -y clean; rm -rf /var/lib/apt/lists/*
elif command -v dnf >/dev/null; then
  dnf -y autoremove; dnf clean all
elif command -v zypper >/dev/null; then
  zypper --non-interactive clean --all
fi

# 2. cloud-init: forget this instance (+ its static build network config)
cloud-init clean --logs --seed --configs all 2>/dev/null || cloud-init clean --logs --seed
rm -f /etc/netplan/50-cloud-init.yaml /etc/systemd/network/10-cloud-init-*.network \
      /etc/network/interfaces.d/50-cloud-init 2>/dev/null || true

# 3. identity
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id && ln -s /etc/machine-id /var/lib/dbus/machine-id
rm -f /etc/ssh/ssh_host_*
rm -f /var/lib/systemd/random-seed /var/lib/systemd/credential.secret
rm -rf /var/lib/dhcp/* /var/lib/systemd/network/* /var/lib/NetworkManager/*.lease 2>/dev/null || true
rm -f /etc/NetworkManager/system-connections/cloud-init-*.nmconnection 2>/dev/null || true

# 4. the build user (cloud-init recreates the default user on each clone)
pkill -KILL -u "$BUILD_USER" 2>/dev/null || true
sleep 1
userdel -r "$BUILD_USER" 2>/dev/null || true
rm -f /etc/sudoers.d/90-cloud-init-users
rm -rf /root/.ssh /root/.bash_history /root/.cache /root/.ansible

# 5. logs and temp
journalctl --rotate || true
journalctl --vacuum-time=1s || true
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find /var/log -type f ! -name template-seal.log -exec truncate -s 0 {} +
rm -rf /tmp/* /var/tmp/* /var/cache/apt/*.bin

# 6. hand free blocks back to Ceph, remove ourselves, power off
rm -f "$0"
sync
fstrim -av || true
systemctl poweroff
