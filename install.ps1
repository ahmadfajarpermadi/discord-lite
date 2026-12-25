# DiscordLite installer — idempotent, safe to re-run.
# Copies the watcher to %USERPROFILE%\DiscordLite and registers a logon
# Scheduled Task (hidden, single instance). Use -WhatIf to preview.
# Prefers the native Rust build (src\DiscordLite.exe) when present; the
# PowerShell watcher stays installed as fallback either way.
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$InstallDir = (Join-Path $env:USERPROFILE 'DiscordLite'),
  [switch]$NoAutostart,
  [switch]$StartNow
)

$ErrorActionPreference = 'Stop'
$srcDir = Join-Path $PSScriptRoot 'src'
$files = @('DiscordLite.ps1', 'Stop-DiscordLite.ps1', 'Start-DiscordLite.bat', 'Stop-DiscordLite.bat')
$useExe = Test-Path (Join-Path $srcDir 'DiscordLite.exe')
if ($useExe) { $files += 'DiscordLite.exe' }

foreach ($f in $files) {
  if (-not (Test-Path (Join-Path $srcDir $f))) { throw "Missing source file: src\$f" }
}

if ($PSCmdlet.ShouldProcess($InstallDir, 'Create install directory')) {
  New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
}
foreach ($f in $files) {
  if ($PSCmdlet.ShouldProcess((Join-Path $InstallDir $f), 'Copy file (overwrite if present)')) {
    Copy-Item (Join-Path $srcDir $f) (Join-Path $InstallDir $f) -Force
  }
}

if (-not $NoAutostart) {
  $script = Join-Path $InstallDir 'DiscordLite.ps1'
  if ($PSCmdlet.ShouldProcess("Scheduled Task 'DiscordLite'", 'Register logon autostart (replaces existing)')) {
    if ($useExe) {
      $action = New-ScheduledTaskAction -Execute (Join-Path $InstallDir 'DiscordLite.exe')
    } else {
      $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    }
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $trigger.Delay = 'PT15S'
    $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew `
      -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
      -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
      -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    # -Force makes re-running replace the task instead of duplicating it.
    Register-ScheduledTask -TaskName 'DiscordLite' -Action $action -Trigger $trigger `
      -Principal $principal -Settings $settings -Force | Out-Null
  }
}

if ($StartNow -and $PSCmdlet.ShouldProcess('DiscordLite watcher', 'Start now')) {
  if (-not $NoAutostart) {
    Start-ScheduledTask -TaskName 'DiscordLite'
  } elseif ($useExe) {
    Start-Process (Join-Path $InstallDir 'DiscordLite.exe') -WindowStyle Hidden
  } else {
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList `
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $InstallDir 'DiscordLite.ps1')
  }
}

if ($WhatIfPreference) { Write-Host 'WhatIf: no changes made.'; return }
Write-Host "DiscordLite installed to $InstallDir"
if (-not $NoAutostart) { Write-Host "Autostart: Scheduled Task 'DiscordLite' at logon (15s delay)." }
Write-Host 'Stop:      powershell -File "'"$InstallDir\Stop-DiscordLite.ps1"'"'
Write-Host 'Uninstall: powershell -File .\uninstall.ps1'
