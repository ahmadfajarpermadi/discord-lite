# DiscordLite - pembatas resource Discord pola FreezeWhilePlaying (seperti SteamLite)
# Membekukan proses renderer + gpu Discord HANYA saat benar-benar aman:
#   - tidak ada voice aktif (mikrofon dipakai Discord ATAU ada endpoint UDP milik Discord)
#   - jendela utama Discord TIDAK terlihat (tersembunyi ke tray / minimized),
#     terdeteksi lewat EnumWindows (class Chrome_WidgetWin_1, IsWindowVisible,
#     tidak iconic, ukuran wajar) — BUKAN MainWindowHandle, yang selalu 0 untuk
#     Discord sehingga versi lama mengira jendela selalu tersembunyi dan
#     membekukan Discord yang sedang terbuka (freeze saat dibuka, 23 Des 2026)
#   - keadaan tersembunyi itu bertahan terus >= 30 detik (anti bolak-balik
#     beku/bangun tiap beberapa detik)
# Bila jendela terlihat, di depan, atau voice aktif: bangunkan SEGERA.
# Lebih baik kurang hemat daripada freeze saat dibuka.
# Mode hemat voice (disetujui Permadi 23 Des 2026): saat voice aktif JANGAN
# bekukan proses apa pun (voice menempel di renderer). Sebagai gantinya
# pangkas working set proses Discord berkala (EmptyWorkingSet, tanpa suspend):
# renderer+main tiap 60 detik, gpu-process tiap 30 detik. RAM yang tidak
# aktif dipakai dikembalikan ke Windows; Discord tetap jalan dan voice aman.
# Cara berhenti total: jalankan Stop-DiscordLite.ps1 (membangunkan semua proses).
param([switch]$Once, [switch]$ResumeAll)

$ErrorActionPreference = 'SilentlyContinue'
$LogFile = Join-Path $PSScriptRoot 'discordlite.log'
function Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Add-Content $LogFile }

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class DL {
  [DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h);
  [DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr h);
  [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public struct RECT { public int L,T,R,B; }
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);

  // Jendela utama Discord terlihat di layar? (bukan tray/minimized/overlay)
  public static bool DiscordWindowVisible(int[] pids) {
    bool found = false;
    EnumWindows((h, l) => {
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (Array.IndexOf(pids, (int)pid) < 0) return true;
      if (!IsWindowVisible(h) || IsIconic(h)) return true;
      var c = new System.Text.StringBuilder(256);
      GetClassName(h, c, 256);
      if (c.ToString() != "Chrome_WidgetWin_1") return true;
      RECT r; GetWindowRect(h, out r);
      if ((r.R - r.L) > 200 && (r.B - r.T) > 200) { found = true; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@

function Get-DiscordProcs {
  Get-CimInstance Win32_Process -Filter "Name='Discord.exe'" | ForEach-Object {
    $t = 'main'
    if ($_.CommandLine -match '--type=([a-z-]+)') { $t = $Matches[1] }
    [pscustomobject]@{ Id = [int]$_.ProcessId; Type = $t }
  }
}

function Test-VoiceActive($pids) {
  # 1) Mikrofon sedang dipakai Discord (LastUsedTimeStop = 0 artinya sedang dipakai)
  $mic = Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged' -ErrorAction SilentlyContinue
  foreach ($k in $mic) {
    if ($k.PSChildName -match 'Discord') {
      $v = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
      if ($null -ne $v.LastUsedTimeStop -and $v.LastUsedTimeStop -eq 0) { return $true }
    }
  }
  # 2) Endpoint UDP milik proses Discord (voice/WebRTC). Idle Discord tidak punya UDP.
  $udp = Get-NetUDPEndpoint -ErrorAction SilentlyContinue | Where-Object { $pids -contains $_.OwningProcess }
  if ($udp) { return $true }
  return $false
}

function Set-Frozen($procs, $freeze) {
  foreach ($p in $procs) {
    if ($p.Type -notin @('renderer','gpu-process')) { continue }
    $proc = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
    if (-not $proc) { continue }
    if ($freeze) {
      [DL]::NtSuspendProcess($proc.Handle) | Out-Null
      [DL]::EmptyWorkingSet($proc.Handle) | Out-Null
    } else {
      # Resume berulang: menetralkan suspend count yang mungkin tidak
      # seimbang (mis. instance lama sempat membekukan dua kali).
      # Resume pada proses yang tidak beku tidak berbahaya.
      1..10 | ForEach-Object { [DL]::NtResumeProcess($proc.Handle) | Out-Null }
    }
  }
}

function Get-TotalWS($procs) {
  $sum = 0
  foreach ($p in $procs) {
    $proc = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
    if ($proc) { $sum += $proc.WorkingSet64 }
  }
  [math]::Round($sum / 1MB)
}

function Trim-Procs($procs, $types) {
  foreach ($p in $procs) {
    if ($p.Type -notin $types) { continue }
    $proc = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
    if ($proc) { [DL]::EmptyWorkingSet($proc.Handle) | Out-Null }
  }
}

if ($ResumeAll) {
  Set-Frozen (Get-DiscordProcs) $false
  Log 'ResumeAll: semua proses Discord dibangunkan'
  return
}

# Single-instance: instance kedua langsung keluar agar pengatur tidak dobel
# (autostart Scheduled Task + Start manual bisa balapan). File-lock dipakai
# karena mutex Local\ tidak terlihat antar-sesi (task di sesi desktop,
# peluncuran manual/SSH bisa di sesi lain).
try {
  $script:dlLock = [System.IO.File]::Open((Join-Path $PSScriptRoot 'discordlite.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
} catch {
  Log 'DiscordLite sudah jalan, instance kedua keluar'
  return
}

$frozen = $false
$frozenPids = @()
$hiddenSince = $null
$inVoiceMode = $false
$lastVoiceTrim = $null
$lastGpuTrim = $null
Log "DiscordLite mulai (PID $PID)"
while ($true) {
  $procs = @(Get-DiscordProcs)
  if ($procs.Count -eq 0) { $frozen = $false; $hiddenSince = $null; $inVoiceMode = $false; Start-Sleep 2; if ($Once) { break }; continue }
  $pids = [int[]]$procs.Id
  $voice = Test-VoiceActive $pids

  $fgPid = 0
  [DL]::GetWindowThreadProcessId([DL]::GetForegroundWindow(), [ref]$fgPid) | Out-Null
  $discordFront = $pids -contains [int]$fgPid

  # Jendela utama terlihat = jangan pernah bekukan, bangunkan segera.
  $visible = [DL]::DiscordWindowVisible($pids)

  if ($visible -or $discordFront -or $voice) {
    $hiddenSince = $null
  } elseif ($null -eq $hiddenSince) {
    $hiddenSince = Get-Date
  }
  $hiddenLongEnough = ($null -ne $hiddenSince) -and (((Get-Date) - $hiddenSince).TotalSeconds -ge 30)

  $shouldFreeze = (-not $voice) -and (-not $discordFront) -and (-not $visible) -and $hiddenLongEnough

  # Proses Discord berganti (restart) saat beku: bangunkan semua, mulai bersih.
  if ($frozen -and (@(Compare-Object $frozenPids $pids).Count -gt 0)) {
    Set-Frozen $procs $false
    $frozen = $false
    $hiddenSince = $null
    Log 'BANGUN renderer+gpu (proses Discord berganti)'
  }

  if ($shouldFreeze -and -not $frozen) {
    Set-Frozen $procs $true
    $frozen = $true
    $frozenPids = $pids
    Log "BEKU renderer+gpu (visible=$visible front=$discordFront voice=$voice)"
  } elseif (-not $shouldFreeze -and $frozen -and ($visible -or $discordFront -or $voice)) {
    Set-Frozen $procs $false
    $frozen = $false
    Log "BANGUN renderer+gpu (visible=$visible front=$discordFront voice=$voice)"
  } elseif ($frozen) {
    # tetap pangkas working set berkala selama beku
    foreach ($p in $procs) {
      if ($p.Type -in @('renderer','gpu-process')) {
        $proc = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
        if ($proc) { [DL]::EmptyWorkingSet($proc.Handle) | Out-Null }
      }
    }
  }

  # Mode hemat voice: trim berkala tanpa suspend apa pun.
  if ($voice) {
    if (-not $inVoiceMode) {
      $inVoiceMode = $true
      $lastVoiceTrim = $null
      $lastGpuTrim = $null
      Log "VOICE-TRIM mulai (voice terdeteksi, total WS $(Get-TotalWS $procs) MB, tanpa suspend)"
    }
    $now = Get-Date
    if ($null -eq $lastGpuTrim -or ($now - $lastGpuTrim).TotalSeconds -ge 30) {
      Trim-Procs $procs @('gpu-process')
      $lastGpuTrim = $now
    }
    if ($null -eq $lastVoiceTrim -or ($now - $lastVoiceTrim).TotalSeconds -ge 60) {
      $before = Get-TotalWS $procs
      Trim-Procs $procs @('renderer','main','utility')
      Start-Sleep -Milliseconds 500
      Log "VOICE-TRIM pangkas renderer+main+utility (total WS $before -> $(Get-TotalWS $procs) MB)"
      $lastVoiceTrim = $now
    }
  } elseif ($inVoiceMode) {
    $inVoiceMode = $false
    Log "VOICE-TRIM selesai (voice berakhir, total WS $(Get-TotalWS $procs) MB)"
  }

  if ($Once) { break }
  Start-Sleep 2
}
