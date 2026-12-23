# DiscordLite uninstaller — idempotent, safe to re-run.
# Wakes Discord first, stops the watcher, removes the autostart task and
# (unless -KeepFiles) the install directory. Use -WhatIf to preview.
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$InstallDir = (Join-Path $env:USERPROFILE 'DiscordLite'),
  [switch]$KeepFiles
)

$ErrorActionPreference = 'Continue'

# 1) Wake Discord so nothing is left frozen, then stop the watcher.
$stopScript = Join-Path $InstallDir 'Stop-DiscordLite.ps1'
if (Test-Path $stopScript) {
  if ($PSCmdlet.ShouldProcess('Discord processes', 'Wake all and stop watcher')) {
    & $stopScript
  }
} else {
  # Fall back to the repo copy so Discord is never left frozen.
  $repoStop = Join-Path $PSScriptRoot 'src\Stop-DiscordLite.ps1'
  if ((Test-Path $repoStop) -and $PSCmdlet.ShouldProcess('Discord processes', 'Wake all (repo copy)')) {
    & $repoStop
  }
}

# 2) Remove the autostart task if present.
if (Get-ScheduledTask -TaskName 'DiscordLite' -ErrorAction SilentlyContinue) {
  if ($PSCmdlet.ShouldProcess("Scheduled Task 'DiscordLite'", 'Unregister')) {
    Unregister-ScheduledTask -TaskName 'DiscordLite' -Confirm:$false
  }
}

# 3) Remove installed files.
if (-not $KeepFiles -and (Test-Path $InstallDir)) {
  if ($PSCmdlet.ShouldProcess($InstallDir, 'Remove install directory')) {
    Remove-Item $InstallDir -Recurse -Force
  }
}

if ($WhatIfPreference) { Write-Host 'WhatIf: no changes made.'; return }
Write-Host 'DiscordLite uninstalled. Discord is back to normal.'
