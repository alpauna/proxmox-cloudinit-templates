#!/usr/bin/env bash
# Publish blog/<file>.html to WordPress as a DRAFT (or update it if it exists),
# over SSH with a dedicated key + a throwaway wordpress:cli container.
#   scripts/publish-blog.sh [html-file] [--publish]
# One-time setup (keys only): ssh-copy-id -i ~/.ssh/id_ed25519_wp_publish.pub debian@192.168.2.94
set -euo pipefail
cd "$(dirname "$0")/.."
FILE="${1:-blog/proxmox-cloudinit-template-ansible.html}"
STATUS=draft; [ "${2:-}" = "--publish" ] && STATUS=publish
WP_HOST="${WP_HOST:-192.168.2.94}" WP_SSH_USER="${WP_SSH_USER:-debian}"
WP_KEY="${WP_KEY:-$HOME/.ssh/id_ed25519_wp_publish}"
TITLE="${TITLE:-Proxmox cloud-init templates done right: Ansible, SSH keys, and a proper machine-id reset}"
SLUG="${SLUG:-proxmox-cloud-init-template-ansible}"
CATS="${CATS:-proxmox,linux,howto}"   # category SLUGS (must exist)
FEATURE="${FEATURE:-blog/feature-proxmox-cloudinit-template.png}"
FEATURE_ALT="${FEATURE_ALT:-One sealed Proxmox template cloned into VMs that each get a unique machine-id and IP}"
TAGS="${TAGS:-proxmox,ansible,cloud-init,debian,ansible-vault,qemu-guest-agent}"
SSH=(ssh -F /dev/null -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o BatchMode=yes -i "$WP_KEY" "$WP_SSH_USER@$WP_HOST")

"${SSH[@]}" "cat > /tmp/blogpost.html" < "$FILE"
"${SSH[@]}" "cat > /tmp/blogfeature.png" < "$FEATURE"
# Args go through ssh as ONE string, so quote each with printf %q.
# The remote script is sent as a file, never as stdin of docker (docker -i
# would swallow the rest of the script).
"${SSH[@]}" "cat > /tmp/wp-publish.sh" <<'REMOTE'
set -euo pipefail
STATUS=$1 TITLE=$2 SLUG=$3 CATS=$4 TAGS=$5 ALT=$6
docker inspect wordpress-wordpress-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -E '^WORDPRESS_(DB|CONFIG)' > /tmp/wpenv
WP() { docker run --rm --network wordpress_default --volumes-from wordpress-wordpress-1 -u 33:33 --env-file /tmp/wpenv \
        -v /tmp/blogpost.html:/tmp/blogpost.html:ro -v /tmp/blogfeature.png:/tmp/feature-proxmox-cloudinit-template.png:ro wordpress:cli wp "$@" --path=/var/www/html </dev/null; }
# Find our post by a marker meta key (slug lookups miss drafts)
ID=$(WP post list --post_type=post --post_status=any --meta_key=_dci_post_key --meta_value="$SLUG" --field=ID | head -1)
if [ -n "$ID" ]; then
  WP post update "$ID" /tmp/blogpost.html --post_title="$TITLE" --post_status="$STATUS"
else
  ID=$(WP post create /tmp/blogpost.html --post_title="$TITLE" --post_name="$SLUG" --post_status="$STATUS" --porcelain)
  WP post meta set "$ID" _dci_post_key "$SLUG" >/dev/null
  echo "created post $ID"
fi
# Feature image: replace the previous one we uploaded (no orphan pile-up)
OLD=$(WP post meta get "$ID" _thumbnail_id 2>/dev/null || true)
NEW=$(WP media import /tmp/feature-proxmox-cloudinit-template.png --post_id="$ID" --featured_image --title="$TITLE" --alt="$ALT" --porcelain)
WP post meta set "$NEW" _dci_feature 1 >/dev/null
if [ -n "$OLD" ] && [ "$(WP post meta get "$OLD" _dci_feature 2>/dev/null || true)" = 1 ]; then
  WP post delete "$OLD" --force >/dev/null
fi
echo "feature image attachment $NEW"
if [ -n "$TAGS" ]; then IFS=, read -ra T <<<"$TAGS"; WP post term set "$ID" post_tag "${T[@]}"; fi
if [ -n "$CATS" ]; then IFS=, read -ra C <<<"$CATS"; WP post term set "$ID" category "${C[@]}" --by=slug; fi
echo "post $ID status=$(WP post get "$ID" --field=post_status)"
echo "preview: $(WP option get home)/?p=$ID&preview=true"
echo "edit: $(WP option get siteurl)/wp-admin/post.php?post=$ID&action=edit"
rm -f /tmp/wpenv /tmp/blogpost.html /tmp/blogfeature.png /tmp/wp-publish.sh
REMOTE
"${SSH[@]}" "bash /tmp/wp-publish.sh $(printf '%q ' "$STATUS" "$TITLE" "$SLUG" "$CATS" "$TAGS" "$FEATURE_ALT")"
