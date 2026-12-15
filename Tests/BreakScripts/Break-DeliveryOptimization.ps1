<#
.SYNOPSIS
    Sets the Delivery Optimization download mode policy to bypass (100).
.DESCRIPTION
    Validates that ConfigMgrClientHealth reports Delivery Optimization in
    bypass mode. The health check only reports this setting.
    Run Restore-Breaks.ps1 after the test.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

$key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
$current = (Get-ItemProperty -LiteralPath $key -Name 'DODownloadMode' -ErrorAction SilentlyContinue).DODownloadMode
if ($null -ne $current) {
    Write-Warning "[Break-DeliveryOptimization] A policy already sets DODownloadMode to $current. Nothing is changed."
    exit 0
}

if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
$marker = 'HKLM:\SOFTWARE\ConfigMgrClientHealthBreaks'
if (-not (Test-Path -LiteralPath $marker)) { New-Item -Path $marker -Force | Out-Null }
New-ItemProperty -LiteralPath $marker -Name 'DeliveryOptimization' -Value 1 -PropertyType DWord -Force | Out-Null
Write-Host '[Break-DeliveryOptimization] Setting DODownloadMode to 100 (bypass)...' -ForegroundColor Yellow
New-ItemProperty -LiteralPath $key -Name 'DODownloadMode' -Value 100 -PropertyType DWord -Force | Out-Null
Write-Host "[Break-DeliveryOptimization] Done. $key\DODownloadMode = 100" -ForegroundColor Red
