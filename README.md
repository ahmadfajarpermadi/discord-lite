# DiscordLite

A resource saver for the official Discord app on Windows, using a
**FreezeWhilePlaying** pattern like KernelOS's SteamLite: Discord's renderer
and GPU processes are frozen and their working sets trimmed only when it is
genuinely safe, then woken instantly when Discord is opened again.

## Measured results

Tested on a Windows 11 (KernelOS) PC on 23 December 2026.

### Idle, no voice, window hidden to tray

- Total working set of Discord's 6 processes: **1,122 MB → ~369 MB**
  (renderer 595 MB → 0 MB, gpu-process ~159 MB → 3.4 MB).
- Task Manager's grouped Discord figure: **603 MB → 103 MB**.
  (Task Manager's grouped figure can differ from the per-process sum.)

### Voice mode (trim without suspending)

While voice was active, periodic working-set trims measured:

- First trim: **853 MB → 40 MB**
- Second trim, about a minute later: **446 MB → 44 MB**

The working set grows back between trims (40 MB → 446 MB within a minute in
this test) because Discord touches its pages again. Trimming returns inactive
RAM to Windows; it is not a permanent reduction, and private memory does not
shrink. See [Honest limits](#honest-limits).

### Wake behaviour

- Waking instantly when the Discord window becomes visible was tested
  directly: with the window shown again, the watcher logged the wake within
  seconds, the renderer climbed back from 0 MB, and all 6 Discord processes
  were responding.
- Voice + game (e.g. voice chat while playing FiveM) has **not** been tested
  yet. The watcher is designed to never freeze while voice is detected, but
  that condition still needs proof in real use before it can be claimed.

## How it works

The watcher (`src/DiscordLite.ps1`) polls every 2 seconds and freezes only
the `renderer` + `gpu-process` processes when **all** conditions hold:

1. No active voice — detected conservatively from Discord's microphone use
   (CapabilityAccessManager registry) **or** UDP endpoints owned by Discord
   processes (voice/WebRTC). When in doubt, it does not freeze.
2. Discord's main window is not visible (hidden to tray/minimized), detected
   via `EnumWindows` (class `Chrome_WidgetWin_1`, visible, not iconic,
   larger than 200×200).
3. The hidden state has persisted continuously for ≥ 30 seconds (no
   freeze/wake flapping).

Window visible, in front, or voice starting → everything wakes immediately.
During voice nothing is frozen; instead working sets are trimmed
periodically without suspending (gpu-process every 30 s,
renderer+main+utility every 60 s).

## Requirements

- Windows 10/11 with the official Discord app installed.
- PowerShell 5.1 (built into Windows). No Administrator rights needed.

## Install

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

The install script copies files to `%USERPROFILE%\DiscordLite\` and
registers a `DiscordLite` Scheduled Task that runs at every logon (15 s
delay, hidden window, single instance). Safe to re-run: files are
overwritten and the task re-registered, never duplicated.
Use `-WhatIf` to preview without changing anything.

Or run manually without installing:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\DiscordLite.ps1
```

## Stop & uninstall

```powershell
# Stop this session only (autostart stays enabled)
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\DiscordLite\Stop-DiscordLite.ps1"

# Full uninstall: wake Discord, remove task + files
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
```

Stopping always wakes every Discord process first, so Discord returns to
normal. To disable autostart only:
`Disable-ScheduledTask -TaskName 'DiscordLite'`.

Activity log: `discordlite.log` in the install folder.

## Honest limits

- **Notifications are held while frozen.** While the renderer is frozen,
  Discord messages and notifications do not arrive until Discord is opened
  again (it wakes automatically on open). This is the price of the
  FreezeWhilePlaying pattern, same as SteamLite.
- **Voice-trim is not a permanent reduction.** Trimming returns inactive
  RAM to Windows; the working set grows back between trims as Discord
  touches its pages again. Private memory does not shrink.
- **Not a third-party Discord client.** DiscordLite never logs in and never
  touches your account, token, or Discord's protocol. It only manages the
  processes of the official Discord app already running on your own PC —
  no selfbot, no unofficial pathway.
- Freezing uses `NtSuspendProcess`; if the watcher is force-killed while
  Discord is frozen, run `Stop-DiscordLite.ps1` (or
  `DiscordLite.ps1 -ResumeAll`) to wake Discord.

## License

MIT — see [LICENSE](LICENSE).
