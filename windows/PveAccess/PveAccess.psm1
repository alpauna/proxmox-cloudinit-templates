#Requires -Version 5.1
<#
  PveAccess -- safe Proxmox VE API access from PowerShell (Windows PowerShell 5.1 and PowerShell 7+).

  Rules this module enforces:
    * API TOKENS, never the root password.
    * TLS is ALWAYS validated: either the Proxmox root CA is trusted (Install-PveRootCa.ps1)
      or the server certificate's SHA-256 fingerprint is pinned. There is no
      "skip certificate check" switch on purpose.
    * The token secret is never written in plaintext: SecretManagement vault, or DPAPI
      (Windows, per-user) as a fallback. PVE_TOKEN_SECRET env var only for CI.

  Quick start:
    Import-Module .\PveAccess
    Set-PveConnection -Server 192.168.7.13 -Node pve3 -TokenId 'winuser@pve!laptop' -CertificateFingerprint 'AB:CD:...'
    Set-PveTokenSecret                      # prompts, stores encrypted
    Get-PveVm -Template
#>

Set-StrictMode -Version 3.0
$script:ConfigDir  = if ($env:PVEACCESS_HOME) { $env:PVEACCESS_HOME } else { Join-Path $HOME '.pveaccess' }
$script:ConfigFile = Join-Path $script:ConfigDir 'config.json'
$script:Client     = $null
$script:ClientKey  = $null

# --- certificate pinning handler (C# in PinnedHandler.cs, so the TLS callback never
#     needs a PowerShell runspace) ---
if (-not ('PveAccess.PinnedHandler' -as [type])) {
    $cs = Join-Path $PSScriptRoot 'PinnedHandler.cs'
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        # Windows PowerShell 5.1 / .NET Framework 4.7.1+
        Add-Type -AssemblyName System.Net.Http
        Add-Type -Path $cs -ReferencedAssemblies System.Net.Http, System.Security, System.Core
    } else {
        Add-Type -Path $cs
    }
}

function Test-PveSecretVault {
    # SecretManagement installed AND at least one vault registered
    if (-not (Get-Command Get-SecretVault -ErrorAction SilentlyContinue)) { return $false }
    return [bool](Get-SecretVault -ErrorAction SilentlyContinue)
}

function Test-PveIsWindows {
    # $IsWindows does not exist in Windows PowerShell 5.1 (and StrictMode would throw)
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return $true }
    return [bool](Get-Variable -Name IsWindows -ValueOnly -ErrorAction SilentlyContinue)
}

function Get-PveConfig {
    if (-not (Test-Path $script:ConfigFile)) { throw "Not configured. Run Set-PveConnection first." }
    Get-Content -Raw $script:ConfigFile | ConvertFrom-Json
}

function Set-PveConnection {
    <#
      .SYNOPSIS Save server, node, token id and (optionally) a pinned certificate fingerprint.
      .DESCRIPTION Nothing secret is stored here. Get the fingerprint from the Proxmox web UI:
        Datacenter > <node> > System > Certificates > pve-ssl.pem > View Certificate (SHA-256),
        or on the node console:  openssl x509 -in /etc/pve/local/pve-ssl.pem -noout -fingerprint -sha256
        Omit it if you imported the Proxmox root CA with Install-PveRootCa.ps1.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Server,
        [Parameter(Mandatory)][string]$Node,
        [Parameter(Mandatory)][ValidatePattern('^[^@!]+@[^@!]+![A-Za-z0-9._-]+$')][string]$TokenId,
        [ValidatePattern('^([0-9A-Fa-f]{2}:?){32}$')][string]$CertificateFingerprint,
        [int]$Port = 8006
    )
    if (-not (Test-Path $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir | Out-Null }
    [pscustomobject]@{
        Server = $Server; Port = $Port; Node = $Node; TokenId = $TokenId
        CertificateFingerprint = $CertificateFingerprint
    } | ConvertTo-Json | Set-Content -Encoding UTF8 $script:ConfigFile
    $script:Client = $null
    Write-Host "Saved $script:ConfigFile (no secrets in it)."
}

function Get-PveCertificateFingerprint {
    <#
      .SYNOPSIS Show the SHA-256 fingerprint the server presents RIGHT NOW.
      .DESCRIPTION Trust-on-first-use helper. COMPARE the output with the fingerprint shown in
        the Proxmox web UI or on the node console before passing it to Set-PveConnection.
        If they differ, stop: something is intercepting the connection.
    #>
    [CmdletBinding()] param([Parameter(Mandatory)][string]$Server, [int]$Port = 8006)
    $tcp = [System.Net.Sockets.TcpClient]::new($Server, $Port)
    try {
        $cb = [System.Net.Security.RemoteCertificateValidationCallback] { $true }   # we only READ the cert here
        $ssl = [System.Net.Security.SslStream]::new($tcp.GetStream(), $false, $cb)
        $ssl.AuthenticateAsClient($Server)
        $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($ssl.RemoteCertificate)
        [pscustomobject]@{
            Subject = $cert.Subject; Issuer = $cert.Issuer; NotAfter = $cert.NotAfter
            SHA256  = [PveAccess.PinnedHandler]::Sha256($cert)
        }
    } finally { $tcp.Dispose() }
}

function Set-PveTokenSecret {
    <#
      .SYNOPSIS Store the API token secret encrypted (prompted, never echoed).
      .DESCRIPTION Uses Microsoft.PowerShell.SecretManagement if installed (recommended; works
        on any OS). Otherwise on Windows: DPAPI-encrypted file only this Windows user on this
        PC can decrypt. Refuses to store it any other way.
    #>
    [CmdletBinding()] param([securestring]$Secret)
    $cfg = Get-PveConfig
    if (-not $Secret) { $Secret = Read-Host -AsSecureString "API token secret for $($cfg.TokenId)" }
    $name = "pve:$($cfg.TokenId)"
    if (Test-PveSecretVault) {
        Set-Secret -Name $name -SecureStringSecret $Secret
        Write-Host "Stored in SecretManagement vault as '$name'."
    } elseif (Test-PveIsWindows) {
        $file = Join-Path $script:ConfigDir 'token.dpapi.xml'
        $Secret | Export-Clixml -LiteralPath $file          # DPAPI: user + machine bound
        Write-Host "Stored DPAPI-encrypted in $file (only you, on this PC, can read it)."
    } else {
        throw "No safe store available. Run Install-Prerequisites.ps1 (installs SecretManagement + SecretStore and registers a vault)."
    }
    $script:Client = $null
}

function Get-PveTokenSecretPlain {
    $cfg = Get-PveConfig
    $name = "pve:$($cfg.TokenId)"
    $sec = $null
    if (Test-PveSecretVault) {
        $sec = Get-Secret -Name $name -ErrorAction SilentlyContinue
    }
    if (-not $sec) {
        $file = Join-Path $script:ConfigDir 'token.dpapi.xml'
        if (Test-Path $file) { $sec = Import-Clixml -LiteralPath $file }
    }
    if ($sec) { return [System.Net.NetworkCredential]::new('', $sec).Password }
    if ($env:PVE_TOKEN_SECRET) {
        Write-Warning 'Using PVE_TOKEN_SECRET from the environment (CI use only).'
        return $env:PVE_TOKEN_SECRET
    }
    throw "No token secret stored. Run Set-PveTokenSecret."
}

function Get-PveClient {
    $cfg = Get-PveConfig
    $key = "$($cfg.Server)|$($cfg.TokenId)|$($cfg.CertificateFingerprint)"
    if ($script:Client -and $script:ClientKey -eq $key) { return $script:Client }
    if ($cfg.CertificateFingerprint) {
        $handler = [PveAccess.PinnedHandler]::Create($cfg.CertificateFingerprint)
    } else {
        $handler = [System.Net.Http.HttpClientHandler]::new()   # normal OS trust store validation
    }
    $c = [System.Net.Http.HttpClient]::new($handler)
    $c.BaseAddress = [uri]"https://$($cfg.Server):$($cfg.Port)/api2/json/"
    $c.Timeout = [timespan]::FromSeconds(60)
    $null = $c.DefaultRequestHeaders.TryAddWithoutValidation('Authorization', "PVEAPIToken=$($cfg.TokenId)=$(Get-PveTokenSecretPlain)")
    $script:Client = $c; $script:ClientKey = $key
    return $c
}

function Invoke-PveApi {
    <#
      .SYNOPSIS Call the Proxmox API. Returns the "data" member.
      .EXAMPLE Invoke-PveApi GET 'cluster/resources?type=vm'
      .EXAMPLE Invoke-PveApi POST 'nodes/pve3/qemu/9131/clone' @{ newid = 120; name = 'web01'; full = 1 }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][ValidateSet('GET', 'POST', 'PUT', 'DELETE')][string]$Method,
        [Parameter(Mandatory, Position = 1)][string]$Path,
        [Parameter(Position = 2)][hashtable]$Body
    )
    $c = Get-PveClient
    $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), $Path.TrimStart('/'))
    if ($Body) {
        $pairs = [System.Collections.Generic.List[System.Collections.Generic.KeyValuePair[string, string]]]::new()
        foreach ($k in $Body.Keys) {
            foreach ($v in @($Body[$k])) {   # arrays become repeated keys (e.g. agent exec command)
                $pairs.Add([System.Collections.Generic.KeyValuePair[string, string]]::new($k, [string]$v))
            }
        }
        $req.Content = [System.Net.Http.FormUrlEncodedContent]::new($pairs)
    }
    try {
        $resp = $c.SendAsync($req).GetAwaiter().GetResult()
    } catch {
        $inner = $_.Exception.GetBaseException().Message
        throw "Proxmox $Method $Path failed: $inner  (TLS? check the pinned fingerprint or that the Proxmox CA is trusted)"
    }
    $text = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    if (-not $resp.IsSuccessStatusCode) {
        throw "Proxmox $Method $Path -> $([int]$resp.StatusCode) $($resp.ReasonPhrase): $text"
    }
    ($text | ConvertFrom-Json).data
}

function Wait-PveTask {
    <# .SYNOPSIS Wait for a task (UPID) to finish; throw unless it ended OK. #>
    [CmdletBinding()] param([Parameter(Mandatory, ValueFromPipeline)][string]$Upid, [int]$TimeoutSeconds = 900)
    process {
        $node = $Upid.Split(':')[1]
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        do {
            $st = Invoke-PveApi GET "nodes/$node/tasks/$([uri]::EscapeDataString($Upid))/status"
            if ($st.status -eq 'stopped') {
                if ($st.exitstatus -ne 'OK') { throw "Task $Upid failed: $($st.exitstatus)" }
                return
            }
            Start-Sleep -Seconds 2
        } while ((Get-Date) -lt $deadline)
        throw "Timed out waiting for $Upid"
    }
}

function Get-PveVm {
    <# .SYNOPSIS List VMs (or only templates) across the cluster. #>
    [CmdletBinding()] param([switch]$Template, [int]$VmId)
    $all = Invoke-PveApi GET 'cluster/resources?type=vm'
    $all = $all | Where-Object { $_.type -eq 'qemu' }
    if ($Template) { $all = $all | Where-Object { $_.template -eq 1 } }
    if ($VmId)     { $all = $all | Where-Object { $_.vmid -eq $VmId } }
    $all | Sort-Object vmid | Select-Object vmid, name, node, status, template, tags,
        @{ n = 'maxmemGB'; e = { [math]::Round($_.maxmem / 1GB, 1) } },
        @{ n = 'maxdiskGB'; e = { [math]::Round($_.maxdisk / 1GB, 1) } }
}

function Invoke-PveGuestCommand {
    <# .SYNOPSIS Run a command inside a VM through qemu-guest-agent (no SSH needed). #>
    [CmdletBinding()] param([Parameter(Mandatory)][int]$VmId, [Parameter(Mandatory)][string[]]$Command, [string]$Node)
    if (-not $Node) { $Node = (Get-PveVm -VmId $VmId).node }
    $r = Invoke-PveApi POST "nodes/$Node/qemu/$VmId/agent/exec" @{ command = $Command }
    do { Start-Sleep -Milliseconds 700; $s = Invoke-PveApi GET "nodes/$Node/qemu/$VmId/agent/exec-status?pid=$($r.pid)" } until ($s.exited -eq 1)
    $p = $s.PSObject.Properties      # fields are omitted when empty
    [pscustomobject]@{
        ExitCode = if ($p['exitcode']) { $s.exitcode } else { $null }
        Output   = if ($p['out-data']) { $s.'out-data' } else { '' }
        Error    = if ($p['err-data']) { $s.'err-data' } else { '' }
    }
}

function Get-PveVmIp {
    <# .SYNOPSIS IPv4 addresses reported by qemu-guest-agent (waits for the agent). #>
    [CmdletBinding()] param([Parameter(Mandatory)][int]$VmId, [string]$Node, [int]$TimeoutSeconds = 300)
    if (-not $Node) { $Node = (Get-PveVm -VmId $VmId).node }
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        try {
            $ifs = (Invoke-PveApi GET "nodes/$Node/qemu/$VmId/agent/network-get-interfaces").result
            $ips = $ifs | Where-Object { $_.name -ne 'lo' } | ForEach-Object { $_.'ip-addresses' } |
                Where-Object { $_.'ip-address-type' -eq 'ipv4' } | ForEach-Object { $_.'ip-address' }
            if ($ips) { return $ips }
        } catch { }   # agent not up yet
        Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $deadline)
    throw "No IPv4 from the guest agent of VM $VmId within $TimeoutSeconds s"
}

function New-PveVmFromTemplate {
    <#
      .SYNOPSIS Clone a cloud-init template into a new VM, keys only, and optionally start it.
      .EXAMPLE New-PveVmFromTemplate -TemplateId 9131 -NewId 120 -Name web01 -DiskSize 40G -Start
      .EXAMPLE New-PveVmFromTemplate -TemplateId 9131 -NewId 121 -Name db01 -IpConfig 'ip=192.168.0.121/23,gw=192.168.0.1' -SshPublicKeyFile ~/.ssh/id_ed25519.pub -Start
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][int]$TemplateId,
        [Parameter(Mandatory)][int]$NewId,
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.-]*$')][string]$Name,
        [string]$IpConfig = 'ip=dhcp',
        [ValidatePattern('^\d+G$')][string]$DiskSize,
        [string[]]$SshPublicKeyFile,       # replaces the template's default keys for THIS VM
        [int]$Cores, [int]$MemoryMB,
        [switch]$Linked,                   # linked clone (fast, depends on the template) instead of full
        [switch]$Start
    )
    $t = Get-PveVm -VmId $TemplateId
    if (-not $t -or $t.template -ne 1) { throw "VM $TemplateId is not a template" }
    if (Get-PveVm -VmId $NewId) { throw "VMID $NewId already exists" }
    $node = $t.node
    if (-not $PSCmdlet.ShouldProcess("$($t.name) -> $NewId ($Name)", 'clone')) { return }

    Invoke-PveApi POST "nodes/$node/qemu/$TemplateId/clone" @{ newid = $NewId; name = $Name; full = [int](-not $Linked) } | Wait-PveTask
    $cfg = @{ ipconfig0 = $IpConfig }
    if ($Cores)    { $cfg.cores = $Cores }
    if ($MemoryMB) { $cfg.memory = $MemoryMB }
    if ($SshPublicKeyFile) {
        $keys = ($SshPublicKeyFile | ForEach-Object { (Get-Content -Raw (Resolve-Path $_)).Trim() }) -join "`n"
        $cfg.sshkeys = [uri]::EscapeDataString($keys)      # PVE wants it fully URL-encoded (incl. '/')
    }
    Invoke-PveApi PUT "nodes/$node/qemu/$NewId/config" $cfg | Out-Null
    if ($DiskSize) { $r = Invoke-PveApi PUT "nodes/$node/qemu/$NewId/resize" @{ disk = 'scsi0'; size = $DiskSize }; if ($r -is [string] -and $r -like 'UPID:*') { $r | Wait-PveTask } }
    $out = [pscustomobject]@{ VmId = $NewId; Name = $Name; Node = $node; IPv4 = $null }
    if ($Start) {
        Invoke-PveApi POST "nodes/$node/qemu/$NewId/status/start" | Wait-PveTask
        $out.IPv4 = (Get-PveVmIp -VmId $NewId -Node $node) -join ', '
    }
    $out
}

Export-ModuleMember -Function Set-PveConnection, Get-PveCertificateFingerprint, Set-PveTokenSecret,
    Invoke-PveApi, Wait-PveTask, Get-PveVm, Get-PveVmIp, Invoke-PveGuestCommand, New-PveVmFromTemplate
