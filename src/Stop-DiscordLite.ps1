# Berhenti total: bangunkan semua proses Discord, lalu matikan pengatur DiscordLite.
# Task autostart tetap terdaftar untuk logon berikutnya; untuk mematikan
# autostart-nya sekalian: Disable-ScheduledTask -TaskName 'DiscordLite'
& "$PSScriptRoot\DiscordLite.ps1" -ResumeAll
Stop-ScheduledTask -TaskName 'DiscordLite' -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match 'DiscordLite\.ps1' -and $_.CommandLine -notmatch 'Stop-DiscordLite' -and $_.ProcessId -ne $PID } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Write-Host 'DiscordLite berhenti, Discord kembali normal.'
