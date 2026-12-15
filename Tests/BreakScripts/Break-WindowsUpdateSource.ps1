<#
.SYNOPSIS
    Writes UseUpdateClassPolicySource to the Windows Update policy key, one level too high.
.DESCRIPTION
    Some ConfigMgr client versions wrote this value to the wrong registry path.
    Validates that ConfigMgrClientHealth detects the value and removes it.
    The check runs only on a client that scans against WSUS (UseWUServer = 1)
    and where co-management does not give the Windows Update workload to Intune.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

$policyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$au = Get-ItemProperty -Path "$policyKey\AU" -ErrorAction SilentlyContinue
if ($au.UseWUServer -ne 1) {
    Write-Warning '[Break-WindowsUpdateSource] This client does not scan against WSUS. The health check skips it, so nothing is changed.'
    exit 0
}

$logDir = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\CCM\Logging\@Global' -ErrorAction SilentlyContinue).LogDirectory
if (-not $logDir) { $logDir = Join-Path $env:windir 'CCM\Logs' }
$line = Select-String -LiteralPath (Join-Path $logDir 'CoManagementHandler.log') -Pattern "Merged value for setting 'CoManagementSettings_Capabilities' is '(\d+)'" -ErrorAction SilentlyContinue | Select-Object -Last 1
if ($line -and ([int]$line.Matches[0].Groups[1].Value -band 0x10)) {
    Write-Warning '[Break-WindowsUpdateSource] Intune owns the Windows Update workload. The health check skips this client, so nothing is changed.'
    exit 0
}

Write-Host '[Break-WindowsUpdateSource] Writing UseUpdateClassPolicySource to the wrong path...' -ForegroundColor Yellow
New-ItemProperty -Path $policyKey -Name 'UseUpdateClassPolicySource' -Value 1 -PropertyType DWord -Force | Out-Null
Write-Host "[Break-WindowsUpdateSource] Done. $policyKey\UseUpdateClassPolicySource = 1" -ForegroundColor Red
