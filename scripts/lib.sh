#!/usr/bin/env bash
# Shared helpers. Source me:  . "$(dirname "$0")/lib.sh"
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"
[ -f "$ENV_FILE" ] || { echo "Missing $ENV_FILE (copy .env.example and fill it in)" >&2; exit 1; }
set -a; . "$ENV_FILE"; set +a
: "${PROXMOX_HOST:?set in .env}"
# Secrets: prefer the encrypted Ansible Vault, fall back to .env.
VAULT_FILE="$PROJECT_DIR/ansible/group_vars/all/vault.yml"
VAULT_PASS="${VAULT_PASS:-$HOME/.config/ansible/pve-template.vault-pass}"
if [ -f "$VAULT_FILE" ] && [ -f "$VAULT_PASS" ]; then
  eval "$(ansible-vault view --vault-password-file "$VAULT_PASS" "$VAULT_FILE" \
    | sed -nE 's/^vault_pve_token_(id|secret): *"?([^"]*)"?$/PROXMOX_API_TOKEN_\U\1\E=\x27\2\x27/p')"
fi
: "${PROXMOX_API_TOKEN_ID:?not in vault or .env}" "${PROXMOX_API_TOKEN_SECRET:?not in vault or .env}"
PROXMOX_NODE="${PROXMOX_NODE:-pve3}"
PVE_API="https://${PROXMOX_HOST}:8006/api2/json"

# pve GET /path   |   pve POST /path key=value ...
pve() {
  local method="$1" path="$2"; shift 2
  local args=()
  for kv in "$@"; do args+=(--data-urlencode "$kv"); done
  curl -sSk --fail-with-body -X "$method" \
    -H "Authorization: PVEAPIToken=${PROXMOX_API_TOKEN_ID}=${PROXMOX_API_TOKEN_SECRET}" \
    "${args[@]}" "${PVE_API}${path}"
}
info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m OK\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mERR\033[0m %s\n' "$*" >&2; exit 1; }
