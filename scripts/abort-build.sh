#!/usr/bin/env bash
# Remove a FAILED build VM so the build can be re-run cleanly.
# Safety: refuses unless the VM still carries the "building" tag that the
# playbook sets at creation and replaces only when the template is finished.
#   scripts/abort-build.sh 9131
. "$(dirname "$0")/lib.sh"
ID="${1:?vmid}"
cfg=$(pve GET "/nodes/$PROXMOX_NODE/qemu/$ID/config") || die "VM $ID not found on $PROXMOX_NODE"
echo "$cfg" | python3 -c 'import sys,json; d=json.load(sys.stdin)["data"]; sys.exit(0 if "building" in d.get("tags","").split(";") and not d.get("template") else 1)' \
  || die "VM $ID is not tagged 'building' (or is a template) -- refusing to delete"
info "Stopping and destroying failed build VM $ID"
pve POST "/nodes/$PROXMOX_NODE/qemu/$ID/status/stop" >/dev/null || true
for i in $(seq 30); do pve GET "/nodes/$PROXMOX_NODE/qemu/$ID/status/current" | grep -q '"status":"stopped"' && break; sleep 2; done
pve DELETE "/nodes/$PROXMOX_NODE/qemu/$ID?purge=1&destroy-unreferenced-disks=1" >/dev/null
ok "VM $ID removed"
