#!/usr/bin/env bash
# Verify a template with two throwaway clones:  scripts/verify-template.sh [profile] [-e verify_keep=true]
. "$(dirname "$0")/lib.sh"
PROFILE="${1:-debian13}"; shift || true
cd "$PROJECT_DIR/ansible"
mkdir -p "$PROJECT_DIR/logs"
ANSIBLE_LOG_PATH="$PROJECT_DIR/logs/verify-$PROFILE-$(date +%Y%m%d-%H%M%S).log" \
  ansible-playbook verify-template.yml -e profile="$PROFILE" "$@"
