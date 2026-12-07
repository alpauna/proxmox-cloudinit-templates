# 2. How it works

## The pipeline

```
 ┌─ Play 1: localhost → Proxmox API ─────────────────────────────────────────┐
 │ preflight   token ok · VMID free · build IP 192.168.1.240 not answering   │
 │ image       fetch SHA512SUMS → download-url to cephfs:import/ (verified)  │
 │ build VM    qm create … scsi0 import-from=… · resize 32G · cloud-init:    │
 │             user debian, ONLY the Ansible key, static build IP · start    │
 └──────────────────────────────────────────────────────────────── add_host ─┘
 ┌─ Play 2: SSH → build VM (become) ─────────────────────────────────────────┐
 │ cloud-init status --wait · full-upgrade · qemu-guest-agent + packages      │
 │ locale/timezone · cloud-init cfg · sshd keys-only · lock passwords         │
 │ journald cap · unattended-upgrades · /etc/template-release                 │
 │ systemd-run template-seal.sh  (detached; ends in poweroff)                 │
 └────────────────────────────────────────────────────────────────────────────┘
 ┌─ Play 3: localhost → Proxmox API ─────────────────────────────────────────┐
 │ wait stopped · ipconfig0=dhcp · default keys · delete cipassword/DNS      │
 │ description with source+checksum · tags · POST /template                  │
 └────────────────────────────────────────────────────────────────────────────┘
 verify-template.yml: 2 linked clones → agent exec → assert all unique → destroy
```

## Why build inside a running VM instead of `virt-customize`?

`virt-customize` (libguestfs) edits the image offline, but it must run on the Proxmox
host or download the image to your workstation. Booting the image runs the *real*
first-boot path (cloud-init, systemd, apt), and the configuration is ordinary Ansible
you can reuse on any host. The cost is that the build needs a temporary IP.

## Why a static IP for the build VM?

The stock cloud image has no qemu-guest-agent, so Proxmox can't tell us what DHCP
handed out. A fixed, checked-free address (`build_ip`) avoids that chicken-and-egg
problem. Clones use DHCP: the template ends with `ipconfig0: ip=dhcp`.

## Sealing: what makes each clone unique (`files/template-seal.sh`)

| Item | Problem if cloned as-is | Seal action |
|---|---|---|
| `/etc/machine-id` | systemd-networkd derives the **DHCP client ID/DUID** from it. Clones request the *same* lease and fight over one IP. journald, dbus, and some agents also treat them as one host. | `truncate -s 0` (empty, not deleted): systemd writes a fresh ID on first boot |
| `/var/lib/dbus/machine-id` | stale copy of the old ID | symlink to `/etc/machine-id` |
| SSH host keys | every clone has the same host identity, which makes man-in-the-middle easy and causes `known_hosts` warnings | `rm /etc/ssh/ssh_host_*`; cloud-init regenerates them (`ssh_deletekeys: true`) |
| cloud-init state (`/var/lib/cloud`) | clones think first boot already ran and **ignore** the user, keys, and IP you set in Proxmox | `cloud-init clean --logs --seed --configs all` |
| build network config | the static build IP would come back | removed with `--configs all` plus explicit `rm` |
| `random-seed`, `credential.secret` | clones start from identical entropy and secrets | deleted |
| DHCP leases | stale lease reused | deleted |
| build user `debian` + `authorized_keys` + sudoers drop-in | leftover build key access | `userdel -r`; cloud-init recreates the default user per clone |
| logs, apt cache, tmp | bloat, leaks build details | truncated or removed |
| free blocks | Ceph RBD keeps them allocated | `fstrim -av` (needs `discard=on` on the disk) |

**Why empty and not `uninitialized`?** `cloud-init clean --machine-id` writes
`uninitialized`, which makes systemd treat the boot as a "first boot" and run
`systemctl preset-all`. That can re-enable or disable units against your configuration.
An empty file only triggers ID generation.

**Why detached via `systemd-run`?** The seal deletes the user Ansible is logged
in as, then powers off. Running it as a transient root unit lets the SSH session end
cleanly. The control node then watches Proxmox for `status: stopped`.

Things Proxmox makes unique on clone by itself: MAC address, SMBIOS UUID, `vmgenid`.

## Verification (`verify-template.yml`)

Two linked clones boot on DHCP. Through the guest agent API (no SSH needed) it reads
`cloud-init status`, `/etc/machine-id`, the ed25519 host key fingerprint, and
`sshd -T | grep passwordauthentication`, plus the agent-reported IPv4. Then it SSHes in
with the Ansible key and runs `sudo -n true`. It asserts all IDs, keys, and IPs are
distinct and that every check passed, then destroys the clones.

Result from the first real run (2026-12-06):

```
9138  ip 192.168.1.42  machine-id 02f8ee1a…  hostkey SHA256:swBnPqu8…  pwauth no  ssh ok
9139  ip 192.168.1.41  machine-id d0d91a5a…  hostkey SHA256:u2qrEsYA…  pwauth no  ssh ok
PASS: unique machine-id, host key and IP; agent, cloud-init, key-only SSH all OK
```

## Template hardware choices

| Setting | Value | Why |
|---|---|---|
| `machine` | q35 | modern PCIe chipset (matches 9130) |
| `cpu` | host | best performance; matches 9130. Use `x86-64-v2-AES` if nodes differ and you live-migrate |
| `scsihw` | virtio-scsi-single | one controller per disk, enables `iothread` |
| `scsi0` | `discard=on,ssd=1,iothread=1` | trim reaches Ceph; the guest sees an SSD |
| `serial0`/`vga` | socket / serial0 | cloud images log to ttyS0; `qm terminal` works |
| `agent` | `enabled=1,fstrim_cloned_disks=1` | trims after clone or move |
| `ciupgrade` | 0 | the template is fresh; avoids an apt upgrade on every clone's first boot |
| disk | 32G | clones can grow (`clone-vm.sh … 40G`) but never shrink |
