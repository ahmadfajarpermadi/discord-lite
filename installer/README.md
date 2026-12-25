# DiscordLite installer

`discordlite.nsi` is the NSIS script for the one-click setup
(`DiscordLite-Setup-v<version>.exe`): per-user install to
`%USERPROFILE%\DiscordLite`, logon Scheduled Task autostart (registered
by `Register-DiscordLiteTask.ps1`, copied into the install folder),
Start Menu shortcuts, and a Settings > Apps uninstall entry. Upgrades
and uninstall wake Discord first via `Stop-DiscordLite.ps1`, so Discord
is never left frozen.

NSIS was chosen over Inno Setup because `makensis` builds natively on
Linux, so the setup can be produced from the same machine that
cross-compiles the Rust watcher — no Wine needed.

Build:

```sh
# Linux (NSISDIR points at the NSIS share dir if not installed system-wide)
cd installer
NSISDIR=/usr/share/nsis makensis discordlite.nsi
# -> ../dist/DiscordLite-Setup-v2.0.1.exe
```

```powershell
# Windows
cd installer
makensis discordlite.nsi
```

Silent install/uninstall: `DiscordLite-Setup-v2.0.1.exe /S` and
`%USERPROFILE%\DiscordLite\Uninstall.exe /S`.
