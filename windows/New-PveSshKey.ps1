#Requires -Version 5.1
<#
.SYNOPSIS
  Create a dedicated ed25519 SSH key for Proxmox and install it on the host (Windows has no ssh-copy-id).

.DESCRIPTION
  1. ssh-keygen -t ed25519 -a 100 with a PASSPHRASE (interactive key for a person)
  2. Locks the private key file down to you (Windows OpenSSH refuses keys others can read)
  3. Adds it to ssh-agent so you type the passphrase once per login
  4. Shows the host's SSH fingerprint and asks you to compare it before trusting it
  5. Appends the public key to the target's authorized_keys (no duplicates). This is the LAST
     time you type that account's password.
  6. Adds a Host block to ~/.ssh/config so "ssh <alias>" just works

  In a Proxmox cluster /root/.ssh/authorized_keys lives in /etc/pve, so one install
  reaches every node.

.EXAMPLE
  .\New-PveSshKey.ps1 -Server 192.168.7.13 -Alias pve3
  .\New-PveSshKey.ps1 -Server 192.168.7.13 -User admin -Alias pve3-admin   # non-root shell account
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Server,
    [string]$User = 'root',
    [string]$Alias = 'pve',
    [string]$KeyName = 'id_ed25519_pve'
)
$ErrorActionPreference = 'Stop'
$sshDir = Join-Path $HOME '.ssh'
$key = Join-Path $sshDir $KeyName
New-Item -ItemType Directory -Force -Path $sshDir | Out-Null

if (-not (Test-Path $key)) {
    Write-Host "Creating $key. Choose a passphrase (it protects the key if this PC is stolen)." -ForegroundColor Cyan
    & ssh-keygen -t ed25519 -a 100 -C "$env:USERNAME@$env:COMPUTERNAME-pve-$(Get-Date -Format yyyy-MM-dd)" -f $key
    if ($LASTEXITCODE) { throw 'ssh-keygen failed' }
} else { Write-Host "Key exists: $key" }

# Windows OpenSSH: "UNPROTECTED PRIVATE KEY FILE" unless only you (and SYSTEM) can read it
& icacls $key /inheritance:r /grant:r "$($env:USERNAME):(R,W)" /grant:r 'SYSTEM:(F)' | Out-Null

if ((Get-Service ssh-agent -ErrorAction SilentlyContinue).Status -eq 'Running') {
    & ssh-add $key
} else { Write-Warning 'ssh-agent is not running (run Install-Prerequisites.ps1); you will type the passphrase on every connection.' }

Write-Host "`nVerify the host before trusting it. On the Proxmox console (web UI > node > Shell) run:" -ForegroundColor Yellow
Write-Host '    ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'
Write-Host 'and compare with the fingerprint ssh shows you below. Type "yes" only if they match.' -ForegroundColor Yellow

$pub = (Get-Content -Raw "$key.pub").Trim()
# Append only if not already present; keep permissions strict. Single-quoted remote script.
$remote = "umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; grep -qxF '$pub' ~/.ssh/authorized_keys || echo '$pub' >> ~/.ssh/authorized_keys; echo installed-on-`$(hostname)"
& ssh -o StrictHostKeyChecking=ask "$User@$Server" $remote
if ($LASTEXITCODE) { throw 'Installing the key failed' }

$cfg = Join-Path $sshDir 'config'
$block = @"

Host $Alias
    HostName $Server
    User $User
    IdentityFile ~/.ssh/$KeyName
    IdentitiesOnly yes
"@
if (-not (Test-Path $cfg) -or -not (Select-String -Path $cfg -Pattern "^Host $([regex]::Escape($Alias))\s*$" -Quiet)) {
    Add-Content -Path $cfg -Value $block
    Write-Host "Added 'Host $Alias' to $cfg"
}

& ssh -o BatchMode=yes $Alias 'echo key login OK on $(hostname)'
if ($LASTEXITCODE) { throw 'Key login test failed' }

Write-Host "`nDone. Recommended on each Proxmox node, now that keys work:" -ForegroundColor Green
Write-Host "    echo 'PermitRootLogin prohibit-password' > /etc/ssh/sshd_config.d/10-keys-only.conf && systemctl reload ssh"
