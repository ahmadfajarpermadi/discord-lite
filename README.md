<div align="center">

# DiscordLite

**A FreezeWhilePlaying resource saver for the official Discord app on Windows.**

Discord's renderer and GPU processes are frozen and trimmed only when it is
genuinely safe — hidden to tray, no voice — then woken instantly when Discord
is opened again. Inspired by KernelOS's SteamLite.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: Windows](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6.svg)](#requirements)
[![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE.svg)](#requirements)
[![No admin required](https://img.shields.io/badge/Admin-Not%20required-brightgreen.svg)](#install)

</div>

---

## Why

The official Discord app can hold over **1 GB** of working set while doing
nothing in the tray. DiscordLite gives that RAM back — measured on a real PC,
not estimated:

<div align="center">

![DiscordLite measured working set before and after](docs/benchmark.svg)

</div>

## Measured results

Tested on a Windows 11 (KernelOS) PC on 23 December 2026.

| Scenario | Before | After | Notes |
| --- | ---: | ---: | --- |
| Idle, no voice, hidden to tray — total working set, 6 processes | 1,122 MB | ~369 MB | renderer 595 MB → 0 MB, gpu-process ~159 MB → 3.4 MB |
| Idle, no voice, hidden to tray — Task Manager grouped figure | 603 MB | 103 MB | grouped figure can differ from the per-process sum |
| Voice active, trim #1 (no suspend) | 853 MB | 40 MB | voice never frozen |
| Voice active, trim #2, ~1 minute later (no suspend) | 446 MB | 44 MB | working set grows back between trims |

### Wake behaviour

- Waking instantly when the Discord window becomes visible was tested
  directly: with the window shown again, the watcher logged the wake within
  seconds, the renderer climbed back from 0 MB, and all 6 Discord processes
  were responding.
- Voice + game (e.g. voice chat while playing FiveM) has **not** been tested
  yet. The watcher is designed to never freeze while voice is detected, but
  that condition still needs proof in real use before it can be claimed.

## Features

- **Freeze only when safe** — renderer + gpu-process frozen only with no
  active voice, the main window hidden, and that state held for ≥ 30 seconds.
- **Instant wake** — window visible, in front, or voice starting wakes
  everything immediately.
- **Voice mode without suspending** — during voice nothing is frozen;
  working sets are trimmed periodically instead.
- **Conservative voice detection** — microphone use (CapabilityAccessManager
  registry) **or** UDP endpoints owned by Discord processes. When in doubt,
  it does not freeze.
- **Single instance, autostart** — a Scheduled Task runs it hidden at every
  logon; re-running the installer never duplicates it.
- **No account access** — never logs in, never touches your token or
  Discord's protocol. Not a third-party client, no selfbot.

## How it works

The watcher (`src/DiscordLite.ps1`) polls every 2 seconds and freezes only
the `renderer` + `gpu-process` processes when **all** conditions hold:

1. No active voice — detected conservatively as described above.
2. Discord's main window is not visible (hidden to tray/minimized), detected
   via `EnumWindows` (class `Chrome_WidgetWin_1`, visible, not iconic,
   larger than 200×200).
3. The hidden state has persisted continuously for ≥ 30 seconds (no
   freeze/wake flapping).

During voice, working sets are trimmed periodically without suspending
(gpu-process every 30 s, renderer+main+utility every 60 s).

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
  RAM to Windows; the working set grows back between trims (40 MB → 446 MB
  within a minute in the test above) as Discord touches its pages again.
  Private memory does not shrink.
- **Not a third-party Discord client.** DiscordLite never logs in and never
  touches your account, token, or Discord's protocol. It only manages the
  processes of the official Discord app already running on your own PC —
  no selfbot, no unofficial pathway.
- Freezing uses `NtSuspendProcess`; if the watcher is force-killed while
  Discord is frozen, run `Stop-DiscordLite.ps1` (or
  `DiscordLite.ps1 -ResumeAll`) to wake Discord.

## License

MIT — see [LICENSE](LICENSE).
