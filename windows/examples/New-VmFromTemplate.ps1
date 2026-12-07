#Requires -Version 5.1
<#
.SYNOPSIS Example: make a VM from the cloud-init template and SSH into it, keys only.
.EXAMPLE  .\examples\New-VmFromTemplate.ps1 -NewId 120 -Name web01 -DiskSize 40G
.EXAMPLE  .\examples\New-VmFromTemplate.ps1 -NewId 121 -Name db01 -IpConfig 'ip=192.168.0.121/23,gw=192.168.0.1'
#>
param(
    [int]$TemplateId = 9131,
    [Parameter(Mandatory)][int]$NewId,
    [Parameter(Mandatory)][string]$Name,
    [string]$IpConfig = 'ip=dhcp',
    [string]$DiskSize = '',
    [string]$PublicKey = (Join-Path $HOME '.ssh\id_ed25519_pve.pub'),   # your key -> this VM
    [string]$VmUser = 'debian'
)
$ErrorActionPreference = 'Stop'
Import-Module PveAccess

$args_ = @{ TemplateId = $TemplateId; NewId = $NewId; Name = $Name; IpConfig = $IpConfig; Start = $true }
if ($DiskSize) { $args_.DiskSize = $DiskSize }
if (Test-Path $PublicKey) { $args_.SshPublicKeyFile = $PublicKey }   # else the template's default keys apply
$vm = New-PveVmFromTemplate @args_
$vm | Format-List
$ip = ($vm.IPv4 -split ',\s*')[0]

Write-Host "`nFirst login: the clone generated NEW host keys at first boot, so ssh asks to trust them." -ForegroundColor Yellow
Write-Host "To verify instead of guessing:  Invoke-PveGuestCommand -VmId $NewId -Command 'ssh-keygen','-lf','/etc/ssh/ssh_host_ed25519_key.pub'"
Write-Host "Then:  ssh -i $($PublicKey -replace '\.pub$','') $VmUser@$ip"
