//! Pure state logic for DiscordLite, ported 1:1 from the tested
//! PowerShell watcher (`src/DiscordLite.ps1`). Kept free of Windows APIs
//! so the freeze/wake decisions are unit-testable on any platform.

use std::time::Duration;

/// How long the main window must stay continuously hidden before freezing.
pub const HIDDEN_DWELL: Duration = Duration::from_secs(30);
/// Poll interval of the watcher loop.
pub const POLL: Duration = Duration::from_secs(2);
/// GPU working-set trim interval during voice.
pub const GPU_TRIM_EVERY: Duration = Duration::from_secs(30);
/// Renderer/main/utility working-set trim interval during voice.
pub const VOICE_TRIM_EVERY: Duration = Duration::from_secs(60);

/// Electron child-process kind, parsed from `--type=<kind>` in the command
/// line. No `--type=` means the main process, exactly like the PS version.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProcKind {
    Main,
    Renderer,
    Gpu,
    Utility,
    Other(String),
}

impl ProcKind {
    pub fn from_command_line(cmdline: &str) -> Self {
        match parse_type_arg(cmdline) {
            None => ProcKind::Main,
            Some("renderer") => ProcKind::Renderer,
            Some("gpu-process") => ProcKind::Gpu,
            Some("utility") => ProcKind::Utility,
            Some(other) => ProcKind::Other(other.to_string()),
        }
    }

    /// Only renderer + GPU are ever suspended.
    pub fn freezable(&self) -> bool {
        matches!(self, ProcKind::Renderer | ProcKind::Gpu)
    }
}

fn parse_type_arg(cmdline: &str) -> Option<&str> {
    // PS original: --type=([a-z-]+)
    let start = cmdline.find("--type=")? + "--type=".len();
    let rest = &cmdline[start..];
    let end = rest
        .find(|c: char| !(c.is_ascii_lowercase() || c == '-'))
        .unwrap_or(rest.len());
    if end == 0 {
        None
    } else {
        Some(&rest[..end])
    }
}

/// Signals sampled each poll.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Signals {
    pub visible: bool,
    pub front: bool,
    pub voice: bool,
}

impl Signals {
    /// Anything that must wake Discord immediately and block freezing.
    pub fn awake_required(&self) -> bool {
        self.visible || self.front || self.voice
    }
}

/// What the watcher should do this poll.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Freeze,
    Wake,
    /// Stay frozen; keep trimming working sets periodically.
    StayFrozenTrim,
    Nothing,
}

/// Freeze decision state, mirroring the PS loop variables
/// (`$frozen`, `$hiddenSince`).
#[derive(Debug, Default)]
pub struct Governor {
    pub frozen: bool,
    hidden_for: Option<Duration>,
}

impl Governor {
    pub fn new() -> Self {
        Self::default()
    }

    /// Advance one poll. `elapsed` is time since the previous poll.
    pub fn step(&mut self, sig: Signals, elapsed: Duration) -> Action {
        if sig.awake_required() {
            self.hidden_for = None;
        } else {
            self.hidden_for = Some(match self.hidden_for {
                None => Duration::ZERO,
                Some(d) => d + elapsed,
            });
        }
        let hidden_long_enough = self.hidden_for.map(|d| d >= HIDDEN_DWELL).unwrap_or(false);
        let should_freeze = !sig.voice && !sig.front && !sig.visible && hidden_long_enough;

        if should_freeze && !self.frozen {
            self.frozen = true;
            Action::Freeze
        } else if !should_freeze && self.frozen && sig.awake_required() {
            self.frozen = false;
            Action::Wake
        } else if self.frozen {
            Action::StayFrozenTrim
        } else {
            Action::Nothing
        }
    }

    /// Discord process set changed under a frozen state: wake everything
    /// and start clean (PS: Compare-Object $frozenPids $pids).
    pub fn on_process_set_changed(&mut self) -> Action {
        self.hidden_for = None;
        if self.frozen {
            self.frozen = false;
            Action::Wake
        } else {
            Action::Nothing
        }
    }

    pub fn reset(&mut self) {
        self.frozen = false;
        self.hidden_for = None;
    }
}

/// Voice-trim scheduling, mirroring `$inVoiceMode/$lastVoiceTrim/$lastGpuTrim`.
#[derive(Debug, Default)]
pub struct VoiceTrim {
    pub active: bool,
    since_gpu_trim: Option<Duration>,
    since_voice_trim: Option<Duration>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VoiceEvent {
    Started,
    Ended,
    None,
}

impl VoiceTrim {
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns (event, trim_gpu_now, trim_rest_now).
    pub fn step(&mut self, voice: bool, elapsed: Duration) -> (VoiceEvent, bool, bool) {
        if !voice {
            if self.active {
                self.active = false;
                return (VoiceEvent::Ended, false, false);
            }
            return (VoiceEvent::None, false, false);
        }
        let event = if self.active {
            VoiceEvent::None
        } else {
            self.active = true;
            self.since_gpu_trim = None;
            self.since_voice_trim = None;
            VoiceEvent::Started
        };
        let gpu = due(&mut self.since_gpu_trim, elapsed, GPU_TRIM_EVERY);
        let rest = due(&mut self.since_voice_trim, elapsed, VOICE_TRIM_EVERY);
        (event, gpu, rest)
    }

    pub fn reset(&mut self) {
        self.active = false;
        self.since_gpu_trim = None;
        self.since_voice_trim = None;
    }
}

fn due(slot: &mut Option<Duration>, elapsed: Duration, every: Duration) -> bool {
    match slot {
        None => {
            *slot = Some(Duration::ZERO);
            true
        }
        Some(d) => {
            *d += elapsed;
            if *d >= every {
                *slot = Some(Duration::ZERO);
                true
            } else {
                false
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HIDDEN: Signals = Signals { visible: false, front: false, voice: false };
    const VISIBLE: Signals = Signals { visible: true, front: false, voice: false };
    const VOICE: Signals = Signals { visible: false, front: false, voice: true };
    const FRONT: Signals = Signals { visible: false, front: true, voice: false };

    fn run(g: &mut Governor, sig: Signals, secs: u64) -> Action {
        let mut last = Action::Nothing;
        for _ in 0..secs / 2 {
            last = g.step(sig, POLL);
        }
        last
    }

    #[test]
    fn kind_parsing_matches_ps() {
        assert_eq!(ProcKind::from_command_line("\"Discord.exe\""), ProcKind::Main);
        assert_eq!(
            ProcKind::from_command_line("Discord.exe --type=renderer --x"),
            ProcKind::Renderer
        );
        assert_eq!(
            ProcKind::from_command_line("Discord.exe --type=gpu-process"),
            ProcKind::Gpu
        );
        assert_eq!(
            ProcKind::from_command_line("Discord.exe --type=utility"),
            ProcKind::Utility
        );
        assert!(ProcKind::Renderer.freezable() && ProcKind::Gpu.freezable());
        assert!(!ProcKind::Main.freezable() && !ProcKind::Utility.freezable());
    }

    #[test]
    fn freezes_only_after_30s_hidden() {
        let mut g = Governor::new();
        assert_eq!(run(&mut g, HIDDEN, 30), Action::Nothing);
        assert_eq!(g.step(HIDDEN, POLL), Action::Freeze);
        assert_eq!(g.step(HIDDEN, POLL), Action::StayFrozenTrim);
    }

    #[test]
    fn visible_wakes_immediately() {
        let mut g = Governor::new();
        run(&mut g, HIDDEN, 40);
        assert!(g.frozen);
        assert_eq!(g.step(VISIBLE, POLL), Action::Wake);
        assert!(!g.frozen);
    }

    #[test]
    fn voice_never_freezes_and_wakes() {
        let mut g = Governor::new();
        assert_eq!(run(&mut g, VOICE, 120), Action::Nothing);
        run(&mut g, HIDDEN, 40);
        assert!(g.frozen);
        assert_eq!(g.step(VOICE, POLL), Action::Wake);
    }

    #[test]
    fn front_blocks_freeze() {
        let mut g = Governor::new();
        assert_eq!(run(&mut g, FRONT, 120), Action::Nothing);
    }

    #[test]
    fn brief_show_resets_dwell() {
        let mut g = Governor::new();
        run(&mut g, HIDDEN, 28);
        g.step(VISIBLE, POLL);
        assert_eq!(run(&mut g, HIDDEN, 30), Action::Nothing);
        assert_eq!(g.step(HIDDEN, POLL), Action::Freeze);
    }

    #[test]
    fn process_set_change_wakes() {
        let mut g = Governor::new();
        run(&mut g, HIDDEN, 40);
        assert_eq!(g.on_process_set_changed(), Action::Wake);
        assert_eq!(g.on_process_set_changed(), Action::Nothing);
    }

    #[test]
    fn voice_trim_schedule() {
        let mut v = VoiceTrim::new();
        let (e, gpu, rest) = v.step(true, POLL);
        assert_eq!((e, gpu, rest), (VoiceEvent::Started, true, true));
        // next trims: gpu at +30s, rest at +60s
        let mut gpu_at = None;
        let mut rest_at = None;
        for i in 1..=30 {
            let (_, g, r) = v.step(true, POLL);
            if g && gpu_at.is_none() {
                gpu_at = Some(i * 2);
            }
            if r && rest_at.is_none() {
                rest_at = Some(i * 2);
            }
        }
        assert_eq!(gpu_at, Some(30));
        assert_eq!(rest_at, Some(60));
        assert_eq!(v.step(false, POLL).0, VoiceEvent::Ended);
        assert_eq!(v.step(false, POLL).0, VoiceEvent::None);
    }
}
