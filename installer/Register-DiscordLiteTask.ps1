# Registers (or replaces) the DiscordLite logon Scheduled Task.
# Called by the NSIS installer; safe to re-run. Per-user, no admin needed.
# The task runs the native watcher in the interactive desktop session,
# 15 s after logon, single instance, restart up to 3 times on failure.
$ErrorActionPreference = 'Stop'
$installDir = $PSScriptRoot
$exe = Join-Path $installDir 'DiscordLite.exe'
if (-not (Test-Path $exe)) { throw "DiscordLite.exe not found in $installDir" }

$action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $installDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$trigger.Delay = 'PT15S'
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew `
  -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
  -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'DiscordLite' -Action $action -Trigger $trigger `
  -Principal $principal -Settings $settings -Force | Out-Null
Write-Host "Scheduled Task 'DiscordLite' registered (logon, 15s delay)."
