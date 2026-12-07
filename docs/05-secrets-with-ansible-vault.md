# 5. Secrets with Ansible Vault

## The problem

Ansible needs a Proxmox API token. Plaintext in `.env`, inventory, or a playbook
means it ends up in backups, screen-shares, `git add .`, and AI or support chats.
Ansible Vault encrypts variable files with AES-256, so the *encrypted* file can live
in the repo and only the vault password unlocks it.

## How this project is set up

```
~/.config/ansible/pve-template.vault-pass    0600, outside the project, random 32 bytes
ansible/ansible.cfg                          vault_password_file = ~/.config/ansible/pve-template.vault-pass
ansible/group_vars/all/vault.yml             $ANSIBLE_VAULT;1.1;AES256 … (encrypted)
ansible/group_vars/all/main.yml              pve_token_secret: "{{ vault_pve_token_secret | default(env) }}"
```

- **`group_vars/all/` as a directory.** Ansible loads every file in it, so plain
  settings (`main.yml`) and encrypted secrets (`vault.yml`) sit side by side.
- **`vault_` prefix convention.** Secrets are defined only as `vault_*` in the
  encrypted file and referenced from `main.yml`. `grep -r vault_pve_token_secret`
  shows where a secret is used without decrypting anything.
- **Password file outside the repo.** Copying the project never copies the key.
  Back up the password file to your password manager: losing it means re-creating
  the vault, and anyone who has it plus the repo can read the secrets.

## Create it

```bash
scripts/03-vault-setup.sh
```

The script does three things:

1. Creates the password file: `openssl rand -base64 32 > ~/.config/ansible/pve-template.vault-pass; chmod 600`.
2. Writes the token from `.env` to a `mktemp` file (umask 077).
3. Encrypts it with `ansible-vault encrypt --output ansible/group_vars/all/vault.yml`, then `shred`s the temp file.

Then delete `PROXMOX_API_TOKEN_SECRET` from `.env`. `scripts/lib.sh` reads the
token from the vault (`ansible-vault view`) for the curl-based scripts too.

## Day-to-day commands

```bash
cd ansible
ansible-vault view   group_vars/all/vault.yml          # read
ansible-vault edit   group_vars/all/vault.yml          # edit in $EDITOR, re-encrypts on save
ansible-vault rekey  group_vars/all/vault.yml          # change the vault password
ansible-vault encrypt_string --name vault_x 's3cret'   # one encrypted value to paste into any YAML
ansible-playbook build-template.yml --ask-vault-pass   # if you prefer typing it over a file
```

Prefer not to keep the password in a file? Point `vault_password_file` at an
**executable** that prints it, for example from `pass`, `secret-tool`, or 1Password CLI:

```bash
#!/bin/sh
exec secret-tool lookup ansible vault pve-template
```

## Keeping secrets out of output and logs

The vault protects secrets **at rest**. Once decrypted, Ansible will print them
if a task shows them. A real leak happened while building this project:

> `verify-template.yml` looped over registered `uri` results. Ansible prints each
> loop item as the task label, and each item contained `invocation.module_args.headers`,
> which held `Authorization: PVEAPIToken=…=<secret>`. The secret landed in the
> terminal and in `logs/verify-*.log`.

Rules that came out of it:

- Never loop over registered results of tasks that carry credentials. Loop over
  the extracted field (`map(attribute='json') | map(attribute='data')`), or set
  `loop_control: { label: "{{ item.item }}" }`.
- Add `no_log: true` to any task whose *arguments* are secret (passwords in a
  `user:` module, tokens in `body`). It hides all output, including errors, so use it surgically.
- Don't run with `-vvv` when logs are shared; verbose mode prints module arguments.
- `ANSIBLE_LOG_PATH` files are plaintext. Keep `logs/` out of git (it is in `.gitignore`).
- If a secret leaks anyway: scrub the log
  (`sed -i -E 's/(PVEAPIToken=[^=]+=)[0-9a-f-]{36}/\1<redacted>/' logs/*`),
  and **rotate** the token if the output left your machine:
  `pveum user token remove root@pam ansible && pveum user token add root@pam ansible --privsep 0`,
  then `ansible-vault edit`.
