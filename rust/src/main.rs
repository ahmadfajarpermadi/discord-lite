#![cfg_attr(windows, windows_subsystem = "windows")]

//! DiscordLite native watcher — Rust port of `src/DiscordLite.ps1`.
//! Logic is identical to the tested PowerShell version; see lib.rs for the
//! pure decision state machine and its tests.

#[cfg(not(windows))]
fn main() {
    eprintln!("DiscordLite only runs on Windows.");
}

#[cfg(windows)]
fn main() {
    win::run();
}

#[cfg(windows)]
mod win {
    use discordlite::{Action, Governor, ProcKind, Signals, VoiceEvent, VoiceTrim, POLL};
    use std::ffi::c_void;
    use std::fs::OpenOptions;
    use std::io::Write;
    use std::path::PathBuf;
    use std::time::Instant;

    use windows::core::{BOOL, PCWSTR};
    use windows::Win32::Foundation::{CloseHandle, HANDLE, HWND, LPARAM};
    use windows::Win32::NetworkManagement::IpHelper::{
        GetExtendedUdpTable, UDP_TABLE_OWNER_PID,
    };
    use windows::Win32::System::Diagnostics::Debug::ReadProcessMemory;
    use windows::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W,
        TH32CS_SNAPPROCESS,
    };
    use windows::Win32::System::ProcessStatus::{GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS};
    use windows::Win32::System::Registry::{
        RegCloseKey, RegEnumKeyExW, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER,
        KEY_READ, REG_VALUE_TYPE,
    };
    use windows::Win32::System::SystemInformation::GetLocalTime;
    use windows::Win32::System::Threading::{OpenProcess, PROCESS_ACCESS_RIGHTS};
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GetClassNameW, GetForegroundWindow, GetWindowRect,
        GetWindowThreadProcessId, IsIconic, IsWindowVisible,
    };
    use windows::Win32::Foundation::RECT;

    #[link(name = "ntdll")]
    extern "system" {
        fn NtSuspendProcess(handle: HANDLE) -> i32;
        fn NtResumeProcess(handle: HANDLE) -> i32;
        fn NtQueryInformationProcess(
            handle: HANDLE,
            class: u32,
            info: *mut c_void,
            len: u32,
            ret_len: *mut u32,
        ) -> i32;
    }
    #[link(name = "psapi")]
    extern "system" {
        fn EmptyWorkingSet(handle: HANDLE) -> BOOL;
    }

    // PROCESS_SUSPEND_RESUME | PROCESS_QUERY_INFORMATION | PROCESS_VM_READ
    // | PROCESS_SET_QUOTA (for EmptyWorkingSet)
    const ACCESS: PROCESS_ACCESS_RIGHTS =
        PROCESS_ACCESS_RIGHTS(0x0800 | 0x0400 | 0x0010 | 0x0100);

    fn exe_dir() -> PathBuf {
        std::env::current_exe()
            .ok()
            .and_then(|p| p.parent().map(|d| d.to_path_buf()))
            .unwrap_or_else(|| PathBuf::from("."))
    }

    fn log(msg: &str) {
        let t = unsafe { GetLocalTime() };
        let line = format!(
            "{:04}-{:02}-{:02} {:02}:{:02}:{:02} {}\n",
            t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, msg
        );
        if let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .open(exe_dir().join("discordlite.log"))
        {
            let _ = f.write_all(line.as_bytes());
        }
    }

    struct Proc {
        pid: u32,
        kind: ProcKind,
    }

    struct Handle(HANDLE);
    impl Drop for Handle {
        fn drop(&mut self) {
            unsafe {
                let _ = CloseHandle(self.0);
            }
        }
    }

    fn open(pid: u32) -> Option<Handle> {
        unsafe { OpenProcess(ACCESS, false, pid).ok().map(Handle) }
    }

    /// Remote command line via PEB (x64 offsets), like Win32_Process
    /// CommandLine in the PS version. None on any failure.
    fn command_line(h: HANDLE) -> Option<String> {
        #[repr(C)]
        struct BasicInfo {
            exit_status: i32,
            _pad: u32,
            peb: usize,
            affinity: usize,
            base_priority: i32,
            _pad2: u32,
            unique_pid: usize,
            inherited_pid: usize,
        }
        let mut info = BasicInfo {
            exit_status: 0,
            _pad: 0,
            peb: 0,
            affinity: 0,
            base_priority: 0,
            _pad2: 0,
            unique_pid: 0,
            inherited_pid: 0,
        };
        let status = unsafe {
            NtQueryInformationProcess(
                h,
                0, // ProcessBasicInformation
                &mut info as *mut _ as *mut c_void,
                std::mem::size_of::<BasicInfo>() as u32,
                std::ptr::null_mut(),
            )
        };
        if status != 0 || info.peb == 0 {
            return None;
        }
        let read_ptr = |addr: usize| -> Option<usize> {
            let mut v: usize = 0;
            let ok = unsafe {
                ReadProcessMemory(
                    h,
                    addr as *const c_void,
                    &mut v as *mut _ as *mut c_void,
                    8,
                    None,
                )
            };
            ok.ok().map(|_| v)
        };
        let params = read_ptr(info.peb + 0x20)?; // PEB.ProcessParameters
        if params == 0 {
            return None;
        }
        // RTL_USER_PROCESS_PARAMETERS.CommandLine at +0x70 (UNICODE_STRING)
        let mut len: u16 = 0;
        unsafe {
            ReadProcessMemory(
                h,
                (params + 0x70) as *const c_void,
                &mut len as *mut _ as *mut c_void,
                2,
                None,
            )
            .ok()?;
        }
        let buf = read_ptr(params + 0x78)?;
        if buf == 0 || len == 0 || len > 32768 {
            return None;
        }
        let mut units = vec![0u16; (len / 2) as usize];
        unsafe {
            ReadProcessMemory(
                h,
                buf as *const c_void,
                units.as_mut_ptr() as *mut c_void,
                len as usize,
                None,
            )
            .ok()?;
        }
        Some(String::from_utf16_lossy(&units))
    }

    fn discord_procs() -> Vec<Proc> {
        let mut out = Vec::new();
        unsafe {
            let snap = match CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) {
                Ok(s) => s,
                Err(_) => return out,
            };
            let _guard = Handle(snap);
            let mut entry = PROCESSENTRY32W {
                dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32,
                ..Default::default()
            };
            if Process32FirstW(snap, &mut entry).is_err() {
                return out;
            }
            loop {
                let name = String::from_utf16_lossy(
                    &entry.szExeFile[..entry
                        .szExeFile
                        .iter()
                        .position(|&c| c == 0)
                        .unwrap_or(entry.szExeFile.len())],
                );
                if name.eq_ignore_ascii_case("Discord.exe") {
                    let pid = entry.th32ProcessID;
                    let kind = open(pid)
                        .and_then(|h| command_line(h.0))
                        .map(|c| ProcKind::from_command_line(&c))
                        .unwrap_or(ProcKind::Main);
                    out.push(Proc { pid, kind });
                }
                if Process32NextW(snap, &mut entry).is_err() {
                    break;
                }
            }
        }
        out
    }

    fn mic_in_use_by_discord() -> bool {
        // HKCU\...\CapabilityAccessManager\ConsentStore\microphone\NonPackaged
        // Subkey named *Discord* with LastUsedTimeStop == 0 => mic in use.
        let path: Vec<u16> =
            "Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\microphone\\NonPackaged"
                .encode_utf16()
                .chain([0])
                .collect();
        unsafe {
            let mut key = HKEY::default();
            if RegOpenKeyExW(HKEY_CURRENT_USER, PCWSTR(path.as_ptr()), None, KEY_READ, &mut key)
                .is_err()
            {
                return false;
            }
            let mut found = false;
            let mut idx = 0u32;
            loop {
                let mut name = [0u16; 512];
                let mut name_len = name.len() as u32;
                if RegEnumKeyExW(
                    key,
                    idx,
                    Some(windows::core::PWSTR(name.as_mut_ptr())),
                    &mut name_len,
                    None,
                    None,
                    None,
                    None,
                )
                .is_err()
                {
                    break;
                }
                idx += 1;
                let sub = String::from_utf16_lossy(&name[..name_len as usize]);
                if !sub.contains("Discord") {
                    continue;
                }
                let mut subkey = HKEY::default();
                let sub_w: Vec<u16> = sub.encode_utf16().chain([0]).collect();
                if RegOpenKeyExW(key, PCWSTR(sub_w.as_ptr()), None, KEY_READ, &mut subkey)
                    .is_err()
                {
                    continue;
                }
                let val_name: Vec<u16> =
                    "LastUsedTimeStop".encode_utf16().chain([0]).collect();
                let mut ty = REG_VALUE_TYPE::default();
                let mut data = [0u8; 8];
                let mut data_len = 8u32;
                let r = RegQueryValueExW(
                    subkey,
                    PCWSTR(val_name.as_ptr()),
                    None,
                    Some(&mut ty),
                    Some(data.as_mut_ptr()),
                    Some(&mut data_len),
                );
                let _ = RegCloseKey(subkey);
                if r.is_ok() && u64::from_le_bytes(data) == 0 {
                    found = true;
                    break;
                }
            }
            let _ = RegCloseKey(key);
            found
        }
    }

    fn discord_has_udp(pids: &[u32]) -> bool {
        unsafe {
            let mut size: u32 = 0;
            // AF_INET = 2; first call sizes the buffer.
            GetExtendedUdpTable(None, &mut size, false, 2, UDP_TABLE_OWNER_PID, 0);
            if size == 0 {
                return false;
            }
            let mut buf = vec![0u8; size as usize];
            let r = GetExtendedUdpTable(
                Some(buf.as_mut_ptr() as *mut c_void),
                &mut size,
                false,
                2,
                UDP_TABLE_OWNER_PID,
                0,
            );
            if r != 0 {
                return false;
            }
            let count = u32::from_le_bytes(buf[0..4].try_into().unwrap()) as usize;
            // MIB_UDPROW_OWNER_PID: localAddr, localPort, owningPid (3 x u32)
            for i in 0..count {
                let off = 4 + i * 12 + 8;
                if off + 4 > buf.len() {
                    break;
                }
                let pid = u32::from_le_bytes(buf[off..off + 4].try_into().unwrap());
                if pids.contains(&pid) {
                    return true;
                }
            }
            false
        }
    }

    fn voice_active(pids: &[u32]) -> bool {
        mic_in_use_by_discord() || discord_has_udp(pids)
    }

    struct WinCtx {
        pids: Vec<u32>,
        found: bool,
    }

    unsafe extern "system" fn enum_cb(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let ctx = &mut *(lparam.0 as *mut WinCtx);
        let mut pid: u32 = 0;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        if !ctx.pids.contains(&pid) {
            return BOOL(1);
        }
        if !IsWindowVisible(hwnd).as_bool() || IsIconic(hwnd).as_bool() {
            return BOOL(1);
        }
        let mut class = [0u16; 256];
        let n = GetClassNameW(hwnd, &mut class);
        if n <= 0 || String::from_utf16_lossy(&class[..n as usize]) != "Chrome_WidgetWin_1" {
            return BOOL(1);
        }
        let mut rect = RECT::default();
        if GetWindowRect(hwnd, &mut rect).is_ok()
            && (rect.right - rect.left) > 200
            && (rect.bottom - rect.top) > 200
        {
            ctx.found = true;
            return BOOL(0);
        }
        BOOL(1)
    }

    fn window_visible(pids: &[u32]) -> bool {
        let mut ctx = WinCtx {
            pids: pids.to_vec(),
            found: false,
        };
        unsafe {
            let _ = EnumWindows(Some(enum_cb), LPARAM(&mut ctx as *mut _ as isize));
        }
        ctx.found
    }

    fn foreground_is_discord(pids: &[u32]) -> bool {
        unsafe {
            let mut pid: u32 = 0;
            GetWindowThreadProcessId(GetForegroundWindow(), Some(&mut pid));
            pids.contains(&pid)
        }
    }

    fn set_frozen(procs: &[Proc], freeze: bool) {
        for p in procs.iter().filter(|p| p.kind.freezable()) {
            if let Some(h) = open(p.pid) {
                unsafe {
                    if freeze {
                        NtSuspendProcess(h.0);
                        let _ = EmptyWorkingSet(h.0);
                    } else {
                        // Resume repeatedly: neutralize a possibly
                        // unbalanced suspend count. Harmless if not frozen.
                        for _ in 0..10 {
                            NtResumeProcess(h.0);
                        }
                    }
                }
            }
        }
    }

    fn trim(procs: &[Proc], kinds: &[ProcKind]) {
        for p in procs.iter().filter(|p| kinds.contains(&p.kind)) {
            if let Some(h) = open(p.pid) {
                unsafe {
                    let _ = EmptyWorkingSet(h.0);
                }
            }
        }
    }

    fn total_ws_mb(procs: &[Proc]) -> u64 {
        let mut sum: usize = 0;
        for p in procs {
            if let Some(h) = open(p.pid) {
                let mut counters = PROCESS_MEMORY_COUNTERS {
                    cb: std::mem::size_of::<PROCESS_MEMORY_COUNTERS>() as u32,
                    ..Default::default()
                };
                let ok = unsafe {
                    GetProcessMemoryInfo(h.0, &mut counters, counters.cb).is_ok()
                };
                if ok {
                    sum += counters.WorkingSetSize;
                }
            }
        }
        (sum / (1024 * 1024)) as u64
    }

    pub fn run() {
        let args: Vec<String> = std::env::args().skip(1).collect();
        let once = args.iter().any(|a| a == "--once" || a == "-Once");
        if args.iter().any(|a| a == "--resume-all" || a == "-ResumeAll") {
            set_frozen(&discord_procs(), false);
            log("ResumeAll: semua proses Discord dibangunkan");
            return;
        }

        // Single instance via held file lock (visible across sessions,
        // unlike a Local\ mutex) — same mechanism as the PS version.
        let lock_file = match OpenOptions::new()
            .create(true)
            .write(true)
            .open(exe_dir().join("discordlite.lock"))
        {
            Ok(f) => f,
            Err(_) => return,
        };
        if lock_file.try_lock().is_err() {
            log("DiscordLite sudah jalan, instance kedua keluar");
            return;
        }

        let mut gov = Governor::new();
        let mut voice_trim = VoiceTrim::new();
        let mut frozen_pids: Vec<u32> = Vec::new();
        let mut last = Instant::now();
        log(&format!("DiscordLite mulai (PID {})", std::process::id()));

        loop {
            let elapsed = last.elapsed();
            last = Instant::now();
            let procs = discord_procs();
            if procs.is_empty() {
                gov.reset();
                voice_trim.reset();
                if once {
                    break;
                }
                std::thread::sleep(POLL);
                continue;
            }
            let pids: Vec<u32> = procs.iter().map(|p| p.pid).collect();
            let voice = voice_active(&pids);
            let front = foreground_is_discord(&pids);
            let visible = window_visible(&pids);
            let sig = Signals {
                visible,
                front,
                voice,
            };

            // Discord restarted under a frozen state: wake all, start clean.
            if gov.frozen {
                let mut a = frozen_pids.clone();
                let mut b = pids.clone();
                a.sort_unstable();
                b.sort_unstable();
                if a != b {
                    if gov.on_process_set_changed() == Action::Wake {
                        set_frozen(&procs, false);
                        log("BANGUN renderer+gpu (proses Discord berganti)");
                    }
                }
            }

            match gov.step(sig, elapsed) {
                Action::Freeze => {
                    set_frozen(&procs, true);
                    frozen_pids = pids.clone();
                    log(&format!(
                        "BEKU renderer+gpu (visible={visible} front={front} voice={voice})"
                    ));
                }
                Action::Wake => {
                    set_frozen(&procs, false);
                    log(&format!(
                        "BANGUN renderer+gpu (visible={visible} front={front} voice={voice})"
                    ));
                }
                Action::StayFrozenTrim => {
                    trim(&procs, &[ProcKind::Renderer, ProcKind::Gpu]);
                }
                Action::Nothing => {}
            }

            // Voice mode: periodic trim, never suspend.
            let (event, trim_gpu, trim_rest) = voice_trim.step(voice, elapsed);
            match event {
                VoiceEvent::Started => log(&format!(
                    "VOICE-TRIM mulai (voice terdeteksi, total WS {} MB, tanpa suspend)",
                    total_ws_mb(&procs)
                )),
                VoiceEvent::Ended => log(&format!(
                    "VOICE-TRIM selesai (voice berakhir, total WS {} MB)",
                    total_ws_mb(&procs)
                )),
                VoiceEvent::None => {}
            }
            if voice && trim_gpu {
                trim(&procs, &[ProcKind::Gpu]);
            }
            if voice && trim_rest {
                let before = total_ws_mb(&procs);
                trim(
                    &procs,
                    &[ProcKind::Renderer, ProcKind::Main, ProcKind::Utility],
                );
                std::thread::sleep(std::time::Duration::from_millis(500));
                log(&format!(
                    "VOICE-TRIM pangkas renderer+main+utility (total WS {before} -> {} MB)",
                    total_ws_mb(&procs)
                ));
            }

            if once {
                break;
            }
            std::thread::sleep(POLL);
        }
    }
}
