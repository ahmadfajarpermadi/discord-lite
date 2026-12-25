@echo off
if exist "%~dp0DiscordLite.exe" (
  start "" /min "%~dp0DiscordLite.exe"
) else (
  start "" /min powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0DiscordLite.ps1"
)
