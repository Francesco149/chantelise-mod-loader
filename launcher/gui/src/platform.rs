//! Platform glue: the loader DLL embedded in the launcher binary, the launcher's data dir, self-install (a stable
//! copy that a Steam shortcut / menu entry can point at), the Steam shortcut + desktop entry, the Proton prefix
//! override, the game's Configuration Tool, starting the game.
//!
//! Linux: the game is started through Steam (`steam steam://launch/70420/default`), so Proton, the overlay, play time
//! and cloud behave as usual; the loader is enabled by the per-exe DLL override in the game's prefix
//! (`cml_core::steam`).  Windows: the exe is started directly (Steam adopts it: SteamAppId).

use anyhow::{bail, Context, Result};
use cml_core::chanteini::{Ini, PadLayout};
use cml_core::gamedir::{GameDir, ProxyInstaller, ProxyState};
use cml_core::install::{InstalledManifest, SETUP_REV};
use cml_core::steam;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// The loader `d3d8.dll` built into this binary (`CML_EMBED_DLL=…/d3d8.dll` at build time; empty otherwise).
pub const EMBEDDED_DLL: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/d3d8.dll"));
/// The Windows launcher build (`CML_EMBED_WINEXE`), installed as the game's custom.exe; empty otherwise.
pub const EMBEDDED_WINEXE: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/custom.exe"));
/// Our own Steam library artwork (made for the launcher by assets/make_art.py; no game art).
const ART_GRID: &[u8] = include_bytes!("../assets/steam_grid.png"); // 920×430 (horizontal capsule)
const ART_PORTRAIT: &[u8] = include_bytes!("../assets/steam_portrait.png"); // 600×900
const ART_HERO: &[u8] = include_bytes!("../assets/steam_hero.png"); // 1920×620
const ART_LOGO: &[u8] = include_bytes!("../assets/steam_logo.png"); // 675×200
pub const ICON: &[u8] = include_bytes!("../assets/icon.png"); // 256×256

pub const SHORTCUT_NAME: &str = "Chantelise Mods";
pub const BIN_NAME: &str = if cfg!(windows) { "chantelise-launcher.exe" } else { "ChanteliseModLauncher" };

/// A fresh Steam Deck / Linux install's `cml_loader.cfg`: borderless at the screen's size, pacing for low refresh
/// rates, power saver.
pub const LINUX_DEFAULT_CFG: &str = "# written by the launcher's setup; edit freely\ndisplay=borderless\naspect=fill\nvsync=on\npace=auto\npowersave=auto\n";
/// A fresh Windows install: borderless at the desktop size, the picture as wide as the screen.
pub const WINDOWS_DEFAULT_CFG: &str = "display=borderless\naspect=fill\nvsync=on\n";

/// Per-user data dir: `~/.local/share/chantelise-mod-loader` (XDG) / `%LOCALAPPDATA%\chantelise-mod-loader`.
pub fn data_dir() -> PathBuf {
    let base = std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("XDG_DATA_HOME").map(PathBuf::from))
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local").join("share")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("chantelise-mod-loader")
}

/// The loader DLL to install: the embedded copy written to the data dir, else `d3d8.dll` beside this exe (a dev
/// build; as the game's custom.exe that is the installed proxy).  The embedded copy wins: a stray `d3d8.dll` beside a
/// downloaded launcher must not be installed over the build's own.  `None` = this build carries no loader.
pub fn loader_dll() -> Option<PathBuf> {
    if EMBEDDED_DLL.is_empty() {
        return own_dir().map(|d| d.join("d3d8.dll")).filter(|p| p.is_file());
    }
    let p = data_dir().join("d3d8.dll");
    if std::fs::read(&p).ok().as_deref() != Some(EMBEDDED_DLL) {
        std::fs::create_dir_all(data_dir()).ok()?;
        let tmp = p.with_extension("dll.tmp");
        std::fs::write(&tmp, EMBEDDED_DLL).ok()?;
        std::fs::rename(&tmp, &p).ok()?;
    }
    Some(p)
}

/// The bytes to install as the game's `custom.exe` (Steam's "Configuration Tool" → our launcher): on Windows
/// this very exe; on Linux the embedded Windows build.  `None` = not available in this build.
pub fn config_tool_bytes() -> Option<Vec<u8>> {
    if cfg!(windows) {
        return std::env::current_exe().ok().and_then(|p| std::fs::read(p).ok());
    }
    (!EMBEDDED_WINEXE.is_empty()).then(|| EMBEDDED_WINEXE.to_vec())
}

/// This process is our launcher started as the game's custom.exe (by Steam's "Configuration Tool" option).
pub fn as_config_tool() -> bool {
    std::env::current_exe().ok().and_then(|p| p.file_name().map(|n| n.eq_ignore_ascii_case("custom.exe"))).unwrap_or(false)
}

/// The folder this program is in.
pub fn own_dir() -> Option<PathBuf> {
    std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf))
}

/// Running on Wine / Proton (a Windows build).
pub fn under_wine() -> bool {
    #[cfg(windows)]
    {
        extern "system" {
            fn GetModuleHandleA(n: *const u8) -> *mut std::ffi::c_void;
            fn GetProcAddress(m: *mut std::ffi::c_void, n: *const u8) -> *mut std::ffi::c_void;
        }
        unsafe {
            let nt = GetModuleHandleA(b"ntdll.dll\0".as_ptr());
            return !nt.is_null() && !GetProcAddress(nt, b"wine_get_version\0".as_ptr()).is_null();
        }
    }
    #[allow(unreachable_code)]
    false
}

/// Inside Proton (our exe as custom.exe): set the d3d8 override through Wine's registry API — the same key
/// `steam::set_override` writes into user.reg from outside.
#[cfg(windows)]
fn wine_set_override() -> Result<()> {
    use std::ffi::c_void;
    extern "system" {
        fn RegCreateKeyExA(k: isize, sub: *const u8, r: u32, c: *const u8, o: u32, sam: u32, sa: *const c_void, out: *mut isize, d: *mut u32) -> i32;
        fn RegSetValueExA(k: isize, name: *const u8, r: u32, t: u32, data: *const u8, n: u32) -> i32;
        fn RegCloseKey(k: isize) -> i32;
    }
    const HKCU: isize = 0x8000_0001u32 as i32 as isize;
    let mut k: isize = 0;
    let sub = b"Software\\Wine\\AppDefaults\\chantelise.exe\\DllOverrides\0";
    let val = b"native,builtin\0";
    unsafe {
        let r = RegCreateKeyExA(HKCU, sub.as_ptr(), 0, std::ptr::null(), 0, 0x20006 /* KEY_WRITE */, std::ptr::null(), &mut k, std::ptr::null_mut());
        if r != 0 {
            bail!("RegCreateKeyEx {r}");
        }
        let r = RegSetValueExA(k, b"d3d8\0".as_ptr(), 0, 1 /* REG_SZ */, val.as_ptr(), val.len() as u32);
        RegCloseKey(k);
        if r != 0 {
            bail!("RegSetValueEx {r}");
        }
    }
    Ok(())
}

/// The game's own Configuration Tool, kept beside ours (a Windows program: Windows / Proton only).
pub fn original_tool(g: &GameDir) -> Option<PathBuf> {
    (cfg!(windows) && g.custom_orig().is_file()).then(|| g.custom_orig())
}

pub fn run_original_tool(g: &GameDir) -> Result<()> {
    let Some(p) = original_tool(g) else { bail!("the original Configuration Tool isn't here") };
    // a temporary copy under an .exe name in the game folder (it reads chante.ini beside it)
    let run = g.root.join("cml-original-config.exe");
    std::fs::copy(&p, &run)?;
    std::process::Command::new(&run).current_dir(&g.root).spawn().with_context(|| format!("starting {}", run.display()))?;
    Ok(())
}

/// The installed copy of the launcher (what the Steam shortcut and the menu entry start).
pub fn installed_exe() -> PathBuf {
    data_dir().join(BIN_NAME)
}

/// Whether this process is the installed copy.
pub fn running_installed() -> bool {
    let me = std::env::current_exe().ok().and_then(|p| std::fs::canonicalize(p).ok());
    let inst = std::fs::canonicalize(installed_exe()).ok();
    me.is_some() && me == inst
}

/// Copy this binary to the data dir (replacing an older copy; the running one is never overwritten in place).
pub fn self_install() -> Result<PathBuf> {
    let dst = installed_exe();
    if running_installed() {
        return Ok(dst);
    }
    let me = std::env::current_exe().context("locating this program")?;
    std::fs::create_dir_all(data_dir())?;
    let tmp = dst.with_extension("new");
    std::fs::copy(&me, &tmp).with_context(|| format!("copying to {}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o755))?;
    }
    std::fs::rename(&tmp, &dst).with_context(|| format!("installing {}", dst.display()))?;
    Ok(dst)
}

/// Put a newer launcher (a verified download) in the installed copy's place.  The running one keeps its old file.
pub fn replace_installed(bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    if !bytes.starts_with(b"\x7fELF") {
        bail!("the download isn't a Linux program");
    }
    let dst = installed_exe();
    let tmp = dst.with_extension("new");
    let write = || -> Result<()> {
        let mut f = std::fs::File::create(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o755))?;
        }
        std::fs::rename(&tmp, &dst)?;
        Ok(())
    };
    write().map_err(|e| { let _ = std::fs::remove_file(&tmp); e }).with_context(|| format!("installing {}", dst.display()))
}

/// The variable that carries the update's result lines over [`restart`].
pub const UPDATED_VAR: &str = "CML_UPDATED";

/// Become the installed launcher: same process (Steam keeps tracking the shortcut), same arguments.  Returns only on failure.
pub fn restart(updated: &str) -> anyhow::Error {
    #[cfg(target_os = "linux")]
    {
        use std::os::unix::process::CommandExt;
        // the old window's X / GL / pad handles must not live on in the new program (the window would stay, dead)
        if let Ok(rd) = std::fs::read_dir("/proc/self/fd") {
            for fd in rd.flatten().filter_map(|e| e.file_name().to_str().and_then(|s| s.parse::<i32>().ok())).filter(|fd| *fd > 2) {
                // SAFETY: only sets a flag on a descriptor number; a closed one is an error we ignore
                unsafe { libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC) };
            }
        }
        let e = std::process::Command::new(installed_exe()).args(std::env::args_os().skip(1)).env(UPDATED_VAR, updated).exec();
        anyhow::Error::new(e).context("restarting the launcher")
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = updated;
        anyhow::anyhow!("the launcher updates itself on Linux only")
    }
}

/// The icon file (written once to the data dir) for shortcuts / menu entries.
fn icon_path() -> Option<PathBuf> {
    let p = data_dir().join("icon.png");
    if std::fs::read(&p).ok().as_deref() != Some(ICON) {
        std::fs::create_dir_all(data_dir()).ok()?;
        std::fs::write(&p, ICON).ok()?;
    }
    Some(p)
}

/// Add / refresh the "Chantelise Mods" non-Steam shortcut (with our artwork) for the most recent Steam user.
/// Returns (user dir, appid).  Steam shows it after its next start (on a Deck: back to Game Mode).
pub fn add_steam_shortcut() -> Result<(PathBuf, u32)> {
    let exe = installed_exe();
    if !exe.is_file() {
        bail!("the launcher isn't installed yet ({})", exe.display());
    }
    let Some(user) = steam::user_dirs().into_iter().next() else {
        bail!("no Steam user found (log in to Steam once)");
    };
    let s = steam::Shortcut {
        name: SHORTCUT_NAME.into(),
        exe: exe.clone(),
        start_dir: data_dir(),
        launch_options: "--gamemode".into(),
        icon: icon_path(),
    };
    let art: BTreeMap<&str, &[u8]> =
        [(".png", ART_GRID), ("p.png", ART_PORTRAIT), ("_hero.png", ART_HERO), ("_logo.png", ART_LOGO)].into_iter().collect();
    let id = steam::add_shortcut(&user, &s, &art)?;
    Ok((user, id))
}

/// Whether the shortcut exists for the most recent Steam user.
pub fn has_steam_shortcut() -> bool {
    steam::user_dirs().first().is_some_and(|u| steam::has_shortcut(u, SHORTCUT_NAME))
}

/// A desktop menu entry (Linux: `~/.local/share/applications/chantelise-mods.desktop`).
pub fn add_desktop_entry() -> Result<Option<PathBuf>> {
    if cfg!(windows) {
        return Ok(None);
    }
    let Some(home) = std::env::var_os("HOME").map(PathBuf::from) else { return Ok(None) };
    let apps = std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".local/share")).join("applications");
    std::fs::create_dir_all(&apps)?;
    let p = apps.join("chantelise-mods.desktop");
    let icon = icon_path().map(|p| p.display().to_string()).unwrap_or_default();
    std::fs::write(
        &p,
        format!(
            "[Desktop Entry]\nType=Application\nName={SHORTCUT_NAME}\nComment=Chantelise Mod Loader: mods, settings, play modded or stock\n\
             Exec=\"{}\"\nIcon={icon}\nTerminal=false\nCategories=Game;\n",
            installed_exe().display()
        ),
    )?;
    Ok(Some(p))
}

/// What a Proton prefix says about the loader (Linux, Steam installs).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PrefixState {
    /// Not applicable (Windows, or the game isn't in a Steam library).
    NotSteam,
    /// The game never ran under Proton yet: no prefix to put the override in.
    NoPrefix,
    Off,
    On,
}

pub fn prefix_state(g: &GameDir) -> PrefixState {
    if cfg!(windows) {
        return PrefixState::NotSteam;
    }
    let Some(app) = steam::app_of(&g.root) else { return PrefixState::NotSteam };
    match steam::override_state(&app.user_reg()) {
        None => PrefixState::NoPrefix,
        Some(true) => PrefixState::On,
        Some(false) => PrefixState::Off,
    }
}

/// Make sure the prefix loads the game folder's d3d8.dll (no-op where it doesn't apply).
pub fn ensure_override(g: &GameDir) -> Result<PrefixState> {
    #[cfg(windows)]
    if under_wine() {
        wine_set_override()?;
        return Ok(PrefixState::On);
    }
    let st = prefix_state(g);
    if st == PrefixState::Off {
        let app = steam::app_of(&g.root).expect("prefix_state checked");
        steam::set_override(&app.user_reg(), true)?;
        return Ok(PrefixState::On);
    }
    Ok(st)
}

/// Start the game.  Linux + Steam install: through Steam (detached; returns at once).  Otherwise: the exe.
pub fn launch(g: &GameDir, exe_name: &str) -> Result<String> {
    if !cfg!(windows) && steam::app_of(&g.root).is_some() {
        // …/default = the first launch option (chantelise.exe) without Steam's "Play / Config Utility" chooser, which
        // rungameid opens on every start (measured on the Deck)
        let url = format!("steam://launch/{}/default", steam::APPID);
        // the native client, else Flatpak Steam.  Never xdg-open: without Steam it opens a browser.
        let flatpak = std::env::var_os("HOME").is_some_and(|h| PathBuf::from(h).join(".var/app/com.valvesoftware.Steam").is_dir());
        let mut tries: Vec<(&str, Vec<&str>)> = vec![("steam", vec![url.as_str()])];
        if flatpak {
            tries.push(("flatpak", vec!["run", "com.valvesoftware.Steam", url.as_str()]));
        }
        for (cmd, args) in tries {
            let mut c = std::process::Command::new(cmd);
            c.args(&args).stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
            #[cfg(unix)]
            {
                use std::os::unix::process::CommandExt;
                c.process_group(0); // outlives the launcher (it exits right after in Game Mode)
            }
            if c.spawn().is_ok() {
                return Ok(format!("asked Steam to start Chantelise ({cmd} {url})"));
            }
        }
        bail!("Steam wasn't found (no `steam` command, no Flatpak Steam)");
    }
    let exe = g.root.join(exe_name);
    if !exe.is_file() {
        bail!("game exe not found: {}", exe.display());
    }
    std::process::Command::new(&exe)
        .current_dir(&g.root)
        .env("SteamAppId", steam::APPID.to_string())
        .env("SteamGameId", steam::APPID.to_string())
        .spawn()
        .with_context(|| format!("starting {}", exe.display()))?;
    Ok(format!("started {}", exe.display()))
}

/// The Steam Deck / SteamOS Game Mode session (gamescope).
pub fn in_gamescope() -> bool {
    std::env::var("XDG_CURRENT_DESKTOP").is_ok_and(|v| v.eq_ignore_ascii_case("gamescope"))
        || std::env::var_os("GAMESCOPE_WAYLAND_DISPLAY").is_some()
}

/// A Steam Deck / SteamOS device.
pub fn on_deck() -> bool {
    in_gamescope() || std::env::var_os("SteamDeck").is_some() || Path::new("/etc/steamos-release").exists()
}

/// Whether the setup should open by itself on Windows: no game found yet, or a game folder the setup never finished in
/// (a first install) or whose loader isn't
/// this build's (an update, a half install).  Stock mode is the player's choice: left alone.
pub fn windows_needs_setup() -> bool {
    let cfg = cml_core::launcher_cfg::LauncherConfig::load();
    let Some(g) = windows_game_dir(&cfg.game_path) else { return true };
    let Some(loader) = loader_dll() else { return false };
    match ProxyInstaller::new(loader).detect(&g) {
        Ok(ProxyState::Disabled) => false,
        Ok(ProxyState::Installed) => InstalledManifest::load(&g).map_or(0, |m| m.setup_rev) < SETUP_REV,
        _ => true,
    }
}

/// The game folder on Windows: the one picked before, else Steam's install.
fn windows_game_dir(picked: &str) -> Option<GameDir> {
    let p = PathBuf::from(picked.trim());
    if !picked.trim().is_empty() && p.join(steam::GAME_EXE).is_file() {
        return Some(GameDir::new(p));
    }
    steam::find_app().map(|a| GameDir::new(a.dir))
}

/// The main screen's height in real pixels (Windows display scaling left out), 0 = unknown.
#[cfg(windows)]
fn screen_lines() -> i32 {
    #[link(name = "user32")]
    extern "system" {
        fn GetDC(w: *mut std::ffi::c_void) -> *mut std::ffi::c_void;
        fn ReleaseDC(w: *mut std::ffi::c_void, dc: *mut std::ffi::c_void) -> i32;
    }
    #[link(name = "gdi32")]
    extern "system" {
        fn GetDeviceCaps(dc: *mut std::ffi::c_void, index: i32) -> i32;
    }
    const DESKTOPVERTRES: i32 = 117;
    unsafe {
        let dc = GetDC(std::ptr::null_mut());
        if dc.is_null() {
            return 0;
        }
        let n = GetDeviceCaps(dc, DESKTOPVERTRES);
        ReleaseDC(std::ptr::null_mut(), dc);
        n
    }
}
#[cfg(not(windows))]
fn screen_lines() -> i32 {
    0
}

/// A fresh Windows install draws at twice the size on screens of up to 1200 lines (calmer leaves, even sprite pixels);
/// above that the picture is fine enough and the cost isn't worth it.
fn windows_first_cfg(lines: i32) -> String {
    let scale = if (1..=1200).contains(&lines) { "scale=2\n" } else { "" };
    format!("{WINDOWS_DEFAULT_CFG}{scale}")
}

/// The loader's first settings when the game has none yet (never touches an existing cml_loader.cfg).
pub fn write_default_cfg(g: &GameDir) -> Result<bool> {
    if g.cml_loader_cfg().exists() {
        return Ok(false);
    }
    let text = if cfg!(windows) && !under_wine() { windows_first_cfg(screen_lines()) } else { LINUX_DEFAULT_CFG.to_owned() };
    std::fs::write(g.cml_loader_cfg(), text)?;
    Ok(true)
}

#[cfg(test)]
mod first_cfg_tests {
    use super::*;
    #[test]
    fn twice_the_size_up_to_1200_lines_only() {
        for (lines, twice) in [(0, false), (768, true), (1080, true), (1200, true), (1440, false), (2160, false)] {
            let c = windows_first_cfg(lines);
            assert_eq!(c.contains("scale=2"), twice, "{lines}");
            assert!(c.starts_with(WINDOWS_DEFAULT_CFG));
        }
    }
}

/// Setup: the recommended controller buttons when `chante.ini` has no pad layout of its own (the game's built-in
/// defaults: pause on LB).  The shipped file already is the recommended layout; a layout the player set is kept.
pub fn recommend_pad(g: &GameDir) -> Result<Option<String>> {
    if !g.ini_path().is_file() {
        return Ok(None);
    }
    let mut ini = Ini::load(&g.ini_path())?;
    if ini.pad_layout() != PadLayout::BuiltIn {
        return Ok(None);
    }
    ini.set_recommended_pad();
    ini.save(&g.ini_path())?;
    Ok(Some("✓ controller: Menu pauses, LB / RB turn the camera".into()))
}

/// The Proton line for the UI.  `None` off Linux / before the first Proton start.
pub fn proton_line(g: &GameDir) -> Option<String> {
    let app = steam::app_of(&g.root)?;
    let p = steam::proton_info(&app)?;
    let name = p.tool.replace("Proton - ", "Proton ");
    let build = p.build.as_deref().unwrap_or(&p.version);
    Some(format!("{name} ({build})"))
}

/// Append a line to `<data dir>/launcher.log` (Game Mode has no console: pad devices, launches, setup steps).
pub fn log(line: &str) {
    use std::io::Write;
    let _ = std::fs::create_dir_all(data_dir());
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(data_dir().join("launcher.log")) {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let _ = writeln!(f, "{t} {line}");
    }
}

/// An error for the player: what Windows' refusal to write means and what helps; anything else as it is.
pub fn plain(e: &anyhow::Error) -> String {
    let code = e.chain().find_map(|c| c.downcast_ref::<std::io::Error>()).and_then(|e| e.raw_os_error());
    match code {
        Some(5) if cfg!(windows) => format!(
            "Windows doesn't let this program change the game folder. Close it, right-click it, choose “Run as administrator” and try again. \
             Better: move the game out of the protected folder (Steam: Properties → Installed Files → Move install folder).  [{e:#}]"
        ),
        Some(32) if cfg!(windows) => format!("another program is using a file in the game folder: quit the game and try again.  [{e:#}]"),
        _ => format!("{e:#}"),
    }
}

pub fn path_str(p: &Path) -> String {
    p.display().to_string()
}
