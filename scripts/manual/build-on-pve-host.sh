#!/usr/bin/env bash
# No-Ansible fallback: the same build as ansible/build-template.yml, as plain
# shell, run ON a Proxmox node as root. Read docs/04-manual-shell-runbook.md first.
#
# Copy this file, ../../ansible/files/{template-seal.sh,99-pve-template.cfg,10-template-hardening.conf}
# and your Ansible PUBLIC key to the node, e.g.:
#   scp -i ~/.ssh/id_ed25519_pve_root scripts/manual/build-on-pve-host.sh ansible/files/* \
#       ~/.ssh/id_ed25519_pve_template.pub root@pve3:/root/tmpl/
#   ssh root@pve3 'cd /root/tmpl && ./build-on-pve-host.sh'
#
# The build VM is reached from the node using a throwaway key made here.
set -euo pipefail
cd "$(dirname "$0")"

VMID=${VMID:-9132}
NAME=${NAME:-debian13-cloud-manual}
URL=${URL:-https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2}
SUMS=${SUMS:-https://cloud.debian.org/images/cloud/trixie/latest/SHA512SUMS}
STORAGE=${STORAGE:-c-vm}
BRIDGE=${BRIDGE:-vmbr0}
USER_=${USER_:-debian}
BUILD_IP=${BUILD_IP:-192.168.1.240}; PREFIX=${PREFIX:-23}; GW=${GW:-192.168.0.1}; DNS=${DNS:-192.168.0.250}
PUBKEYS=${PUBKEYS:-id_ed25519_pve_template.pub}    # keys baked into the finished template

qm status "$VMID" >/dev/null 2>&1 && { echo "VMID $VMID exists"; exit 1; }
ping -c2 -W1 "$BUILD_IP" >/dev/null && { echo "$BUILD_IP in use"; exit 1; }

echo "== 1. download + verify"
IMG=/var/tmp/$(basename "$URL")
curl -fL -o "$IMG" "$URL"
( cd /var/tmp && curl -fsSL "$SUMS" | grep " $(basename "$URL")\$" | sha512sum -c - )

echo "== 2. build VM (only a throwaway key)"
ssh-keygen -t ed25519 -N '' -f ./buildkey -q <<<y >/dev/null || true
qm create "$VMID" --name "$NAME-build" --ostype l26 --machine q35 --cpu host --cores 2 --numa 1 \
  --memory 2048 --scsihw virtio-scsi-single \
  --scsi0 "$STORAGE:0,import-from=$IMG,discard=on,ssd=1,iothread=1" \
  --ide2 "$STORAGE:cloudinit" --boot order=scsi0 --serial0 socket --vga serial0 \
  --agent enabled=1,fstrim_cloned_disks=1 --net0 "virtio,bridge=$BRIDGE" \
  --ciuser "$USER_" --sshkeys ./buildkey.pub --ciupgrade 0 \
  --ipconfig0 "ip=$BUILD_IP/$PREFIX,gw=$GW" --nameserver "$DNS" --tags building
qm resize "$VMID" scsi0 32G
qm start "$VMID"
S="ssh -i ./buildkey -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $USER_@$BUILD_IP"
until $S true 2>/dev/null; do sleep 5; done

echo "== 3. configure (same as ansible/tasks/guest_configure.yml)"
scp -i ./buildkey -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  template-seal.sh 99-pve-template.cfg 10-template-hardening.conf "$USER_@$BUILD_IP:/tmp/"
$S sudo bash -se <<'EOS'
set -eux
cloud-init status --wait || true
export DEBIAN_FRONTEND=noninteractive
apt-get update && apt-get -y full-upgrade
apt-get -y install qemu-guest-agent cloud-init cloud-guest-utils sudo openssh-server ca-certificates \
  curl wget gnupg vim less htop tmux jq rsync lsof bash-completion bind9-dnsutils python3 locales \
  unattended-upgrades apt-listchanges
systemctl start qemu-guest-agent; systemctl enable fstrim.timer
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen && update-locale LANG=en_US.UTF-8
timedatectl set-timezone Etc/UTC || ln -sf /usr/share/zoneinfo/Etc/UTC /etc/localtime
install -m644 /tmp/99-pve-template.cfg /etc/cloud/cloud.cfg.d/
install -m644 /tmp/10-template-hardening.conf /etc/ssh/sshd_config.d/ && sshd -t
passwd -l root; passwd -l "${SUDO_USER:-debian}"
mkdir -p /etc/systemd/journald.conf.d; printf '[Journal]\nSystemMaxUse=200M\n' > /etc/systemd/journald.conf.d/10-size.conf
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
install -m700 /tmp/template-seal.sh /usr/local/sbin/template-seal.sh
EOS

echo "== 4. seal (detached; VM powers itself off)"
$S sudo systemd-run --no-block --unit=template-seal --collect /usr/local/sbin/template-seal.sh "$USER_" || true
until [ "$(qm status "$VMID" | awk '{print $2}')" = stopped ]; do sleep 5; done

echo "== 5. template defaults + convert"
cat $PUBKEYS > ./template-keys.pub
qm set "$VMID" --name "$NAME" --ipconfig0 ip=dhcp --sshkeys ./template-keys.pub \
  --delete cipassword,nameserver --tags "template;cloudinit" \
  --description "$NAME built $(date -u +%F) from $URL (manual runbook)"
qm template "$VMID"
rm -f ./buildkey ./buildkey.pub ./template-keys.pub "$IMG"
echo "Done: template $VMID. Verify from your workstation: scripts/verify-template.sh debian13 -e template_vmid=$VMID"
