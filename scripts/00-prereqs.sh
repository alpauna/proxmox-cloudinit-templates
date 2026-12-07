#!/usr/bin/env bash
# Step 0: check the control node (your workstation) has what it needs.
. "$(dirname "$0")/lib.sh"
for c in ansible-playbook curl python3 ssh ssh-keygen ping; do
  command -v "$c" >/dev/null && ok "$c" || die "$c missing (Debian/Ubuntu: sudo apt install ansible curl openssh-client iputils-ping)"
done
ansible-galaxy collection list 2>/dev/null | grep -q community.general \
  && ok "community.general collection" \
  || die "run: ansible-galaxy collection install community.general"
info "Proxmox API ($PROXMOX_HOST) with token ${PROXMOX_API_TOKEN_ID%%!*}!***"
pve GET /version | python3 -c 'import sys,json; print("    PVE", json.load(sys.stdin)["data"]["version"])' \
  || die "API token rejected -- see scripts/02-proxmox-api-token.sh"
ok "API reachable"
