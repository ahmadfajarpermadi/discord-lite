# Berhenti total: bangunkan semua proses Discord, lalu matikan pengatur DiscordLite.
# Task autostart tetap terdaftar untuk logon berikutnya; untuk mematikan
# autostart-nya sekalian: Disable-ScheduledTask -TaskName 'DiscordLite'
$exe = Join-Path $PSScriptRoot 'DiscordLite.exe'
if (Test-Path $exe) {
  & $exe --resume-all
} else {
  & "$PSScriptRoot\DiscordLite.ps1" -ResumeAll
}
Stop-ScheduledTask -TaskName 'DiscordLite' -ErrorAction SilentlyContinue
Get-Process -Name 'DiscordLite' -ErrorAction SilentlyContinue |
  Where-Object { $_.Id -ne $PID } |
  ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match 'DiscordLite\.ps1' -and $_.CommandLine -notmatch 'Stop-DiscordLite' -and $_.ProcessId -ne $PID } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
# Bangunkan sekali lagi sesudah pengatur mati, jaga-jaga ada yang sempat
# membekukan ulang di antara dua langkah di atas.
if (Test-Path $exe) {
  & $exe --resume-all
} else {
  & "$PSScriptRoot\DiscordLite.ps1" -ResumeAll
}
Write-Host 'DiscordLite berhenti, Discord kembali normal.'
