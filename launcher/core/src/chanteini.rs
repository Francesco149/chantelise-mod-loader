//! `chante.ini` — the game's own settings (what the Configuration Tool `custom.exe` sets up), and the rows the
//! launcher offers instead of that tool.  Keys measured in chantelise-foss `docs/formats/chante-ini.md`.  Edits keep
//! every other line as it was; the game writes `[config] se/mu` (and the window position) back when it exits, so write
//! with the game closed.

use anyhow::{Context, Result};
use std::path::Path;

/// The file name, beside the game exe.
pub const FILE: &str = "chante.ini";

/// One `[setup]` option that still matters with the loader.
pub struct GameOption {
    pub key: &'static str,
    pub label: &'static str,
    /// `(shown, stored)`, in the order a press steps through them.  The first is what a missing key means.
    pub choices: &'static [(&'static str, i64)],
}

/// An option that is "on" in the file as 0 (the game's keys name what to leave out).
const UNLESS: &[(&str, i64)] = &[("on", 0), ("off", 1)];
const IF: &[(&str, i64)] = &[("off", 0), ("on", 1)];

pub const GAME_OPTIONS: &[GameOption] = &[
    GameOption { key: "usefog", label: "Fog", choices: UNLESS },
    GameOption { key: "bgnodisp", label: "Sky and sun flare", choices: UNLESS },
    GameOption { key: "pfnouse", label: "Screen effects (pause blur)", choices: UNLESS },
    GameOption { key: "sfnouse", label: "After-images and cross-fades", choices: UNLESS },
    GameOption { key: "easydisp", label: "Simple barrels, torches and candles", choices: IF },
    GameOption { key: "usemipmap", label: "Mipmaps (model textures)", choices: UNLESS },
    GameOption { key: "texlevel", label: "Model texture size", choices: &[("full", 0), ("half", 1), ("quarter", 2)] },
    GameOption { key: "fontmode1", label: "Message text in a Windows font", choices: IF },
    GameOption { key: "fontmode2", label: "All text in a Windows font", choices: IF },
    GameOption { key: "demoskip", label: "Skip two story scenes", choices: IF },
    // the file's 0 SHOWS the counter; a missing key hides it
    GameOption { key: "dispfps", label: "Frame rate counter", choices: &[("off", 1), ("on", 0)] },
];

/// The tool's settings the loader takes over (shown greyed, with where the setting lives now).
pub const SUPERSEDED: &[(&str, &str)] = &[
    ("Window / full screen and resolution", "Settings → Display mode"),
    ("Window position", "not needed"),
    ("Frame rate (60 / 30 / 20)", "Settings → Frame rate"),
];

/// The pad bindings of player one: `[option]` row 1, columns 0..10 (up, right, down, left, attack / confirm, jump /
/// cancel, magic, lock on, pause, camera left, camera right).  A value is `40 + switch` for the first controller:
/// 0..3 the hat or left stick, 4..19 buttons 1..16.  Steam Input's virtual Xbox pad has A B X Y LB RB View Menu L3 R3
/// as buttons 1..10.  (The right stick turns the camera whatever is bound.)
pub const PAD_KEYS: [&str; 11] = ["pad10", "pad11", "pad12", "pad13", "pad14", "pad15", "pad16", "pad17", "pad18", "pad19", "pad110"];
/// A = attack / confirm, B = jump / cancel, X = magic, Y = lock on, Menu = pause, LB / RB = camera: also the layout the
/// game's own `chante.ini` ships with.
pub const PAD_RECOMMENDED: [i64; 11] = [40, 41, 42, 43, 44, 45, 46, 47, 51, 48, 49];
/// What the exe uses for missing keys: pause on LB, the camera on RB and View.
pub const PAD_BUILTIN: [i64; 11] = [40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50];
pub const PAD_RECOMMENDED_TEXT: &str = "A attack · B jump · X magic · Y lock on · LB / RB camera · Menu pause";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PadLayout {
    /// The exe's built-in defaults (the file has no pad rows).
    BuiltIn,
    /// The recommended buttons (what the game ships with).
    Recommended,
    /// Something the player set: kept.
    Custom,
}

/// An ini file kept as lines (CRLF / LF preserved per file).  Bytes that aren't UTF-8 (a Japanese comment) survive:
/// the file is read as Latin-1 and written back the same way.
#[derive(Debug, Clone, Default)]
pub struct Ini {
    lines: Vec<String>,
    crlf: bool,
}

impl Ini {
    pub fn parse(text: &str) -> Self {
        Ini { lines: text.lines().map(str::to_owned).collect(), crlf: text.contains("\r\n") }
    }
    pub fn load(path: &Path) -> Result<Self> {
        let b = std::fs::read(path).with_context(|| format!("reading {}", path.display()))?;
        Ok(Self::parse(&b.into_iter().map(char::from).collect::<String>()))
    }

    fn find(&self, section: &str, key: &str) -> (Option<usize>, Option<usize>) {
        let (mut in_sec, mut sec_end, mut hit) = (false, None, None);
        for (i, l) in self.lines.iter().enumerate() {
            let t = l.trim();
            if t.starts_with('[') {
                if in_sec {
                    break;
                }
                in_sec = t.trim_matches(|c| c == '[' || c == ']').eq_ignore_ascii_case(section);
                if in_sec {
                    sec_end = Some(i + 1);
                }
                continue;
            }
            if in_sec && !t.is_empty() {
                if let Some((k, _)) = t.split_once('=') {
                    // GetPrivateProfileInt takes the first
                    if hit.is_none() && k.trim().eq_ignore_ascii_case(key) {
                        hit = Some(i);
                    }
                }
                sec_end = Some(i + 1);
            }
        }
        (hit, sec_end)
    }

    pub fn get_int(&self, section: &str, key: &str) -> Option<i64> {
        let (hit, _) = self.find(section, key);
        hit.and_then(|i| self.lines[i].split_once('=').and_then(|(_, v)| v.trim().parse().ok()))
    }

    pub fn set_int(&mut self, section: &str, key: &str, v: i64) {
        let line = format!("{key}={v}");
        match self.find(section, key) {
            (Some(i), _) => self.lines[i] = line,
            (None, Some(end)) => self.lines.insert(end, line),
            (None, None) => {
                self.lines.push(format!("[{section}]"));
                self.lines.push(line);
            }
        }
    }

    pub fn to_text(&self) -> String {
        let nl = if self.crlf { "\r\n" } else { "\n" };
        let mut s = self.lines.join(nl);
        s.push_str(nl);
        s
    }

    pub fn save(&self, path: &Path) -> Result<()> {
        let b: Vec<u8> = self.to_text().chars().map(|c| u8::try_from(c as u32).unwrap_or(b'?')).collect();
        std::fs::write(path, b).with_context(|| format!("writing {}", path.display()))
    }

    pub fn pad_layout(&self) -> PadLayout {
        let cur: Vec<i64> = PAD_KEYS.iter().zip(PAD_BUILTIN).map(|(k, d)| self.get_int("option", k).unwrap_or(d)).collect();
        if cur == PAD_RECOMMENDED {
            PadLayout::Recommended
        } else if cur == PAD_BUILTIN {
            PadLayout::BuiltIn
        } else {
            PadLayout::Custom
        }
    }

    pub fn set_recommended_pad(&mut self) {
        for (k, v) in PAD_KEYS.iter().zip(PAD_RECOMMENDED) {
            self.set_int("option", k, v);
        }
    }

    /// Which choice of `o` the file holds (an unknown value = the last one that isn't 0, else the first).
    pub fn choice(&self, o: &GameOption) -> usize {
        match self.get_int("setup", o.key) {
            None => 0,
            Some(v) => o.choices.iter().position(|c| c.1 == v).unwrap_or_else(|| o.choices.iter().position(|c| c.1 != 0).unwrap_or(0)),
        }
    }
    pub fn set_choice(&mut self, o: &GameOption, at: usize) {
        self.set_int("setup", o.key, o.choices[at % o.choices.len()].1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opt(key: &str) -> &'static GameOption {
        GAME_OPTIONS.iter().find(|o| o.key == key).unwrap()
    }

    #[test]
    fn edits_in_place_and_keeps_the_rest() {
        let src = "[setup]\r\nwinmode=1\r\ndispfps=1\r\nusefog=0\r\n\r\n[option]\r\npad00=1\r\n[config]\r\nse=9\r\n";
        let mut ini = Ini::parse(src);
        let (fps, fog) = (opt("dispfps"), opt("usefog"));
        assert_eq!(fps.choices[ini.choice(fps)].0, "off");
        assert_eq!(fog.choices[ini.choice(fog)].0, "on"); // usefog=0 = the maps' fog is on
        ini.set_choice(fps, 1);
        ini.set_choice(fog, 1);
        let t = ini.to_text();
        assert_eq!(t, "[setup]\r\nwinmode=1\r\ndispfps=0\r\nusefog=1\r\n\r\n[option]\r\npad00=1\r\n[config]\r\nse=9\r\n");
        // a missing key lands after its section's last line
        let mut ini = Ini::parse(&t);
        ini.set_choice(opt("texlevel"), 2);
        assert!(ini.to_text().contains("usefog=1\r\ntexlevel=2\r\n\r\n[option]"));
        assert_eq!(ini.get_int("config", "se"), Some(9));
        // stepping wraps
        ini.set_choice(opt("texlevel"), 3);
        assert_eq!(ini.get_int("setup", "texlevel"), Some(0));
    }

    #[test]
    fn non_utf8_bytes_survive_a_save() {
        let t = tempfile::tempdir().unwrap();
        let p = t.path().join(FILE);
        std::fs::write(&p, b"; \x93\xfa\x96\x7b\r\n[setup]\r\nusefog=0\r\n").unwrap();
        let mut ini = Ini::load(&p).unwrap();
        ini.set_choice(opt("usefog"), 1);
        ini.save(&p).unwrap();
        assert_eq!(std::fs::read(&p).unwrap(), b"; \x93\xfa\x96\x7b\r\n[setup]\r\nusefog=1\r\n");
    }

    #[test]
    fn pad_layouts() {
        // the shipped file is already the recommended layout
        let shipped: String = PAD_KEYS.iter().zip([40, 41, 42, 43, 44, 45, 46, 47, 51, 48, 49]).map(|(k, v)| format!("{k}={v}\n")).collect();
        assert_eq!(Ini::parse(&format!("[option]\n{shipped}")).pad_layout(), PadLayout::Recommended);
        // no pad rows = the exe's defaults
        let mut ini = Ini::parse("[setup]\nwinmode=1\n");
        assert_eq!(ini.pad_layout(), PadLayout::BuiltIn);
        ini.set_recommended_pad();
        assert_eq!(ini.pad_layout(), PadLayout::Recommended);
        assert_eq!(ini.get_int("option", "pad18"), Some(51));
        ini.set_int("option", "pad14", 45);
        assert_eq!(ini.pad_layout(), PadLayout::Custom);
    }
}
