@{
    RootModule        = 'PveAccess.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '5d6f7b0e-2c7e-4f6b-9a51-3b1f0e3c9a11'
    Author            = 'Als How To'
    Description       = 'Safe Proxmox VE API access from PowerShell: API tokens, validated TLS (CA trust or pinned fingerprint), encrypted secret storage.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('Set-PveConnection', 'Get-PveCertificateFingerprint', 'Set-PveTokenSecret',
                          'Invoke-PveApi', 'Wait-PveTask', 'Get-PveVm', 'Get-PveVmIp',
                          'Invoke-PveGuestCommand', 'New-PveVmFromTemplate')
}
