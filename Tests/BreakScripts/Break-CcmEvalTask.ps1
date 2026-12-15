<#
.SYNOPSIS
    Disables the ConfigMgr client health evaluation (CcmEval) scheduled task.
.DESCRIPTION
    Validates that ConfigMgrClientHealth detects the disabled CcmEval task
    and enables it again.
.NOTES
    Run on a LAB endpoint only. Set $env:YOURLAB = 'true' first.
#>
#Requires -RunAsAdministrator

if ($env:YOURLAB -ne 'true') {
    Write-Error "Safety check failed. Set `$env:YOURLAB = 'true' before running break scripts."
    exit 1
}

$task = Get-ScheduledTask -TaskPath '\Microsoft\Configuration Manager\' -TaskName 'Configuration Manager Health Evaluation' -ErrorAction SilentlyContinue
if (-not $task) {
    Write-Error '[Break-CcmEvalTask] Task not found. Is the ConfigMgr client installed?'
    exit 1
}

Write-Host "[Break-CcmEvalTask] Current state: $($task.State)" -ForegroundColor Gray
Write-Host '[Break-CcmEvalTask] Disabling the task...' -ForegroundColor Yellow
Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
Write-Host '[Break-CcmEvalTask] Done. CcmEval task is disabled' -ForegroundColor Red
