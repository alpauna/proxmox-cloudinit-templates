#Requires -Version 5.1
<#
.SYNOPSIS
  Trust your Proxmox cluster's own CA for the current Windows user, the proper fix for
  "certificate not trusted" (never use -SkipCertificateCheck).

.DESCRIPTION
  Copies /etc/pve/pve-root-ca.pem over SSH (already authenticated with your key and a
  verified host key, so the file can't be swapped in transit), shows its fingerprint and
  imports it into Cert:\CurrentUser\Root. Windows shows a security prompt: compare the
  thumbprint with the one printed here.

  Afterwards:
    * PveAccess works without a pinned fingerprint (Set-PveConnection without -CertificateFingerprint)
    * Edge/Chrome open https://<node>:8006 without warnings (Firefox has its own store)
  The CA is cluster-wide: all nodes' certificates are signed by it. Only the
  CurrentUser store is touched; nothing machine-wide, no admin needed.

  NOTE: the node certificate must contain the name you browse to. Check with
  Get-PveCertificateFingerprint. PVE includes the node's IPs and hostname by default.

.EXAMPLE
  .\Install-PveRootCa.ps1 -SshAlias pve3
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SshAlias)
$ErrorActionPreference = 'Stop'
$tmp = Join-Path ([IO.Path]::GetTempPath()) "pve-root-ca-$PID.pem"
try {
    & scp -q "${SshAlias}:/etc/pve/pve-root-ca.pem" $tmp
    if ($LASTEXITCODE) { throw "scp failed. Is 'ssh $SshAlias' working? (New-PveSshKey.ps1)" }
    $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($tmp)
    if (-not $cert.Subject.Contains('Proxmox')) { throw "Unexpected certificate subject: $($cert.Subject)" }
    Write-Host "Subject   : $($cert.Subject)"
    Write-Host "Valid to  : $($cert.NotAfter)"
    Write-Host "Thumbprint: $($cert.Thumbprint)  (Windows will show this in its prompt)" -ForegroundColor Yellow
    if ($PSVersionTable.PSEdition -eq 'Desktop' -or (Get-Variable IsWindows -ValueOnly -ErrorAction SilentlyContinue)) {
        Import-Certificate -FilePath $tmp -CertStoreLocation Cert:\CurrentUser\Root | Out-Null
        Write-Host 'Imported into CurrentUser\Root. Remove later with: certmgr.msc > Trusted Root > Proxmox Virtual Environment' -ForegroundColor Green
    } else {
        $dest = Join-Path $HOME '.pveaccess/pve-root-ca.pem'
        New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
        Copy-Item $tmp $dest -Force
        Write-Host "Not Windows: saved to $dest. Add it to your OS trust store (e.g. /usr/local/share/ca-certificates + update-ca-certificates)."
    }
} finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
