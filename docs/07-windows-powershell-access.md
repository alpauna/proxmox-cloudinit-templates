# 7. Safe Proxmox access from Windows with PowerShell

Linux users can skip this. Windows users get the same rules (keys and tokens, never
passwords; TLS always verified) using tools built into Windows 10/11 and
PowerShell 5.1 or 7.

Everything is in [`windows/`](../windows):

| File | What it does | Admin? |
|---|---|---|
| `Install-Prerequisites.ps1` | installs whatever is missing: OpenSSH Client, ssh-agent (Automatic), SecretManagement + SecretStore, a `PveAccess` vault, and copies the module into your module path | self-elevates only for OpenSSH/agent |
| `New-PveSshKey.ps1` | ed25519 key **with passphrase**, locks file ACLs, `ssh-add`, verifies the host key, installs it (Windows has no `ssh-copy-id`), writes a `~/.ssh/config` alias | no |
| `Install-PveRootCa.ps1` | copies `/etc/pve/pve-root-ca.pem` over SSH and imports it into `CurrentUser\Root` | no |
| `New-PveApiToken.ps1` | creates a **least-privilege** user, role, ACL and an **expiring** token over SSH, and stores the secret straight into the vault without displaying it | no |
| `Initialize-PveAccess.ps1` | connects with CA validation, or shows the fingerprint and pins it after you confirm; then a smoke test | no |
| `PveAccess/` module | `Invoke-PveApi`, `Get-PveVm`, `New-PveVmFromTemplate`, `Get-PveVmIp`, `Invoke-PveGuestCommand`, `Wait-PveTask`, … | no |
| `examples/New-VmFromTemplate.ps1` | clone template 9131, start, print IP, show how to verify the new host key | no |

## Step by step

```powershell
# 0. get the folder onto the PC (git clone, zip, share) and allow local scripts for this session
Set-ExecutionPolicy -Scope Process RemoteSigned
Unblock-File .\windows\*.ps1, .\windows\PveAccess\*, .\windows\examples\*.ps1   # if downloaded

cd .\windows
.\Install-Prerequisites.ps1                          # 1. installs anything missing (UAC prompt once)
.\New-PveSshKey.ps1 -Server 192.168.7.13 -Alias pve  # 2. key + host-key check + install
.\Install-PveRootCa.ps1 -SshAlias pve                # 3. trust the cluster CA (or skip and pin)
.\New-PveApiToken.ps1 -SshAlias pve                  # 4. winops@pve!<pc> token -> vault
.\Initialize-PveAccess.ps1 -Server 192.168.7.13 -Node pve3 -TokenId "winops@pve!$($env:COMPUTERNAME.ToLower())"

Import-Module PveAccess                              # 5. use it
Get-PveVm -Template
New-PveVmFromTemplate -TemplateId 9131 -NewId 120 -Name web01 -DiskSize 40G -Start
ssh -i ~/.ssh/id_ed25519_pve debian@<ip>
```

## Why each choice is the safe one

**SSH: Windows' own OpenSSH, ed25519 with a passphrase, held in ssh-agent.**
A person's key gets a passphrase. The agent means you type it once per login, not on
every connection. `IdentitiesOnly yes` in the config alias prevents "too many
authentication failures" when the agent holds several keys. Windows OpenSSH refuses a
private key that other users can read, so the script resets the file's ACL with `icacls`.
No PuTTY or `.ppk` conversion is needed.

**Host keys: verify, don't just type "yes".** The first connection shows the host's
fingerprint. Compare it with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` from the
web UI's node shell. Clones made from the template create new host keys on first boot,
and `Invoke-PveGuestCommand` can read them through the guest agent before you ever SSH in.

**Proxmox root password: used once, then turned off.** After the key is installed:
`PermitRootLogin prohibit-password` on each node. Even better, use a non-root shell user
for SSH, and use API tokens for automation.

**API: a token for a dedicated, least-privilege user.** `New-PveApiToken.ps1` creates:
- role `PveAccessOperator`: `VM.Audit VM.Clone VM.Allocate VM.Config.{Disk,CPU,Memory,Network,Cloudinit,Options,CDROM,HWType} VM.PowerMgmt VM.Console VM.GuestAgent.Audit Datastore.AllocateSpace Datastore.Audit SDN.Use Sys.Audit`. Running commands in guests (`VM.GuestAgent.Unrestricted`) is opt-in with `-AllowGuestExec`. The names were checked against PVE 9.3.
- user `winops@pve` with **no password** (token only)
- ACL on `/`, or narrow it with `-Path /pool/lab`
- token `winops@pve!<pc-name>` that **expires** in 365 days. Re-running the script rotates it.

The token value comes back over SSH and goes straight into the vault, never to the screen
or the clipboard. Revoke one PC's access with `pveum user token remove winops@pve <pc-name>`.

**Secret storage: SecretManagement + SecretStore, DPAPI as a fallback.** The SecretStore
vault is encrypted with a password you choose and locks after 15 minutes idle. Without
it, the module uses DPAPI (`Export-Clixml` of a SecureString), which only your Windows
account on that PC can decrypt. On non-Windows systems `Export-Clixml` does **not**
encrypt, so the module refuses that fallback there. `PVE_TOKEN_SECRET` (env) is for CI only
and prints a warning.

**TLS: always validated, two ways, and never "skip".**
1. *Trust the cluster CA* (`Install-PveRootCa.ps1`): the CA file arrives over the
   already-verified SSH connection. It goes into the **CurrentUser** store only. A bonus:
   Edge and Chrome stop warning on `https://<node>:8006`.
2. *Pin the node certificate*: `Initialize-PveAccess.ps1` shows the SHA-256 fingerprint the
   server presents, and you confirm it against the web UI (node > System > Certificates) or
   `openssl x509 -in /etc/pve/local/pve-ssl.pem -noout -fingerprint -sha256`. Pinning is
   done in a small C# validator (`PinnedHandler.cs`), so it works in PowerShell 5.1 and 7.
   Re-pin when the certificate is renewed.

`Invoke-RestMethod -SkipCertificateCheck` and
`[Net.ServicePointManager]::ServerCertificateValidationCallback = {$true}` turn off the one
thing that tells you you're talking to *your* Proxmox. Don't use them, even "just for the lab".

**Network.** Keep port 8006 and node SSH on a management network or VLAN, and reach it
from outside over a VPN (WireGuard has a Windows client). Never port-forward them. Turn on
TOTP or WebAuthn 2FA for web-UI logins (Datacenter > Permissions > Two Factor).

## Test status

| Part | How it was tested |
|---|---|
| `PveAccess` module: pinning, token from vault, `Get-PveVm`, `New-PveVmFromTemplate` (clone, start, agent IP), `Invoke-PveGuestCommand`, DELETE + `Wait-PveTask` | **run against Proxmox VE 9.3.1** with PowerShell 7.6 (on Linux), using SecretStore |
| wrong pinned fingerprint → refused; untrusted CA without pin → refused | run, both refused |
| fingerprint helper vs `openssl s_client` vs the API's own `certificates/info` | identical |
| privilege names in `New-PveApiToken.ps1` | checked against `/access/roles/Administrator` on PVE 9.3 |
| all `.ps1` scripts | parsed with the PowerShell parser |
| Windows-only parts: `Add-WindowsCapability`, ssh-agent service, `icacls`, DPAPI, `Import-Certificate`, UAC self-elevation, Windows PowerShell 5.1 | **not run** (no Windows machine here). Please report problems. |
| `New-PveSshKey.ps1`, `Install-PveRootCa.ps1`, `New-PveApiToken.ps1` | **not run** (they need root SSH to a node) |

## Everyday commands

```powershell
Import-Module PveAccess
Get-PveVm | Format-Table                                   # everything
Get-PveVm -Template                                        # templates only
Get-PveVmIp -VmId 120                                      # via guest agent
Invoke-PveApi GET 'nodes/pve3/qemu/120/config'             # any API call
Invoke-PveApi POST 'nodes/pve3/qemu/120/status/shutdown' | Wait-PveTask
Invoke-PveGuestCommand -VmId 120 -Command 'systemctl','is-active','nginx'   # needs -AllowGuestExec token
```
