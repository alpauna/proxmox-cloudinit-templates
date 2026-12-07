# DebianCloudInit — sealed, cloud-init-ready Proxmox templates with Ansible

Builds a Proxmox VE VM template from an official distro cloud image so that every
clone boots **unique** (machine-id, SSH host keys, DHCP identity), **reachable**
(cloud-init user + SSH keys, qemu-guest-agent reporting its IP), and **keys-only**
(no passwords anywhere). Current output: **template 9131 `debian13-cloud-v2`** on
node `pve3`, disks on Ceph RBD `c-vm`, so clones work on every node.

```
workstation (control node)
 ├─ Layer 1 ─ Proxmox API token (from Ansible Vault) ─► pve3:8006   create/convert/clone VMs
 ├─ Layer 2 ─ ~/.ssh/id_ed25519_pve_template ────────► build VM    configure + seal
 └─ Layer 3 ─ public keys baked into the template ───► every clone people + automation log in
```

## Quick start (all steps, top to bottom)

```bash
git clone https://github.com/alpauna/proxmox-cloudinit-templates.git
cd proxmox-cloudinit-templates
cp .env.example .env              # 1. site facts (then edit ansible/group_vars/all/main.yml: IPs, keys): PROXMOX_HOST, PROXMOX_NODE, VM_STORAGE ...
scripts/02-proxmox-api-token.sh   # 2. prints the pveum commands to make an API token (run on PVE)
scripts/00-prereqs.sh             # 3. ansible, curl, community.general, API reachable
scripts/01-ssh-keys.sh            # 4. creates the Ansible key; lists keys baked into the template
scripts/03-vault-setup.sh         # 5. vault password file + encrypted ansible/group_vars/all/vault.yml
scripts/build-template.sh debian13   # 6. ~5 min: download, build VM, configure, seal, template
scripts/verify-template.sh debian13  # 7. ~2 min: two clones must differ in machine-id/hostkey/IP
scripts/clone-vm.sh 9131 120 web01 192.168.0.120/23,gw=192.168.0.1 40G   # 8. use it
```

If a build fails part-way: `scripts/abort-build.sh <vmid>` (only deletes a VM still
tagged `building`), fix, re-run step 6.

## Blog post

`blog/proxmox-cloudinit-template-ansible.html` is the full write-up for WordPress.
Publish it with a dedicated key (layer: workstation → WordPress host):

```bash
ssh-keygen -t ed25519 -a 100 -N '' -f ~/.ssh/id_ed25519_wp_publish   # done
ssh-copy-id -i ~/.ssh/id_ed25519_wp_publish.pub debian@192.168.2.94  # once
scripts/publish-blog.sh                 # creates/updates it as a DRAFT
scripts/publish-blog.sh "" --publish    # when happy (categories: CATS=proxmox,linux,howto slugs)
# feature image: blog/make_feature.py -> blog/feature-proxmox-cloudinit-template.png
```

## Layout

| Path | What |
|---|---|
| `ansible/build-template.yml` | 3 plays: Proxmox prep → guest configure+seal → finalize template |
| `ansible/verify-template.yml` | clones twice, asserts uniqueness + health, destroys clones |
| `ansible/profiles/*.yml` | one file per distro/release: image URL, checksum list, VMID, user, packages |
| `ansible/group_vars/all/main.yml` | site settings (storage, network, keys, hardware) |
| `ansible/group_vars/all/vault.yml` | **encrypted** secrets (API token) |
| `ansible/files/template-seal.sh` | the seal script — what makes clones unique |
| `ansible/files/99-pve-template.cfg` | cloud-init: NoCloud/ConfigDrive only, regen host keys, no pw auth |
| `ansible/files/10-template-hardening.conf` | sshd: keys only, no root |
| `scripts/` | shell entry points for every step |
| `scripts/manual/build-on-pve-host.sh` | no-Ansible fallback using `qm` on the Proxmox host |
| `windows/` | PowerShell setup scripts + `PveAccess` module for Windows users |
| `docs/` | the full write-up (start with 01) |

## Docs

1. [Prerequisites and SSH keys for each layer](docs/01-prerequisites-and-ssh-keys.md)
2. [How it works — and why machine-id matters](docs/02-how-it-works.md)
3. [Next Debian release or another distro, top to bottom](docs/03-new-release-or-distro.md)
4. [Manual shell runbook (no Ansible)](docs/04-manual-shell-runbook.md)
5. [Secrets with Ansible Vault](docs/05-secrets-with-ansible-vault.md)
6. [Failures hit while building this, and the workarounds](docs/06-failures-and-workarounds.md)
7. [Safe Proxmox access from Windows with PowerShell](docs/07-windows-powershell-access.md) (`windows/` scripts + `PveAccess` module)

## What was wrong with 9130 (`debian13-cloud`)

| 9130 (old) | 9131 (new) |
|---|---|
| `agent: enabled` in Proxmox, but the stock genericcloud image ships without the `qemu-guest-agent` package | agent installed; Proxmox shows IPs, fs-freeze for backups, clean shutdown |
| `cipassword` set on the template (every clone gets that password) | no password; `PasswordAuthentication no`, root login off, passwords locked |
| one old RSA key (`apauna@MSI`) | Ansible ed25519 + `apauna@home01` + `apauna@MSI` |
| no record of what image/build it came from | image URL + SHA-512 + build date in the description and `/etc/template-release`; upgraded at build; unattended security upgrades |
| cloud-init probes every datasource | `datasource_list: [NoCloud, ConfigDrive]` — fast boot |
| no seal step documented | machine-id emptied, host keys/random-seed/leases/cloud-init state wiped, verified with 2 clones |
| `scsihw virtio-scsi-pci`, no discard | `virtio-scsi-single`, `iothread`, `discard`+`ssd` → Ceph space reclaimed |

9130 was **not modified**. Once you are happy with 9131, retire 9130 in the UI
(or keep it; nothing references it automatically).

## License

MIT, see [LICENSE](LICENSE).
