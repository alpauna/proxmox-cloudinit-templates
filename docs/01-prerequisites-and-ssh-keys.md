# 1. Prerequisites and SSH keys for each access layer

**Rule for this project: keys and tokens only, never passwords.** Passwords get
reused, leak into shell history and `ps`, and can't be scoped or revoked one at a time.

## Control node (your workstation)

```bash
sudo apt install ansible curl openssh-client iputils-ping openssl
ansible-galaxy collection install community.general   # locale_gen, timezone
scripts/00-prereqs.sh
```

No `proxmoxer` Python library is needed: all Proxmox calls use `ansible.builtin.uri`
against the REST API, the same calls `scripts/lib.sh` makes with `curl`.

## The three access layers

| Layer | From → to | Credential | Created by |
|---|---|---|---|
| 1 | workstation → Proxmox API | API token `root@pam!ansible` (in Ansible Vault) | `scripts/02-proxmox-api-token.sh` |
| 1b (optional) | workstation → Proxmox SSH | `~/.ssh/id_ed25519_pve_root` | `scripts/01-ssh-keys.sh --proxmox` |
| 2 | Ansible → build VM and every clone | `~/.ssh/id_ed25519_pve_template` | `scripts/01-ssh-keys.sh` |
| 3 | people → every clone | public keys in `template_ssh_pubkey_files` | you choose |

### Layer 1: Proxmox API token

Create it on any Proxmox node (web shell or SSH):

```bash
pveum user token add root@pam ansible --privsep 0
```

Copy `full-tokenid` and `value`; Proxmox never shows `value` again. Put them into the
vault (step 5 below). A least-privilege alternative (dedicated `ansible@pve` user
and a `TemplateBuilder` role) is printed by `scripts/02-proxmox-api-token.sh`.

The API does everything needed: download the image, create and import the disk,
start the VM, set cloud-init, convert to template, clone, and run commands
through the guest agent. **No root SSH to the hypervisor is required.**

### Layer 1b (optional): SSH to the Proxmox host

Only needed for the no-Ansible runbook ([04](04-manual-shell-runbook.md)), which uses `qm`.

```bash
scripts/01-ssh-keys.sh --proxmox            # creates ~/.ssh/id_ed25519_pve_root (asks for a passphrase)
ssh-copy-id -i ~/.ssh/id_ed25519_pve_root.pub root@192.168.7.13   # last time you type the root password
# then on each PVE node, refuse root password logins:
echo 'PermitRootLogin prohibit-password' > /etc/ssh/sshd_config.d/10-keys-only.conf
systemctl reload ssh
```

In a Proxmox cluster, `/root/.ssh/authorized_keys` is a symlink into
`/etc/pve/priv/authorized_keys`, so one `ssh-copy-id` reaches every node.

### Layer 2: Ansible's own key

```bash
scripts/01-ssh-keys.sh
# = ssh-keygen -t ed25519 -a 100 -N '' -C "ansible-pve-template@$(hostname)-$(date +%F)" \
#     -f ~/.ssh/id_ed25519_pve_template
```

- **ed25519** keys are short, fast, and the modern default; `-a 100` hardens the private key file's KDF.
- **One key per purpose.** Revoking automation access doesn't touch your personal key.
- **Empty passphrase** so unattended runs work. Compensate: mode 0600, never copied
  off the workstation. If you prefer a passphrase, drop `-N ''` and `ssh-add` it before runs.
- The build VM gets **only** this key (via Proxmox cloud-init) and it is removed at
  seal time. The finished template lists it again as a default, so Ansible can
  manage every clone.

### Layer 3: keys baked into the template

`ansible/group_vars/all/main.yml`:

```yaml
template_ssh_pubkey_files:
  - "~/.ssh/id_ed25519_pve_template.pub"   # automation
  - "~/.ssh/id_ed25519_home01.pub"         # apauna@home01
  - "~/.ssh/id-rsa.pub"                    # apauna@MSI (was the only key on 9130)
```

These become the template's cloud-init **SSH public key** field. A clone inherits them
unless you replace the field on that clone. To change keys for future clones without
rebuilding, edit the template's Cloud-Init tab. Existing clones are not affected.

## Hardening that enforces "keys only" inside every clone

- `/etc/ssh/sshd_config.d/10-template-hardening.conf`: `PasswordAuthentication no`,
  `KbdInteractiveAuthentication no`, `PermitRootLogin no`. It sorts before
  cloud-init's `50-cloud-init.conf`, and sshd keeps the **first** value it reads.
- `/etc/cloud/cloud.cfg.d/99-pve-template.cfg`: `ssh_pwauth: false`, `disable_root: true`.
- `passwd -l` on root and the default user; the template has **no `cipassword`**.
- Console access still works through Proxmox's serial console (`qm terminal <id>`) when needed.
