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

Write-Host '[Break-TlsConfiguration] Setting SchUseStrongCrypto to 0...' -ForegroundColor Yellow
New-ItemProperty -LiteralPath $key -Name 'SchUseStrongCrypto' -Value 0 -PropertyType DWord -Force | Out-Null
Write-Host "[Break-TlsConfiguration] Done. $key\SchUseStrongCrypto = 0" -ForegroundColor Red
