# 6. Failures hit while building this, and the workarounds

Nearly all of these happened during the first real build (#3 was caught in preflight before it could fail) (Proxmox VE 9.3.1, Debian 13
genericcloud, 2026-12-06). All are fixed in the code. They are listed so the next
person, or the next distro, recognises them quickly.

| # | Symptom | Cause | Workaround / fix |
|---|---|---|---|
| 1 | `Identity file ~/.ssh/id_rsa not accessible` then `Too many authentication failures` when SSHing to Proxmox | the `.env` pointed at a key that didn't exist; ssh then offered every key in the agent until the server cut it off | Don't depend on root SSH: drive everything through the **API token**. If you do need SSH, use one named key with `-o IdentitiesOnly=yes` (layer 1b). |
| 2 | No way to learn the build VM's DHCP address | the stock cloud image has **no qemu-guest-agent**, so Proxmox can't report IPs | Give the build VM a **static IP** via cloud-init (`build_ip`, ping-checked first); clones go back to DHCP. |
| 3 | (caught in preflight, before it failed) `cephfs` couldn't hold the downloaded disk image | PVE only downloads disk images to storages with the **`import`** content type; `cephfs` had `backup,vztmpl,iso,snippets` | Playbook adds `import` to the storage's content list once (additive, `ensure_import_content`). |
| 4 | `400 Parameter verification failed … sshkeys: invalid urlencoded string` | PVE wants `sshkeys` **fully** URL-encoded; Jinja's `urlencode` leaves `/` alone, and base64 keys contain `/` | `… \| urlencode \| replace('/', '%2F')` |
| 5 | `Destination directory /etc/systemd/journald.conf.d does not exist` | Debian doesn't ship that drop-in directory | create it with `file: state=directory` first |
| 6 | `localectl set-locale` → `Failed to issue method call: Access denied` | under non-interactive `sudo` over SSH, polkit denies the D-Bus call | write `/etc/locale.conf` directly and run `update-locale` (Debian) |
| 7 | Checksum lookup returns nothing for Rocky/Alma/Fedora | they publish **BSD** format `SHA256 (file) = hash`; Debian/Ubuntu use **GNU** `hash  file` | parser accepts both and asserts a hex digest was found |
| 8 | **API token secret printed** in the terminal and `logs/verify-*.log` | looping over registered `uri` results: Ansible prints each item as the label, and the item includes the request headers | loop over extracted UPID strings; logs scrubbed; rules in [05](05-secrets-with-ansible-vault.md) |
| 9 | Verify clones still listed right after "destroyed" | `DELETE /qemu/<id>` is asynchronous (returns a task UPID) | wait for the delete task like every other task |
| 10 | After a failed build, re-running stops at "VMID already exists" | the playbook never deletes anything automatically (by design) | `scripts/abort-build.sh <vmid>` removes it **only** if still tagged `building` and not a template |
| 11 | Publishing the blog: `Permission denied (publickey)`; `agent refused operation` | the WordPress `.env` pointed at a missing key, and the personal key in ssh-agent was locked or confirm-only | a **dedicated** `~/.ssh/id_ed25519_wp_publish` key installed once with `ssh-copy-id`, used with `IdentitiesOnly=yes` by `scripts/publish-blog.sh` |
| 12 | Publish script ran, exit 0, printed nothing | docker run -i inside a script fed over ssh stdin swallowed the rest of the script | send the script as a file; run containers with </dev/null |
| 13 | Multi-word post title arrived as one word | ssh joins its arguments into one shell string, so the remote side word-splits them | quote each argument with printf '%q ' |
| 14 | Intermittent `exec: post: not found` | the wordpress:cli entrypoint guesses whether the first argument is a wp subcommand, and sometimes guesses wrong | always call wordpress:cli wp … explicitly |
| 15 | A rerun created a `second` draft | looking the post up by slug misses drafts | tag the post with a marker meta key and look it up by that; the duplicate draft was trashed |
| 16 | `Invalid value specified for 'by'` setting categories | wp post term set matches categories by slug or ID, not name | use category slugs (proxmox,linux,howto) |
| 17 | `The property 'err-data' cannot be found on this object` | the guest agent leaves empty fields out entirely, and Set-StrictMode turns reading a missing property into an error | read optional fields through `$obj.PSObject.Properties['name']` |
| 18 | (Caught before release) `$IsWindows` on Windows PowerShell 5.1 | that variable only exists in PowerShell 6+; under StrictMode an undefined variable throws | check `$PSVersionTable.PSEdition -eq 'Desktop'` first |
| 19 | `There are currently no extension vaults registered` warning | SecretManagement was installed but no vault registered | only use it when `Get-SecretVault` returns a vault; `Install-Prerequisites.ps1` registers one |

## General debugging tips

- **Watch the build VM boot:** `qm terminal 9131` on the node (serial console), or
  the Console tab (xterm.js).
- **cloud-init problems inside a VM:** `cloud-init status --long`,
  `/var/log/cloud-init.log`, `cloud-init query -a`.
- **What Proxmox sends to cloud-init:** `qm cloudinit dump <vmid> user` (also `network`, `meta`).
- **Seal log:** `/var/log/template-seal.log` stays in the template, so you can check on
  any clone what the seal did.
- **Clones getting the same IP:** check `cat /etc/machine-id` on both. If identical,
  the template wasn't sealed. Run `scripts/verify-template.sh`.
