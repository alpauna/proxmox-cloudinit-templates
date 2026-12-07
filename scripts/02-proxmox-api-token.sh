#!/usr/bin/env bash
# Step 2: Proxmox API token for Ansible (Layer 1). Run the printed commands ON a
# Proxmox node (web UI shell or ssh). Tokens can be revoked independently and
# never expose the root password.
cat <<'TXT'
# --- Option A (what this project uses today): token on root@pam, no privilege separation
pveum user token add root@pam ansible --privsep 0
#   -> copy "full-tokenid" and "value" into .env:
#      PROXMOX_API_TOKEN_ID=root@pam!ansible
#      PROXMOX_API_TOKEN_SECRET=<value>

# --- Option B (least privilege): dedicated user + role
pveum role add TemplateBuilder -privs "VM.Allocate VM.Clone VM.Audit VM.PowerMgmt VM.Console \
  VM.Config.Disk VM.Config.CDROM VM.Config.CPU VM.Config.Memory VM.Config.Network \
  VM.Config.Options VM.Config.Cloudinit VM.Config.HWType VM.GuestAgent.Audit VM.GuestAgent.Unrestricted \
  Datastore.Allocate Datastore.AllocateSpace Datastore.AllocateTemplate Datastore.Audit \
  Sys.Audit Sys.Modify SDN.Use"
pveum user add ansible@pve --comment "template builder"
pveum acl modify / --users ansible@pve --roles TemplateBuilder
pveum user token add ansible@pve build --privsep 0
#   (Sys.Modify + Datastore.Allocate are only needed if the playbook must add
#    "import" content to the image storage; do that once by hand and drop them.)
TXT
