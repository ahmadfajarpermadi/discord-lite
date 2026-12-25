# DiscordLite (Rust)

Native port of `../src/DiscordLite.ps1`, logic 1:1. The pure decision
state machine is in `src/lib.rs` (unit-tested on any platform); the
Windows watcher is in `src/main.rs`.

Status: v2.0.0, **live-tested on a real Windows 11 (KernelOS) PC on
25 December 2026** — visible window never frozen, voice never frozen with
periodic trim (e.g. 800 MB → 71 MB total working set), tray without voice
frozen after the 30 s dwell and woken on reopen, watcher itself 3.7–6.1 MB.
Voice + game (e.g. FiveM) is not yet tested. The PowerShell version remains
installed as fallback/legacy.

## Build

```sh
cargo test --lib
cargo build --release --target x86_64-pc-windows-gnu
cp target/x86_64-pc-windows-gnu/release/DiscordLite.exe ../src/
```

Needs a mingw-w64 linker for the Windows GNU target
(`gcc-mingw-w64-x86-64` on Debian/Ubuntu, or llvm-mingw). With llvm-mingw,
point cargo at its clang and drop `-lgcc` / map `-lgcc_eh` to
`-l:libunwind.a`, since clang ships no libgcc:

```sh
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-clang
```

Static CRT is set in `.cargo/config.toml`; the resulting exe imports only
Windows system DLLs (kernel32, user32, advapi32, iphlpapi, psapi, ntdll,
UCRT api-ms).

## Run

`DiscordLite.exe` (watcher), `DiscordLite.exe --resume-all` (wake all
Discord processes), `DiscordLite.exe --once` (single poll, for testing).
Log and single-instance lock live beside the exe, same as the PS version.
