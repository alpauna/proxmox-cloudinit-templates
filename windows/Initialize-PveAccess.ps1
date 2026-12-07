#Requires -Version 5.1
<#
.SYNOPSIS
  Point PveAccess at your cluster and prove the connection is safe and working.

.DESCRIPTION
  * If the Proxmox CA is trusted (Install-PveRootCa.ps1), uses normal TLS validation.
  * Otherwise shows the server's certificate fingerprint and asks you to compare it with
    the web UI (node > System > Certificates > pve-ssl.pem) before pinning it.
  * Stores the token secret if it is not in the vault yet (New-PveApiToken.ps1 already does).
  * Lists templates as a smoke test.

.EXAMPLE
  .\Initialize-PveAccess.ps1 -Server 192.168.7.13 -Node pve3 -TokenId 'winops@pve!laptop'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Server,
    [Parameter(Mandatory)][string]$Node,
    [Parameter(Mandatory)][string]$TokenId
)
$ErrorActionPreference = 'Stop'
Import-Module PveAccess -ErrorAction SilentlyContinue
if (-not (Get-Command Set-PveConnection -ErrorAction SilentlyContinue)) { Import-Module (Join-Path $PSScriptRoot 'PveAccess') }

# 1. Does normal TLS validation already succeed (CA trusted)?
$caTrusted = $true
try { $null = Invoke-WebRequest -UseBasicParsing -Uri "https://${Server}:8006/" -Method Head -TimeoutSec 10 }
catch { if ($_.Exception.GetBaseException() -is [System.Security.Authentication.AuthenticationException] -or "$_" -match 'certificate|SSL|trust') { $caTrusted = $false } }

if ($caTrusted) {
    Write-Host 'Proxmox CA is trusted: using normal certificate validation.' -ForegroundColor Green
    Set-PveConnection -Server $Server -Node $Node -TokenId $TokenId
} else {
    $fp = Get-PveCertificateFingerprint -Server $Server
    Write-Host "`nServer presents: $($fp.Subject)`nSHA-256: $($fp.SHA256)" -ForegroundColor Yellow
    Write-Host 'Compare with the web UI (node > System > Certificates > pve-ssl.pem > View Certificate)'
    Write-Host 'or the node console:  openssl x509 -in /etc/pve/local/pve-ssl.pem -noout -fingerprint -sha256'
    if ((Read-Host 'Do they match exactly? (yes/no)') -ne 'yes') { throw 'Fingerprint not confirmed: not connecting.' }
    Set-PveConnection -Server $Server -Node $Node -TokenId $TokenId -CertificateFingerprint $fp.SHA256
    Write-Host 'Pinned. If the node certificate is renewed later, re-run this script.' -ForegroundColor Green
}

# 2. Token secret present?
$have = $false
if (Get-Command Get-Secret -ErrorAction SilentlyContinue) { $have = [bool](Get-SecretInfo -Name "pve:$TokenId" -ErrorAction SilentlyContinue) }
if (-not $have) { Set-PveTokenSecret }

# 3. Smoke test
Get-PveVm -Template | Format-Table vmid, name, node, tags -AutoSize
