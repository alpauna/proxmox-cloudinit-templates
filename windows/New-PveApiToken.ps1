#Requires -Version 5.1
<#
.SYNOPSIS
  Create a LEAST-PRIVILEGE Proxmox user + API token for PowerShell use and store the
  secret straight into your SecretManagement vault. It is never shown on screen.

.DESCRIPTION
  Runs pveum on the node over your SSH key (New-PveSshKey.ps1 first):
    * role  PveAccessOperator : list/clone/configure/start/stop VMs, read agent IPs, use storage + bridges
                                (add -AllowGuestExec for Invoke-PveGuestCommand)
    * user  <User>@pve         : no password at all (token-only account)
    * ACL   on -Path (default /, narrow it to a pool like /pool/lab to limit blast radius)
    * token <User>@pve!<TokenName>, expires after -ExpireDays (default 365)
  Re-running with the same names rotates the token: old one removed, new one stored.

.EXAMPLE
  .\New-PveApiToken.ps1 -SshAlias pve3 -User winops -TokenName laptop
  .\New-PveApiToken.ps1 -SshAlias pve3 -User winops -TokenName laptop -Path /pool/lab -AllowGuestExec
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SshAlias,
    [ValidatePattern('^[a-z][a-z0-9._-]{1,30}$')][string]$User = 'winops',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9._-]{1,30}$')][string]$TokenName = $env:COMPUTERNAME.ToLower(),
    [ValidatePattern('^/[A-Za-z0-9/_.-]*$')][string]$Path = '/',
    [int]$ExpireDays = 365,
    [switch]$AllowGuestExec
)
$ErrorActionPreference = 'Stop'
$privs = 'VM.Audit VM.Clone VM.Allocate VM.Config.Disk VM.Config.CPU VM.Config.Memory VM.Config.Network ' +
         'VM.Config.Cloudinit VM.Config.Options VM.Config.CDROM VM.Config.HWType VM.PowerMgmt VM.Console ' +
         'VM.GuestAgent.Audit Datastore.AllocateSpace Datastore.Audit SDN.Use Sys.Audit'
if ($AllowGuestExec) { $privs += ' VM.GuestAgent.Unrestricted' }
$expire = [DateTimeOffset]::UtcNow.AddDays($ExpireDays).ToUnixTimeSeconds()
$tokenId = "$User@pve!$TokenName"

$remote = @"
set -e
pveum role add PveAccessOperator -privs '$privs' 2>/dev/null || pveum role modify PveAccessOperator -privs '$privs'
pveum user add $User@pve --comment 'PowerShell API access (token only)' 2>/dev/null || true
pveum acl modify '$Path' -users $User@pve -roles PveAccessOperator
pveum user token remove $User@pve $TokenName 2>/dev/null || true
pveum user token add $User@pve $TokenName --privsep 0 --expire $expire --comment 'PveAccess' --output-format json
"@ -replace "`r", ''
$json = $remote | & ssh $SshAlias 'bash -s'
if ($LASTEXITCODE) { throw 'pveum failed on the node' }
$tok = ($json | Out-String | ConvertFrom-Json)
$secret = ConvertTo-SecureString $tok.value -AsPlainText -Force
$tok = $null; $json = $null

Import-Module PveAccess -ErrorAction SilentlyContinue
if (Get-Command Set-Secret -ErrorAction SilentlyContinue) {
    Set-Secret -Name "pve:$tokenId" -SecureStringSecret $secret
    Write-Host "Token $tokenId created (expires $(Get-Date ([DateTimeOffset]::FromUnixTimeSeconds($expire).UtcDateTime) -Format yyyy-MM-dd)) and stored in your vault as 'pve:$tokenId'." -ForegroundColor Green
} else {
    throw 'SecretManagement missing: run Install-Prerequisites.ps1, then re-run this script (it rotates the token).'
}
Write-Host "Next: .\Initialize-PveAccess.ps1 -Server <ip> -Node <node> -TokenId '$tokenId'"
