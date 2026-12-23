//! The game install directory: locating/validating it, the on-disk paths the loader reads
//! (`mods\`, `cml_loader.cfg`, `cml_mods.cfg`, the log), the loader **proxy** install and the Configuration Tool.
//!
//! Proxy model: the loader ships as a drop-in `d3d8.dll` beside the exe (the game exe is never modified).
//!   - **install** — put our `d3d8.dll` in the game dir.  A foreign one (dgVoodoo, another wrapper) moves to
//!     `d3d8_chain.dll`; an older loader is replaced, a newer one is never replaced by an older one.
//!   - **uninstall** — remove ours, put the foreign one back.
//!   - **stock mode** — park our `d3d8.dll` as `d3d8.dll.cml-off` (the game starts without the loader; mods +
//!     settings stay); the next install / modded play puts it back.
//!
//! It's all plain file moves/copies, so the whole thing unit-tests on Linux against temp dirs.
//! A game-dir `d3d8.dll` is "ours" by a byte (sha256) match against the loader DLL we install; a loader of another
//! build by its marker string (`cml_loader.cfg`, its cfg file name — every build carries it), and its version by
//! `cml_loader_version=X;`.

use anyhow::{bail, Context, Result};
use std::path::{Path, PathBuf};

/// A game install directory + the loader-relevant paths within it.
#[derive(Debug, Clone)]
pub struct GameDir {
    pub root: PathBuf,
}

impl GameDir {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        Self { root: root.into() }
    }

    pub fn exists(&self) -> bool {
        self.root.is_dir()
    }

    /// Whether the given game exe is present (the basic "is this the right folder?" check).
    pub fn has_exe(&self, exe_name: &str) -> bool {
        self.root.join(exe_name).is_file()
    }

    /// Search common install locations for a dir containing one of `exes` (tried in order per
    /// location). Returns the matching dir + the exe name found. Order: the dev scratch copy, then
    /// every Steam library's `steamapps/common/*`. Used to pre-fill the game dir on first launch.
    pub fn autodetect(exes: &[&str]) -> Option<(GameDir, String)> {
        for dir in Self::candidate_dirs() {
            for exe in exes {
                if dir.join(exe).is_file() {
                    return Some((GameDir::new(dir), (*exe).to_owned()));
                }
            }
        }
        None
    }

    /// Candidate game dirs to probe, in priority order.
    fn candidate_dirs() -> Vec<PathBuf> {
        let mut dirs = Vec::new();
        for lib in crate::steam::libraries() {
            if let Ok(rd) = std::fs::read_dir(lib.join("steamapps").join("common")) {
                dirs.extend(rd.flatten().map(|e| e.path()).filter(|p| p.is_dir()));
            }
        }
        dirs
    }

    pub fn d3d8_dll(&self) -> PathBuf {
        self.root.join("d3d8.dll")
    }
    /// The loader parked by stock mode.
    pub fn parked_dll(&self) -> PathBuf {
        self.root.join("d3d8.dll.cml-off")
    }
    /// Where a foreign `d3d8.dll` is kept while the loader is installed (`chain=d3d8_chain.dll` with
    /// `backend=d3d8` in `cml_loader.cfg` runs it under the loader).
    pub fn chain_dll(&self) -> PathBuf {
        self.root.join("d3d8_chain.dll")
    }
    pub fn custom_exe(&self) -> PathBuf {
        self.root.join("custom.exe")
    }
    pub fn custom_orig(&self) -> PathBuf {
        self.root.join("custom.exe.cml-orig")
    }
    pub fn ini_path(&self) -> PathBuf {
        self.root.join(crate::chanteini::FILE)
    }
    pub fn mods_dir(&self) -> PathBuf {
        self.root.join("mods")
    }
    pub fn cml_loader_cfg(&self) -> PathBuf {
        self.root.join("cml_loader.cfg")
    }
    pub fn cml_mods_cfg(&self) -> PathBuf {
        self.root.join("cml_mods.cfg")
    }
    pub fn log_path(&self) -> PathBuf {
        self.root.join("cml.log")
    }

    /// Resolve a registry `dest` (a path RELATIVE to the game dir, `/` or `\` separated) to an
    /// absolute path under the game dir. `None` if it isn't a safe relative path (empty, absolute,
    /// drive/UNC, or containing `..`) — an install must never write outside the game dir.
    pub fn resolve_dest(&self, rel: &str) -> Option<PathBuf> {
        if rel.is_empty() || rel.starts_with('/') || rel.starts_with('\\') || rel.contains(':') {
            return None;
        }
        let mut p = self.root.clone();
        for comp in rel.split(['/', '\\']) {
            match comp {
                "" | "." => continue,
                ".." => return None,
                c => p.push(c),
            }
        }
        Some(p)
    }
}

/// The state of the loader proxy in a game dir.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProxyState {
    /// No `d3d8.dll` — the loader is absent (the game loads the system d3d8).
    NotInstalled,
    /// Our loader `d3d8.dll` (this build, or a newer one) — healthy.
    Installed,
    /// A loader `d3d8.dll` of another build (it carries the loader's marker) — install refreshes it.
    Outdated,
    /// A `d3d8.dll` that isn't the loader (dgVoodoo, another wrapper) — install moves it to `d3d8_chain.dll`;
    /// uninstall puts it back.
    Foreign,
    /// Stock mode: the loader is parked as `d3d8.dll.cml-off` (the game starts without it);
    /// `set_stock(false)` / `install` put it back.
    Disabled,
}

/// Every loader build carries this string (its cfg file name): how an older build is told from a foreign DLL.
pub const LOADER_MARKER: &[u8] = b"cml_loader.cfg";

/// Whether a file carries the loader marker (unreadable / missing = no).
pub fn has_marker(path: &Path) -> bool {
    std::fs::read(path).is_ok_and(|b| b.windows(LOADER_MARKER.len()).any(|w| w == LOADER_MARKER))
}

/// What a loader build says about its version ("cml_loader_version=0.1.0;").
const VERSION_MARK: &[u8] = b"cml_loader_version=";

/// The version of a loader DLL (`None` = it carries no mark, or isn't a loader).
pub fn loader_version(path: &Path) -> Option<String> {
    let b = std::fs::read(path).ok()?;
    // the first mark followed by a number (a format string or the bare prefix elsewhere in the DLL doesn't count)
    b.windows(VERSION_MARK.len()).enumerate().filter(|(_, w)| *w == VERSION_MARK).find_map(|(i, _)| {
        let v: Vec<u8> = b[i + VERSION_MARK.len()..].iter().copied().take(24).take_while(|c| *c != b';').collect();
        String::from_utf8(v).ok().filter(|v| v.starts_with(|c: char| c.is_ascii_digit()))
    })
}

/// Installs / refreshes / removes the loader proxy in a game dir.
pub struct ProxyInstaller {
    /// Our built `d3d8.dll` (the proxy to drop in).  Also the identity oracle: a game-dir `d3d8.dll` is "ours" iff
    /// it byte-matches this.
    pub loader_dll: PathBuf,
}

impl ProxyInstaller {
    pub fn new(loader_dll: impl Into<PathBuf>) -> Self {
        Self { loader_dll: loader_dll.into() }
    }

    fn is_ours(&self, path: &Path) -> Result<bool> {
        if !path.exists() {
            return Ok(false);
        }
        let a = crate::verify::sha256_hex_file(path)
            .with_context(|| format!("hashing {}", path.display()))?;
        let b = crate::verify::sha256_hex_file(&self.loader_dll)
            .with_context(|| format!("hashing loader {}", self.loader_dll.display()))?;
        Ok(a == b)
    }

    /// The loader at `path` is a newer release than the one this launcher carries: never replaced by it.  (An old launcher
    /// put its old loader back at every Play; after a game update that one didn't know the game any more.)
    fn is_newer(&self, path: &Path) -> bool {
        match (loader_version(path), loader_version(&self.loader_dll)) {
            (Some(there), Some(ours)) => crate::registry::newer(&there, &ours),
            (Some(_), None) => has_marker(&self.loader_dll),
            _ => false,
        }
    }

    pub fn detect(&self, g: &GameDir) -> Result<ProxyState> {
        let d = g.d3d8_dll();
        let parked = g.parked_dll().is_file();
        if !d.exists() {
            return Ok(if parked { ProxyState::Disabled } else { ProxyState::NotInstalled });
        }
        let marked = has_marker(&d);
        if parked && !marked {
            return Ok(ProxyState::Disabled);
        }
        if self.loader_dll.is_file() && (self.is_ours(&d)? || self.is_newer(&d)) {
            Ok(ProxyState::Installed)
        } else if marked {
            Ok(ProxyState::Outdated)
        } else {
            Ok(ProxyState::Foreign)
        }
    }

    /// Stock mode on: park the loader as `d3d8.dll.cml-off` (and put a moved-aside foreign `d3d8.dll` back, so
    /// the game is exactly as before the loader).  Off: the reverse.  Idempotent; mods and settings stay.
    pub fn set_stock(&self, g: &GameDir, stock: bool) -> Result<()> {
        let (d, p, c) = (g.d3d8_dll(), g.parked_dll(), g.chain_dll());
        if stock {
            if d.exists() && has_marker(&d) {
                if p.exists() {
                    std::fs::remove_file(&p).with_context(|| format!("removing {}", p.display()))?;
                }
                std::fs::rename(&d, &p).with_context(|| format!("parking {}", d.display()))?;
            }
            if c.exists() && !d.exists() {
                std::fs::rename(&c, &d).with_context(|| format!("restoring {}", c.display()))?;
            }
        } else if p.exists() {
            if d.exists() {
                if has_marker(&d) {
                    // a loader is in place already (a fresh install): the parked copy is stale
                    std::fs::remove_file(&p).with_context(|| format!("removing {}", p.display()))?;
                    return Ok(());
                }
                if c.exists() {
                    bail!("a foreign d3d8.dll is present and {} already exists — remove one of them", c.display());
                }
                std::fs::rename(&d, &c).with_context(|| format!("moving {} aside", d.display()))?;
            }
            std::fs::rename(&p, &d).with_context(|| format!("restoring {}", p.display()))?;
        }
        Ok(())
    }

    /// Idempotent install / refresh. Returns the resulting state (`Installed` on success).
    pub fn install(&self, g: &GameDir) -> Result<ProxyState> {
        if !g.exists() {
            bail!("game dir does not exist: {}", g.root.display());
        }
        let d = g.d3d8_dll();
        self.set_stock(g, false)?; // an install / refresh leaves stock mode
        if !self.loader_dll.is_file() {
            if has_marker(&d) {
                return Ok(ProxyState::Installed);
            }
            bail!("loader d3d8.dll not found: {}", self.loader_dll.display());
        }
        if self.detect(g)? == ProxyState::Foreign {
            let c = g.chain_dll();
            if c.exists() {
                bail!("a foreign d3d8.dll is present and {} already exists — remove one of them", c.display());
            }
            std::fs::rename(&d, &c).with_context(|| format!("moving {} -> {}", d.display(), c.display()))?;
        }
        // ours already (also: the launcher running from the game folder, whose "d3d8.dll beside me" IS the proxy), or a
        // newer loader: nothing to write
        if !self.is_newer(&d) && !self.is_ours(&d)? {
            self.write_proxy(&d)?;
            // another loader: the old one's failed starts don't count
            let _ = std::fs::remove_file(g.root.join("cml_boot.state"));
        }
        let st = self.detect(g)?;
        if st != ProxyState::Installed {
            bail!("proxy install did not reach Installed (got {st:?})");
        }
        Ok(st)
    }

    /// Remove the proxy: delete a loader `d3d8.dll` (any build) and put a moved-aside foreign one back.
    /// Idempotent; a foreign `d3d8.dll` is left untouched. Mods, cfg files and saves stay.
    pub fn uninstall(&self, g: &GameDir) -> Result<()> {
        let (d, c) = (g.d3d8_dll(), g.chain_dll());
        if d.exists() && (has_marker(&d) || self.is_ours(&d).unwrap_or(false)) {
            std::fs::remove_file(&d).with_context(|| format!("removing {}", d.display()))?;
        }
        let _ = std::fs::remove_file(g.parked_dll());
        if c.exists() && !d.exists() {
            std::fs::rename(&c, &d).with_context(|| format!("restoring {} -> {}", c.display(), d.display()))?;
        }
        Ok(())
    }

    fn write_proxy(&self, d3d8: &Path) -> Result<()> {
        // beside it, then renamed over: a half-written DLL never stands where the game loads it
        let tmp = d3d8.with_extension("dll.cml-new");
        std::fs::copy(&self.loader_dll, &tmp)
            .and_then(|_| std::fs::rename(&tmp, d3d8))
            .map_err(|e| { let _ = std::fs::remove_file(&tmp); e })
            .with_context(|| format!("writing proxy {}", d3d8.display()))?;
        Ok(())
    }
}

// ── the Configuration Tool: Steam's second launch option runs the game folder's custom.exe ──
/// What the game folder's `custom.exe` is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConfigTool {
    Missing,
    /// The game's own tool.
    Original,
    /// Our launcher (the original kept as `custom.exe.cml-orig`).
    Ours,
}

/// Every launcher build carries this string (its manifest file name); the game's tool doesn't.
const LAUNCHER_MARKER: &[u8] = b"cml_installed.json";

impl GameDir {
    pub fn config_tool(&self) -> ConfigTool {
        match std::fs::read(self.custom_exe()) {
            Err(_) => ConfigTool::Missing,
            Ok(b) if b.windows(LAUNCHER_MARKER.len()).any(|w| w == LAUNCHER_MARKER) => ConfigTool::Ours,
            Ok(_) => ConfigTool::Original,
        }
    }

    /// Put our launcher (the Windows build's bytes) in as `custom.exe`; the game's own tool is kept as
    /// `custom.exe.cml-orig` (once).  Idempotent; refreshes an older launcher.
    pub fn install_config_tool(&self, launcher_exe: &[u8]) -> Result<()> {
        if !launcher_exe.windows(LAUNCHER_MARKER.len()).any(|w| w == LAUNCHER_MARKER) {
            bail!("not a launcher build");
        }
        let (c, o) = (self.custom_exe(), self.custom_orig());
        if self.config_tool() == ConfigTool::Original && !o.exists() {
            std::fs::rename(&c, &o).with_context(|| format!("keeping {} as {}", c.display(), o.display()))?;
        }
        if std::fs::read(&c).ok().as_deref() != Some(launcher_exe) {
            let tmp = self.root.join("custom.exe.cml-tmp");
            std::fs::write(&tmp, launcher_exe).with_context(|| format!("writing {}", tmp.display()))?;
            std::fs::rename(&tmp, &c).with_context(|| format!("installing {}", c.display()))?;
        }
        Ok(())
    }

    /// Put the game's own tool back (no-op if it was never replaced).
    pub fn restore_config_tool(&self) -> Result<()> {
        let (c, o) = (self.custom_exe(), self.custom_orig());
        if o.exists() {
            std::fs::rename(&o, &c).with_context(|| format!("restoring {}", c.display()))?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    const LOADER: &[u8] = b"MZ new loader cml_loader.cfg";
    const OLD: &[u8] = b"MZ old loader cml_loader.cfg";
    const FOREIGN: &[u8] = b"MZ dgVoodoo";

    /// A temp game dir + a ProxyInstaller wired to a fake loader DLL.
    fn fixture() -> (tempfile::TempDir, GameDir, ProxyInstaller) {
        let td = tempfile::tempdir().unwrap();
        let game = td.path().join("game");
        fs::create_dir(&game).unwrap();
        let loader = td.path().join("d3d8.dll");
        fs::write(&loader, LOADER).unwrap();
        (td, GameDir::new(game), ProxyInstaller::new(loader))
    }

    #[test]
    fn install_refresh_uninstall() {
        let (_td, g, inst) = fixture();
        assert_eq!(inst.detect(&g).unwrap(), ProxyState::NotInstalled);
        assert_eq!(inst.install(&g).unwrap(), ProxyState::Installed);
        assert_eq!(fs::read(g.d3d8_dll()).unwrap(), LOADER);
        fs::write(g.d3d8_dll(), OLD).unwrap();
        fs::write(g.root.join("cml_boot.state"), "fails=2").unwrap();
        assert_eq!(inst.detect(&g).unwrap(), ProxyState::Outdated);
        assert_eq!(inst.install(&g).unwrap(), ProxyState::Installed);
        assert!(!g.root.join("cml_boot.state").exists()); // the old loader's failed starts are forgotten
        inst.uninstall(&g).unwrap();
        assert_eq!(fs::read_dir(&g.root).unwrap().count(), 0);
    }

    #[test]
    fn foreign_dll_is_chained_then_restored() {
        let (_td, g, inst) = fixture();
        fs::write(g.d3d8_dll(), FOREIGN).unwrap();
        assert_eq!(inst.detect(&g).unwrap(), ProxyState::Foreign);
        inst.install(&g).unwrap();
        assert_eq!(fs::read(g.chain_dll()).unwrap(), FOREIGN);
        // stock mode: the game exactly as before the loader; and back
        inst.set_stock(&g, true).unwrap();
        assert_eq!(fs::read(g.d3d8_dll()).unwrap(), FOREIGN);
        assert!(!g.chain_dll().exists());
        assert_eq!(inst.detect(&g).unwrap(), ProxyState::Disabled);
        inst.set_stock(&g, true).unwrap(); // idempotent
        inst.set_stock(&g, false).unwrap();
        assert_eq!(fs::read(g.d3d8_dll()).unwrap(), LOADER);
        assert_eq!(fs::read(g.chain_dll()).unwrap(), FOREIGN);
        inst.uninstall(&g).unwrap();
        assert_eq!(fs::read(g.d3d8_dll()).unwrap(), FOREIGN);
        assert_eq!(fs::read_dir(&g.root).unwrap().count(), 1);
    }

    #[test]
    fn two_foreign_dlls_are_not_overwritten() {
        let (_td, g, inst) = fixture();
        fs::write(g.d3d8_dll(), FOREIGN).unwrap();
        fs::write(g.chain_dll(), b"another").unwrap();
        assert!(inst.install(&g).is_err());
        assert_eq!(fs::read(g.d3d8_dll()).unwrap(), FOREIGN);
        assert_eq!(fs::read(g.chain_dll()).unwrap(), b"another");
    }

    /// An older launcher's Play must not put its older loader back; a newer one replaces an older (or unmarked) loader.
    #[test]
    fn never_downgrades_the_loader() {
        let (_td, g, inst) = fixture();
        let dll = |v: &str| format!("MZ cml_loader.cfg cml_loader_version=%s; cml_loader_version={v};\0").into_bytes();
        let unmarked = b"MZ cml_loader.cfg".to_vec();
        for (ours, there, kept) in [
            (dll("0.2.3"), dll("0.2.10"), true),
            (unmarked.clone(), dll("0.2.3"), true),
            (dll("0.2.10"), dll("0.2.3"), false),
            (dll("0.2.3"), unmarked.clone(), false),
            (dll("0.2.3"), [dll("0.2.3"), b"dev build".to_vec()].concat(), false),
        ] {
            fs::write(&inst.loader_dll, &ours).unwrap();
            fs::write(g.d3d8_dll(), &there).unwrap();
            assert_eq!(inst.detect(&g).unwrap(), if kept { ProxyState::Installed } else { ProxyState::Outdated });
            assert_eq!(inst.install(&g).unwrap(), ProxyState::Installed);
            assert_eq!(fs::read(g.d3d8_dll()).unwrap(), if kept { there.clone() } else { ours });
            // the same through stock mode and back
            fs::write(g.d3d8_dll(), &there).unwrap();
            inst.set_stock(&g, true).unwrap();
            inst.install(&g).unwrap();
            assert_eq!(fs::read(g.d3d8_dll()).unwrap() == there, kept);
        }
        assert_eq!(fs::read_dir(&g.root).unwrap().count(), 1); // d3d8.dll, no leftovers
    }

    #[test]
    fn without_a_loader_at_hand() {
        let (_td, g, _) = fixture();
        let bad = ProxyInstaller::new("/nonexistent/d3d8.dll");
        assert!(bad.install(&g).is_err());
        fs::write(g.d3d8_dll(), OLD).unwrap();
        assert_eq!(bad.install(&g).unwrap(), ProxyState::Installed); // one is there: fine
        assert_eq!(bad.detect(&g).unwrap(), ProxyState::Outdated);
    }

    #[test]
    fn config_tool_swap_and_back() {
        let (_td, g, _) = fixture();
        assert_eq!(g.config_tool(), ConfigTool::Missing);
        fs::write(g.custom_exe(), b"MZ the game's tool").unwrap();
        assert!(g.install_config_tool(b"MZ not ours").is_err());
        g.install_config_tool(b"MZ ours cml_installed.json 1").unwrap();
        g.install_config_tool(b"MZ ours cml_installed.json 2").unwrap(); // refresh: the original stays
        assert_eq!(g.config_tool(), ConfigTool::Ours);
        assert_eq!(fs::read(g.custom_orig()).unwrap(), b"MZ the game's tool");
        g.restore_config_tool().unwrap();
        assert_eq!(g.config_tool(), ConfigTool::Original);
        assert!(!g.custom_orig().exists());
    }

    #[test]
    fn resolve_dest_stays_inside_game_dir() {
        let g = GameDir::new("/games/chantelise");
        assert_eq!(
            g.resolve_dest("mods/autoload/init.lua").unwrap(),
            PathBuf::from("/games/chantelise/mods/autoload/init.lua")
        );
        assert_eq!(
            g.resolve_dest("mods\\x\\a.dll").unwrap(),
            PathBuf::from("/games/chantelise/mods/x/a.dll")
        );
        assert!(g.resolve_dest("../escape").is_none());
        assert!(g.resolve_dest("/abs").is_none());
        assert!(g.resolve_dest("C:\\win").is_none());
        assert!(g.resolve_dest("").is_none());
    }
}
