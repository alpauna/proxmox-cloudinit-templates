# 4. Manual shell runbook (no Ansible)

Two shell routes exist:

**A. Shell wrappers around Ansible (normal use).** Every step is a script in `scripts/`:

```bash
scripts/00-prereqs.sh                 # tools + API check
scripts/01-ssh-keys.sh [--proxmox]    # keys for each layer
scripts/02-proxmox-api-token.sh       # prints pveum commands for the token
scripts/03-vault-setup.sh             # vault password file + encrypted secrets
scripts/build-template.sh <profile> [-e var=value ...]
scripts/verify-template.sh <profile>
scripts/abort-build.sh <vmid>         # only removes a VM tagged "building"
scripts/clone-vm.sh <tmpl> <newid> <name> [ip/cidr,gw=x|dhcp] [size]
```

Every run is logged to `logs/<build|verify>-<profile>-<timestamp>.log`.

**B. Pure shell on a Proxmox node (no Ansible at all):**
`scripts/manual/build-on-pve-host.sh`. It needs layer-1b SSH (see
[01](01-prerequisites-and-ssh-keys.md)). It has passed `bash -n` but has **not been
run end-to-end yet**. The Ansible route is the tested one.

```bash
ssh -i ~/.ssh/id_ed25519_pve_root root@192.168.7.13 mkdir -p /root/tmpl
scp -i ~/.ssh/id_ed25519_pve_root scripts/manual/build-on-pve-host.sh ansible/files/* \
    ~/.ssh/id_ed25519_pve_template.pub ~/.ssh/id_ed25519_home01.pub \
    root@192.168.7.13:/root/tmpl/
ssh -i ~/.ssh/id_ed25519_pve_root root@192.168.7.13 \
  'cd /root/tmpl && VMID=9132 PUBKEYS="id_ed25519_pve_template.pub id_ed25519_home01.pub" ./build-on-pve-host.sh'
```

## The same thing, command by command

Useful for understanding or when debugging a single step. Run on a PVE node:

```bash
# 1. image, verified
cd /var/tmp
curl -fLO https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2
curl -fsSL https://cloud.debian.org/images/cloud/trixie/latest/SHA512SUMS \
  | grep ' debian-13-genericcloud-amd64.qcow2$' | sha512sum -c -

# 2. build VM, only a build key, static IP (no agent yet to report DHCP)
qm create 9132 --name debian13-build --ostype l26 --machine q35 --cpu host --cores 2 \
  --memory 2048 --scsihw virtio-scsi-single \
  --scsi0 c-vm:0,import-from=/var/tmp/debian-13-genericcloud-amd64.qcow2,discard=on,ssd=1,iothread=1 \
  --ide2 c-vm:cloudinit --boot order=scsi0 --serial0 socket --vga serial0 \
  --agent enabled=1,fstrim_cloned_disks=1 --net0 virtio,bridge=vmbr0 \
  --ciuser debian --sshkeys ~/buildkey.pub --ipconfig0 ip=192.168.1.240/23,gw=192.168.0.1
qm resize 9132 scsi0 32G
qm start 9132

# 3. inside the VM (ssh debian@192.168.1.240): upgrade, install
#    qemu-guest-agent etc., drop in 99-pve-template.cfg and
#    10-template-hardening.conf, lock passwords.   (see the script for the full list)

# 4. seal: detached, because it deletes the user you are logged in as
sudo systemd-run --no-block --unit=template-seal /usr/local/sbin/template-seal.sh debian

# 5. back on the node, once `qm status 9132` says stopped
qm set 9132 --name debian13-cloud-v3 --ipconfig0 ip=dhcp --sshkeys ~/template-keys.pub \
  --delete cipassword,nameserver
qm template 9132
```

## Equivalent raw API calls (what Ansible sends)

`scripts/lib.sh` defines `pve METHOD /path key=value…` using the vault token:

```bash
. scripts/lib.sh
pve GET  /nodes/pve3/qemu/9131/config
pve POST /nodes/pve3/storage/cephfs/download-url content=import filename=x.qcow2 url=… checksum=… checksum-algorithm=sha512
pve POST /nodes/pve3/qemu vmid=9132 scsi0="c-vm:0,import-from=cephfs:import/x.qcow2" …
pve PUT  /nodes/pve3/qemu/9132/config ipconfig0=ip=dhcp delete=cipassword
pve POST /nodes/pve3/qemu/9132/template
pve POST /nodes/pve3/qemu/9132/agent/exec command=cat command=/etc/machine-id
```
