<#
.SYNOPSIS
    Turns off .NET strong cryptography for .NET Framework 4 (64-bit).
.DESCRIPTION
    Sets SchUseStrongCrypto to 0 when it is 1. Validates that
    ConfigMgrClientHealth reports the setting. The fix is off by default
    (TlsConfiguration.Fix = false), so the health check only reports it.
    Run Restore-Breaks.ps1 after the test.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

$key = 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319'
$current = (Get-ItemProperty -LiteralPath $key -Name 'SchUseStrongCrypto' -ErrorAction SilentlyContinue).SchUseStrongCrypto
Write-Host "[Break-TlsConfiguration] Current SchUseStrongCrypto: $current" -ForegroundColor Gray
if ($current -ne 1) {
    Write-Warning '[Break-TlsConfiguration] SchUseStrongCrypto is not 1. The health check reports it already, so nothing is changed.'
    exit 0
}

$netKeys = 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v2.0.50727',
           'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v2.0.50727'
$already = foreach ($netKey in $netKeys) {
    if (-not (Test-Path -LiteralPath $netKey)) { continue }
    $values = Get-ItemProperty -LiteralPath $netKey -ErrorAction SilentlyContinue
    foreach ($name in 'SchUseStrongCrypto', 'SystemDefaultTlsVersions') { if ($values.$name -ne 1) { "$netKey\$name" } }
}
if ($already) {
    Write-Warning "[Break-TlsConfiguration] The health check reports .NET strong crypto before this break, so the finding proves nothing: $($already -join ', ')"
}
$marker = 'HKLM:\SOFTWARE\ConfigMgrClientHealthBreaks'
if (-not (Test-Path -LiteralPath $marker)) { New-Item -Path $marker -Force | Out-Null }
New-ItemProperty -LiteralPath $marker -Name 'TlsConfiguration' -Value 1 -PropertyType DWord -Force | Out-Null
Write-Host '[Break-TlsConfiguration] Setting SchUseStrongCrypto to 0...' -ForegroundColor Yellow
New-ItemProperty -LiteralPath $key -Name 'SchUseStrongCrypto' -Value 0 -PropertyType DWord -Force | Out-Null
Write-Host "[Break-TlsConfiguration] Done. $key\SchUseStrongCrypto = 0" -ForegroundColor Red
