#!/usr/bin/env bash
# Build a new template:  scripts/build-template.sh [profile] [extra ansible args]
#   scripts/build-template.sh                       # debian13 -> VMID 9131
#   scripts/build-template.sh debian13 -e template_vmid=9132 -e template_name=debian13-cloud-v3
. "$(dirname "$0")/lib.sh"
PROFILE="${1:-debian13}"; shift || true
[ -f "$PROJECT_DIR/ansible/profiles/$PROFILE.yml" ] || die "no profile ansible/profiles/$PROFILE.yml"
cd "$PROJECT_DIR/ansible"
mkdir -p "$PROJECT_DIR/logs"
LOG="$PROJECT_DIR/logs/build-$PROFILE-$(date +%Y%m%d-%H%M%S).log"
info "Building profile $PROFILE (log: $LOG)"
ANSIBLE_LOG_PATH="$LOG" ansible-playbook build-template.yml -e profile="$PROFILE" "$@"
