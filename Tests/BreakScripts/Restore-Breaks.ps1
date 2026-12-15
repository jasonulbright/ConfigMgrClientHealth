<#
.SYNOPSIS
    Reverses the break scripts for CcmEval task, Windows Update source, installer cache, TLS and Delivery Optimization.
.DESCRIPTION
    Run after a test of Break-TlsConfiguration.ps1 or Break-DeliveryOptimization.ps1,
    or when a fix is turned off in the config (Fix = false, or NotifyOnly on the device).
    Also reverses Break-CcmEvalTask.ps1, Break-WindowsUpdateSource.ps1 and
    Break-InstallerCache.ps1 when the health check did not repair them.
    Each step changes only a value that a break script sets. The TLS and Delivery
    Optimization steps run only when the break script changed the value.
    It does not reverse the other break scripts in this folder.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

function Write-Step {
    param([string]$Text, [bool]$Changed)
    if ($Changed) { Write-Host "[Restore-Breaks] $Text" -ForegroundColor Green }
    else { Write-Host "[Restore-Breaks] $Text" -ForegroundColor Gray }
}

# CcmEval task
$task = Get-ScheduledTask -TaskPath '\Microsoft\Configuration Manager\' -TaskName 'Configuration Manager Health Evaluation' -ErrorAction SilentlyContinue
if ($task -and $task.State -eq 'Disabled') {
    Enable-ScheduledTask -InputObject $task -ErrorAction SilentlyContinue | Out-Null
    Write-Step 'CcmEval task: enabled.' $true
}
else { Write-Step 'CcmEval task: no change.' $false }

# UseUpdateClassPolicySource at the wrong path
$policyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$policy = Get-ItemProperty -Path $policyKey -ErrorAction SilentlyContinue
if ($policy -and $policy.PSObject.Properties['UseUpdateClassPolicySource']) {
    Remove-ItemProperty -Path $policyKey -Name 'UseUpdateClassPolicySource' -ErrorAction SilentlyContinue
    Write-Step "Windows Update source: removed $policyKey\UseUpdateClassPolicySource." $true
}
else { Write-Step 'Windows Update source: no change.' $false }

# Cached Microsoft Policy Platform package
$installerDir = Join-Path $env:windir 'Installer'
$hidden = @(Get-ChildItem -LiteralPath $installerDir -Filter '*.cchbreak' -File -Force -ErrorAction SilentlyContinue)
foreach ($file in $hidden) {
    $original = Join-Path $installerDir ($file.Name -replace '\.cchbreak$', '')
    if (Test-Path -LiteralPath $original) {
        Remove-Item -LiteralPath $file.FullName -Force
        Write-Step "Installer cache: $original was recached; removed the hidden copy." $true
        continue
    }
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products'
    $owner = foreach ($key in @(Get-ChildItem -Path $root -ErrorAction SilentlyContinue)) {
        $props = Get-ItemProperty -Path (Join-Path $key.PSPath 'InstallProperties') -ErrorAction SilentlyContinue
        if ($props -and $props.LocalPackage -eq $original) { $props }
    }
    if ($owner) {
        Rename-Item -LiteralPath $file.FullName -NewName (Split-Path $original -Leaf)
        Write-Step "Installer cache: put back $original." $true
    }
    else {
        # The recache registered a new package name, so the hidden copy is not in use.
        Remove-Item -LiteralPath $file.FullName -Force
        Write-Step "Installer cache: removed the hidden copy of $original; no product uses that name now." $true
    }
}
if ($hidden.Count -eq 0) { Write-Step 'Installer cache: no change.' $false }

# Values that a break script changed. A break script that changed nothing leaves no marker.
$marker = 'HKLM:\SOFTWARE\ConfigMgrClientHealthBreaks'
$marked = Get-ItemProperty -LiteralPath $marker -ErrorAction SilentlyContinue

# .NET strong crypto
$netKey = 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319'
if ($marked.TlsConfiguration -eq 1 -and (Get-ItemProperty -LiteralPath $netKey -Name 'SchUseStrongCrypto' -ErrorAction SilentlyContinue).SchUseStrongCrypto -eq 0) {
    New-ItemProperty -LiteralPath $netKey -Name 'SchUseStrongCrypto' -Value 1 -PropertyType DWord -Force | Out-Null
    Write-Step "TLS: set $netKey\SchUseStrongCrypto to 1." $true
}
else { Write-Step 'TLS: no change.' $false }

# Delivery Optimization bypass mode
$doKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
if ($marked.DeliveryOptimization -eq 1 -and (Get-ItemProperty -LiteralPath $doKey -Name 'DODownloadMode' -ErrorAction SilentlyContinue).DODownloadMode -eq 100) {
    Remove-ItemProperty -LiteralPath $doKey -Name 'DODownloadMode' -ErrorAction SilentlyContinue
    Write-Step "Delivery Optimization: removed $doKey\DODownloadMode." $true
}
else { Write-Step 'Delivery Optimization: no change.' $false }

if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Recurse -Force }
