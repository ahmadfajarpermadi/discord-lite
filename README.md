# DiscordLite

Pengatur hemat resource untuk aplikasi Discord resmi di Windows, dengan pola
**FreezeWhilePlaying** seperti SteamLite-nya KernelOS: proses renderer + GPU
Discord dibekukan dan working set-nya dipangkas hanya saat benar-benar aman,
lalu dibangunkan seketika saat Discord dibuka lagi.

A resource saver for the official Discord app on Windows, using a
**FreezeWhilePlaying** pattern like KernelOS's SteamLite: Discord's renderer
and GPU processes are frozen and their working sets trimmed only when it is
genuinely safe, then woken instantly when Discord is opened again.

## Hasil ukur / Measured results

Diuji di PC Windows 11 (KernelOS), Discord idle tanpa voice, jendela
tersembunyi ke tray / Tested on a Windows 11 (KernelOS) PC, Discord idle
without voice, window hidden to tray:

- Total working set 6 proses Discord: **1.122 MB → ±369 MB**
  (renderer 595 MB → 0 MB, gpu-process ±159 MB → 3,4 MB).
- Mode voice (trim tanpa suspend): pangkas berkala **853 MB → 40 MB**,
  lalu naik lagi di antara pangkasan (lihat Batas jujur).

Angka Task Manager grup Discord bisa berbeda dari jumlah per proses.
Task Manager's grouped Discord figure can differ from the per-process sum.

## Cara kerja / How it works

Pengatur (`src/DiscordLite.ps1`) memantau tiap 2 detik dan hanya membekukan
proses `renderer` + `gpu-process` bila **semua** syarat terpenuhi:

The watcher (`src/DiscordLite.ps1`) polls every 2 seconds and freezes only
the `renderer` + `gpu-process` processes when **all** conditions hold:

1. Tidak ada voice aktif — terdeteksi konservatif dari mikrofon yang sedang
   dipakai Discord (registry CapabilityAccessManager) **atau** endpoint UDP
   milik proses Discord (voice/WebRTC). Bila ragu, tidak membekukan.
   No active voice — detected conservatively from Discord's microphone use
   (CapabilityAccessManager registry) **or** UDP endpoints owned by Discord
   processes (voice/WebRTC). When in doubt, it does not freeze.
2. Jendela utama Discord tidak terlihat (tersembunyi ke tray/minimized),
   terdeteksi lewat `EnumWindows` (class `Chrome_WidgetWin_1`, visible,
   tidak iconic, ukuran > 200×200).
   Discord's main window is not visible (hidden to tray/minimized), detected
   via `EnumWindows` (class `Chrome_WidgetWin_1`, visible, not iconic,
   larger than 200×200).
3. Keadaan tersembunyi itu bertahan terus ≥ 30 detik (anti bolak-balik
   beku/bangun).
   The hidden state has persisted continuously for ≥ 30 seconds (no
   freeze/wake flapping).

Jendela terlihat, di depan, atau voice mulai → semua proses dibangunkan
segera. Selama voice aktif tidak ada proses yang dibekukan; sebagai
gantinya working set dipangkas berkala tanpa suspend (gpu-process tiap
30 detik, renderer+main+utility tiap 60 detik).

Window visible, in front, or voice starting → everything wakes immediately.
During voice nothing is frozen; instead working sets are trimmed
periodically without suspending (gpu-process every 30 s,
renderer+main+utility every 60 s).

## Syarat / Requirements

- Windows 10/11 dengan aplikasi Discord resmi terpasang.
  Windows 10/11 with the official Discord app installed.
- PowerShell 5.1 (bawaan Windows). Tidak perlu hak Administrator.
  PowerShell 5.1 (built into Windows). No Administrator rights needed.

## Pasang / Install

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

Skrip install menyalin berkas ke `%USERPROFILE%\DiscordLite\` dan
mendaftarkan Scheduled Task `DiscordLite` yang jalan otomatis tiap logon
(delay 15 detik, jendela tersembunyi, satu instance). Aman dijalankan
ulang: berkas ditimpa dan task didaftarkan ulang, tidak dobel.
Gunakan `-WhatIf` untuk melihat rencana tanpa mengubah apa pun.

The install script copies files to `%USERPROFILE%\DiscordLite\` and
registers a `DiscordLite` Scheduled Task that runs at every logon (15 s
delay, hidden window, single instance). Safe to re-run: files are
overwritten and the task re-registered, never duplicated.
Use `-WhatIf` to preview without changing anything.

Tanpa install, jalankan manual / Or run manually without installing:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\DiscordLite.ps1
```

## Matikan / Stop & uninstall

```powershell
# Berhenti sesi ini saja (autostart tetap aktif) / Stop this session only
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\DiscordLite\Stop-DiscordLite.ps1"

# Copot total: bangunkan Discord, hapus task + berkas / Full uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
```

Stop selalu membangunkan semua proses Discord lebih dulu, jadi Discord
kembali normal. Nonaktifkan autostart saja:
`Disable-ScheduledTask -TaskName 'DiscordLite'`.

Stopping always wakes every Discord process first, so Discord returns to
normal. To disable autostart only:
`Disable-ScheduledTask -TaskName 'DiscordLite'`.

Log aktivitas ada di `discordlite.log` di folder pemasangan.
Activity log: `discordlite.log` in the install folder.

## Batas jujur / Honest limits

- **Notifikasi tertahan saat beku.** Selama renderer beku, pesan dan
  notifikasi Discord tidak masuk sampai Discord dibuka lagi (dibangunkan
  otomatis saat dibuka). Ini harga pola FreezeWhilePlaying, sama seperti
  SteamLite.
  **Notifications are held while frozen.** While the renderer is frozen,
  Discord messages and notifications do not arrive until Discord is opened
  again (it wakes automatically on open). This is the price of the
  FreezeWhilePlaying pattern, same as SteamLite.
- **Voice-trim bukan pengurangan permanen.** Trim mengembalikan RAM tak
  aktif ke Windows; working set naik lagi di antara pangkasan karena
  Discord menyentuh kembali halamannya. Private memory tidak berkurang.
  **Voice-trim is not a permanent reduction.** Trimming returns inactive
  RAM to Windows; the working set grows back between trims as Discord
  touches its pages again. Private memory does not shrink.
- **Bukan klien Discord pihak ketiga.** DiscordLite tidak login, tidak
  menyentuh akun, token, atau protokol Discord. Ia hanya mengatur proses
  aplikasi Discord resmi yang sudah jalan di PC sendiri — tidak ada
  selfbot dan tidak ada jalur tidak resmi.
  **Not a third-party Discord client.** DiscordLite never logs in and never
  touches your account, token, or Discord's protocol. It only manages the
  processes of the official Discord app already running on your own PC —
  no selfbot, no unofficial pathway.
- Membekukan proses memakai `NtSuspendProcess`; bila pengatur dimatikan
  paksa saat Discord beku, jalankan `Stop-DiscordLite.ps1` (atau
  `DiscordLite.ps1 -ResumeAll`) untuk membangunkan Discord.
  Freezing uses `NtSuspendProcess`; if the watcher is force-killed while
  Discord is frozen, run `Stop-DiscordLite.ps1` (or
  `DiscordLite.ps1 -ResumeAll`) to wake Discord.

## Lisensi / License

MIT — lihat [LICENSE](LICENSE).
