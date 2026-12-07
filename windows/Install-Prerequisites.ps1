#Requires -Version 5.1
<#
.SYNOPSIS
  Step 1 for Windows users: install everything needed for safe Proxmox access, if missing.

.DESCRIPTION
  Installs (only what is missing):
    * OpenSSH Client (Windows optional feature)              -- needs admin, self-elevates
    * ssh-agent service set to Automatic and started          -- needs admin, self-elevates
    * PowerShell 7 via winget (optional: -InstallPowerShell7)
    * Microsoft.PowerShell.SecretManagement + SecretStore     -- CurrentUser, no admin
    * a SecretStore vault named "PveAccess" (password-protected, locks after 15 min idle)
    * the PveAccess module into your user module folder, so "Import-Module PveAccess" works

  Re-running is safe: anything already present is left alone.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Install-Prerequisites.ps1
  pwsh -File .\Install-Prerequisites.ps1 -InstallPowerShell7
#>
[CmdletBinding()]
param([switch]$InstallPowerShell7, [switch]$SystemPartOnly)

$ErrorActionPreference = 'Stop'
function Say($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Ok($m)  { Write-Host " OK $m" -ForegroundColor Green }

$isWin = ($PSVersionTable.PSEdition -eq 'Desktop') -or [bool](Get-Variable IsWindows -ValueOnly -ErrorAction SilentlyContinue)
if (-not $isWin) { throw 'This script is for Windows. On Linux/macOS use your package manager for openssh and pwsh.' }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# ---------------------------------------------------------------- system part (admin)
function Install-SystemPart {
    Say 'OpenSSH Client'
    $cap = Get-WindowsCapability -Online -Name 'OpenSSH.Client*' | Select-Object -First 1
    if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null; Ok "installed $($cap.Name)" }
    else { Ok 'already installed' }

    Say 'ssh-agent service (keeps your unlocked key in memory, so the passphrase is typed once per login)'
    $svc = Get-Service ssh-agent
    if ($svc.StartType -ne 'Automatic') { Set-Service ssh-agent -StartupType Automatic }
    if ($svc.Status -ne 'Running') { Start-Service ssh-agent }
    Ok "ssh-agent $((Get-Service ssh-agent).Status), $((Get-Service ssh-agent).StartType)"
}

$needSystem = $false
try {
    $cap = Get-WindowsCapability -Online -Name 'OpenSSH.Client*' -ErrorAction Stop | Select-Object -First 1
    $agent = Get-Service ssh-agent -ErrorAction SilentlyContinue
    $needSystem = ($cap.State -ne 'Installed') -or (-not $agent) -or ($agent.StartType -ne 'Automatic') -or ($agent.Status -ne 'Running')
} catch { $needSystem = $true }   # Get-WindowsCapability itself needs admin on some builds

if ($SystemPartOnly) { Install-SystemPart; return }
if ($needSystem) {
    if ($isAdmin) { Install-SystemPart }
    else {
        Say 'OpenSSH client / ssh-agent need admin rights: opening an elevated window (approve the UAC prompt)'
        $exe = (Get-Process -Id $PID).Path
        $p = Start-Process $exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-SystemPartOnly')
        if ($p.ExitCode -ne 0) { throw "Elevated step failed (exit $($p.ExitCode))" }
        Ok 'system part done'
    }
} else { Ok 'OpenSSH client + ssh-agent already set up' }

# ---------------------------------------------------------------- PowerShell 7 (optional)
if ($InstallPowerShell7 -and -not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    Say 'PowerShell 7 via winget'
    winget install --id Microsoft.PowerShell --source winget --accept-package-agreements --accept-source-agreements
}

# ---------------------------------------------------------------- user part (no admin)
Say 'PowerShell secret modules (CurrentUser scope)'
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object Version -ge '2.8.5.201')) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
    }
}
foreach ($m in 'Microsoft.PowerShell.SecretManagement', 'Microsoft.PowerShell.SecretStore') {
    if (Get-Module -ListAvailable $m) { Ok "$m present" }
    else { Install-Module $m -Scope CurrentUser -Repository PSGallery -Force; Ok "$m installed" }
}
Import-Module Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore

Say 'SecretStore vault "PveAccess"'
if (-not (Get-SecretVault -Name PveAccess -ErrorAction SilentlyContinue)) {
    Register-SecretVault -Name PveAccess -ModuleName Microsoft.PowerShell.SecretStore -DefaultVault
    # Password-protected store; you choose the password on first use. Locks after 15 minutes idle.
    Set-SecretStoreConfiguration -Scope CurrentUser -Authentication Password -PasswordTimeout 900 -Interaction Prompt -Confirm:$false
    Ok 'registered (you will be asked to set the store password the first time a secret is saved)'
} else { Ok 'already registered' }

Say 'PveAccess module -> your user module path'
$userMods = ($env:PSModulePath -split [IO.Path]::PathSeparator | Where-Object { $_ -like "$HOME*" } | Select-Object -First 1)
if (-not $userMods) { $userMods = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules' }
$dest = Join-Path $userMods 'PveAccess'
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Copy-Item -Force -Path (Join-Path $PSScriptRoot 'PveAccess\*') -Destination $dest
Ok "copied to $dest"

Say 'Next steps'
Write-Host @'
  .\New-PveSshKey.ps1 -Server <pve-ip> -Alias pve   # SSH key for the Proxmox host (verifies its host key)
  .\Install-PveRootCa.ps1 -SshAlias pve            # trust the cluster CA (no more browser/TLS warnings)
  .\New-PveApiToken.ps1 -SshAlias pve              # least-privilege API user + token, straight into the vault
  .\Initialize-PveAccess.ps1 -Server <pve-ip> -Node <node> -TokenId 'winops@pve!<pc-name>'
'@
