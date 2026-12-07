#!/usr/bin/env bash
# Step 1: SSH keys for every access layer. Keys only -- no passwords anywhere.
#
#  Layer 1  workstation -> Proxmox API  : API TOKEN, not SSH (scripts/02-proxmox-api-token.sh)
#           workstation -> Proxmox SSH  : OPTIONAL, only for the manual qm path (--proxmox)
#  Layer 2  Ansible     -> build VM + every clone : ~/.ssh/id_ed25519_pve_template (made here)
#  Layer 3  people      -> every clone  : public keys listed in ansible/group_vars/all/main.yml
#                                         (template_ssh_pubkey_files), baked into the template
set -euo pipefail
KEY="${ANSIBLE_KEY:-$HOME/.ssh/id_ed25519_pve_template}"

if [ -f "$KEY" ]; then
  echo "Layer 2 key already exists: $KEY"
else
  # No passphrase so unattended Ansible runs work. Protect the file instead
  # (0600, never copy it off this machine). Want a passphrase? Remove -N ''
  # and load it with ssh-add before each run.
  ssh-keygen -t ed25519 -a 100 -N '' -C "ansible-pve-template@$(hostname)-$(date +%F)" -f "$KEY"
  chmod 600 "$KEY"
fi
echo; echo "Public key (goes into the template automatically):"; cat "$KEY.pub"

echo; echo "Layer 3 keys that will be baked into the template:"
grep -A5 '^template_ssh_pubkey_files' "$(dirname "$0")/../ansible/group_vars/all/main.yml" | grep -- '- ' || true

if [ "${1:-}" = "--proxmox" ]; then
  . "$(dirname "$0")/lib.sh"
  PKEY="$HOME/.ssh/id_ed25519_pve_root"
  [ -f "$PKEY" ] || ssh-keygen -t ed25519 -a 100 -C "pve-root@$(hostname)-$(date +%F)" -f "$PKEY"
  echo; echo "Optional Layer 1 SSH key for the manual path. Install it ONCE (asks for the root password one last time):"
  echo "  ssh-copy-id -i $PKEY.pub root@$PROXMOX_HOST"
  echo "Then on the Proxmox host you may disable root password SSH:"
  echo "  echo 'PermitRootLogin prohibit-password' > /etc/ssh/sshd_config.d/10-keys-only.conf && systemctl reload ssh"
fi
