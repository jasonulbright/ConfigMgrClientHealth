<#
.SYNOPSIS
    Hides the cached Windows Installer package of Microsoft Policy Platform.
.DESCRIPTION
    Renames the cached package in %windir%\Installer to <name>.cchbreak.
    Validates that ConfigMgrClientHealth detects the missing cache and
    recaches the package from the client source on the management point.
    Restore-Breaks.ps1 puts the package back if the health check does not.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

$root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products'
$product = foreach ($key in @(Get-ChildItem -Path $root -ErrorAction SilentlyContinue)) {
    $props = Get-ItemProperty -Path (Join-Path $key.PSPath 'InstallProperties') -ErrorAction SilentlyContinue
    if ($props -and $props.DisplayName -like 'Microsoft Policy Platform*') { $props }
}
$product = @($product) | Select-Object -First 1
if (-not $product) {
    Write-Error '[Break-InstallerCache] Microsoft Policy Platform is not installed. Is the ConfigMgr client installed?'
    exit 1
}

$package = $product.LocalPackage
if (-not $package -or -not (Test-Path -LiteralPath $package)) {
    Write-Warning "[Break-InstallerCache] The cached package is already missing: $package"
    exit 0
}

Write-Host "[Break-InstallerCache] $($product.DisplayName) $($product.DisplayVersion), cached package $package" -ForegroundColor Gray
Write-Host '[Break-InstallerCache] Renaming the cached package...' -ForegroundColor Yellow
Rename-Item -LiteralPath $package -NewName ((Split-Path $package -Leaf) + '.cchbreak') -ErrorAction Stop
Write-Host "[Break-InstallerCache] Done. $package is missing" -ForegroundColor Red
