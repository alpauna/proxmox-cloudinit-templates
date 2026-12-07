#!/usr/bin/env bash
# Day-2 helper: make a VM from a template, keys only.
#   scripts/clone-vm.sh <template-vmid> <new-vmid> <name> [ip/cidr,gw=x | dhcp] [disk-size]
#   scripts/clone-vm.sh 9131 120 web01 192.168.0.120/23,gw=192.168.0.1 40G
. "$(dirname "$0")/lib.sh"
T="${1:?template vmid}" N="${2:?new vmid}" NAME="${3:?name}" IP="${4:-dhcp}" SIZE="${5:-}"
wait_task() { local u="$1"; while :; do
  s=$(pve GET "/nodes/$PROXMOX_NODE/tasks/$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$u")/status")
  echo "$s" | grep -q '"status":"stopped"' && { echo "$s" | grep -q '"exitstatus":"OK"' || die "$s"; return; }; sleep 3; done; }
info "Full clone $T -> $N ($NAME)"
u=$(pve POST "/nodes/$PROXMOX_NODE/qemu/$T/clone" newid="$N" name="$NAME" full=1 | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"])')
wait_task "$u"
[ "$IP" = dhcp ] && IPC="ip=dhcp" || IPC="ip=$IP"
pve PUT "/nodes/$PROXMOX_NODE/qemu/$N/config" ipconfig0="$IPC" >/dev/null
[ -n "$SIZE" ] && pve PUT "/nodes/$PROXMOX_NODE/qemu/$N/resize" disk=scsi0 size="$SIZE" >/dev/null
pve POST "/nodes/$PROXMOX_NODE/qemu/$N/status/start" >/dev/null
ok "VM $N started. Once the guest agent is up:  qm guest cmd $N network-get-interfaces  (or check the Summary tab)"
