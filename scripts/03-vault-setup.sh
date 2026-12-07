#!/usr/bin/env bash
# Step 3: put secrets in an encrypted Ansible Vault instead of plaintext.
#   1. vault password file  ~/.config/ansible/pve-template.vault-pass  (0600, outside the project)
#   2. encrypted vars       ansible/group_vars/all/vault.yml           (safe to commit)
# Re-running never overwrites an existing vault; edit it with:
#   ansible-vault edit ansible/group_vars/all/vault.yml
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PASSFILE="$HOME/.config/ansible/pve-template.vault-pass"
VAULT="$PROJECT_DIR/ansible/group_vars/all/vault.yml"

umask 077
mkdir -p "$(dirname "$PASSFILE")"
if [ ! -s "$PASSFILE" ]; then
  # 32 random bytes, base64. This file IS the key to every secret: back it up to
  # your password manager; anyone with it (plus the repo) can decrypt the vault.
  openssl rand -base64 32 > "$PASSFILE"
  echo "Created vault password file $PASSFILE (back it up to your password manager)"
fi
chmod 600 "$PASSFILE"

if [ -f "$VAULT" ]; then
  echo "Vault already exists: $VAULT"; head -1 "$VAULT"; exit 0
fi
[ -f "$PROJECT_DIR/.env" ] || { echo "No .env to seed from; use: ansible-vault create $VAULT" >&2; exit 1; }
set -a; . "$PROJECT_DIR/.env"; set +a
TMP="$(mktemp)"; trap 'shred -u "$TMP" 2>/dev/null || rm -f "$TMP"' EXIT
cat > "$TMP" <<YML
---
vault_pve_token_id: "${PROXMOX_API_TOKEN_ID}"
vault_pve_token_secret: "${PROXMOX_API_TOKEN_SECRET}"
YML
ansible-vault encrypt --vault-password-file "$PASSFILE" --output "$VAULT" "$TMP"
echo "Encrypted $VAULT:"; head -1 "$VAULT"
echo "Now DELETE the PROXMOX_API_TOKEN_SECRET line from .env -- scripts and playbooks read it from the vault."
