//! The simple, controller-first screen: Steam Deck Game Mode (`--gamemode`, or a gamescope session, or the game's
//! "Configuration Tool") and the first-run setup a double-click on the downloaded binary opens.  Big rows; D-pad /
//! stick move, A selects, B goes back, Left / Right change a setting; touch and mouse work too.
//!
//! Play = the real Steam game (play time, cloud, overlay as usual); the launcher closes behind it in Game Mode.
//! Modded / stock is a lasting choice: the game's own tile in the library starts the same way.  Stock parks the
//! loader (`d3d8.dll.cml-off`), so the game is untouched even if the loader itself is what broke.

use crate::pad::Pad;
use crate::platform::{self, PrefixState};
use crate::App;
use eframe::egui;
use cml_core::chanteini::{Ini, PadLayout, GAME_OPTIONS, PAD_RECOMMENDED_TEXT, SUPERSEDED};
use cml_core::download::Item;
use cml_core::gamedir::{ConfigTool, ProxyState};
use cml_core::install::{Fetcher, InstalledManifest, SETUP_REV};
use cml_core::modconfig::{ConfigValue, FieldKind};
use cml_core::steam;
use std::time::{Duration, Instant};

#[derive(Clone, PartialEq)]
pub enum Screen {
    Setup,
    Home,
    Mods,
    Settings,
    GameSettings,
    Uninstall,
    /// A message with one OK button (back to Home); `then_close` = close the launcher after it.
    Note { title: String, body: String, then_close: bool },
}

pub struct Gm {
    pub screen: Screen,
    /// Game Mode (close after Play) vs the desktop setup wizard.
    pub game_mode: bool,
    /// Focus the first row on the next frame (screen change / first pad event with nothing focused).
    pub focus_first: bool,
    /// Left / Right from the pad on the focused row (-1 / +1), consumed by Settings.
    pub lr: i32,
    /// Close the launcher at this time (after "Starting…").
    pub close_at: Option<Instant>,
    pub setup_log: Vec<String>,
    /// "Set up / repair" was asked for by hand: the loader's settings go back to the recommended ones too.
    pub repair: bool,
    /// The setup's mod list: id → install it (filled when the registry arrives, then the player's).
    pub pick: std::collections::BTreeMap<String, bool>,
}

impl Gm {
    pub fn new(screen: Screen, game_mode: bool) -> Self {
        Gm { screen, game_mode, focus_first: true, lr: 0, close_at: None, setup_log: Vec::new(), repair: false, pick: Default::default() }
    }
    fn go(&mut self, s: Screen) {
        self.screen = s;
        self.focus_first = true;
    }
}

const GOLD: egui::Color32 = egui::Color32::from_rgb(243, 214, 140);
const TEXT: egui::Color32 = egui::Color32::from_rgb(232, 230, 240);
const DIM: egui::Color32 = egui::Color32::from_rgb(160, 156, 180);
const OK: egui::Color32 = egui::Color32::from_rgb(120, 200, 120);
const WARN: egui::Color32 = egui::Color32::from_rgb(230, 160, 70);
const BG: egui::Color32 = egui::Color32::from_rgb(20, 18, 40);

/// The mods on / off switch in `cml_mods.cfg`: `cml.enabled.<id> = false` (absent = on).
pub const MOD_ENABLED_PREFIX: &str = "cml.enabled.";

/// The `cml_loader.cfg` keys the Settings screen offers (their rows come from `loader.toml`); the rest stay in the
/// full launcher.
const HANDHELD_KEYS: &[&str] = &["display", "aspect", "fps", "vsync", "pace", "even", "powersave", "bgmloop", "keepactive"];

/// A big full-width row button.
fn row(ui: &mut egui::Ui, text: &str, sub: Option<&str>, accent: bool) -> egui::Response {
    let mut job = egui::text::LayoutJob::default();
    job.append(text, 0.0, egui::TextFormat { font_id: egui::FontId::proportional(26.0), color: if accent { GOLD } else { TEXT }, ..Default::default() });
    if let Some(s) = sub {
        job.append(&format!("   {s}"), 0.0, egui::TextFormat { font_id: egui::FontId::proportional(18.0), color: DIM, ..Default::default() });
    }
    let fill = if accent { egui::Color32::from_rgb(64, 44, 96) } else { egui::Color32::from_rgb(38, 34, 64) };
    let r = ui.add_sized([ui.available_width(), 54.0], egui::Button::new(job).truncate().fill(fill).corner_radius(10.0));
    if ui.memory(|m| m.has_focus(r.id)) {
        // the controller's cursor (egui's own focus; Response::has_focus also needs OS window focus): a gold frame on the focused row
        ui.painter().rect_stroke(r.rect.expand(2.0), 12.0_f32, egui::Stroke::new(3.0_f32, GOLD), egui::StrokeKind::Outside);
    }
    r
}

impl App {
    /// Map a pad event: directions → arrow keys (egui moves focus with them), A → Enter (activates the focused
    /// widget), B → back; Left / Right go to the focused setting on the Settings screen.
    pub(crate) fn gm_pad_events(&mut self, raw: &mut egui::RawInput) {
        let mut evs: Vec<Pad> = self.pad_rx.as_ref().map(|rx| rx.try_iter().collect()).unwrap_or_default();
        let downloading = self.pending.is_some();
        let mut cancel = false;
        let Some(gm) = self.gm.as_mut() else { return };
        // the keyboard speaks the same language: Escape / Backspace = B; Left / Right change a setting
        raw.events.retain(|e| match e {
            egui::Event::Key { key: egui::Key::Escape | egui::Key::Backspace, pressed, .. } => {
                if *pressed {
                    evs.push(Pad::B);
                }
                false
            }
            egui::Event::Key { key: k @ (egui::Key::ArrowLeft | egui::Key::ArrowRight), pressed, .. } if matches!(gm.screen, Screen::Settings | Screen::GameSettings) => {
                if *pressed {
                    gm.lr = if *k == egui::Key::ArrowLeft { -1 } else { 1 };
                }
                false
            }
            _ => true,
        });
        for p in evs {
            let key = match p {
                Pad::Up => Some(egui::Key::ArrowUp),
                Pad::Down => Some(egui::Key::ArrowDown),
                Pad::Left | Pad::Right if matches!(gm.screen, Screen::Settings | Screen::GameSettings) => {
                    gm.lr = if p == Pad::Left { -1 } else { 1 };
                    None
                }
                Pad::Left => Some(egui::Key::ArrowLeft),
                Pad::Right => Some(egui::Key::ArrowRight),
                Pad::A | Pad::Start => Some(egui::Key::Enter),
                Pad::B if downloading => {
                    cancel = true;
                    None
                }
                Pad::B => {
                    match gm.screen {
                        Screen::Mods | Screen::Settings | Screen::GameSettings | Screen::Uninstall | Screen::Note { .. } => gm.go(Screen::Home),
                        // opened from Home ("Set up / repair"): back there
                        Screen::Setup if gm.game_mode => gm.go(Screen::Home),
                        _ => {}
                    }
                    None
                }
                _ => None,
            };
            if let Some(k) = key {
                for pressed in [true, false] {
                    raw.events.push(egui::Event::Key { key: k, physical_key: None, pressed, repeat: false, modifiers: Default::default() });
                }
            }
        }
        if cancel {
            self.cancel_pending();
        }
    }

    pub(crate) fn render_gamemode(&mut self, ctx: &egui::Context) {
        // Game Mode: lay out for 1280×800 and scale to the screen (the Deck's Xwayland reports scale 2, which
        // would draw everything twice as big; a docked 4K TV gets proportionally bigger text)
        if self.gm.as_ref().is_some_and(|g| g.game_mode) {
            let native = ctx.native_pixels_per_point().unwrap_or(1.0);
            let px = ctx.screen_rect().size() * ctx.pixels_per_point();
            let want = (px.x / 1280.0).min(px.y / 800.0).max(0.5);
            let zoom = want / native;
            if (ctx.zoom_factor() - zoom).abs() > 0.01 {
                ctx.set_zoom_factor(zoom);
            }
        }
        if let Some(t) = self.gm.as_ref().and_then(|g| g.close_at) {
            if Instant::now() >= t {
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            }
            ctx.request_repaint_after(Duration::from_millis(100));
        }
        let screen = self.gm.as_ref().map(|g| g.screen.clone()).unwrap_or(Screen::Home);
        // a screen change drops the old focus; whenever nothing has focus, the screen's first row takes it
        if self.gm.as_mut().is_some_and(|g| std::mem::take(&mut g.focus_first)) {
            ctx.memory_mut(|m| {
                if let Some(id) = m.focused() {
                    m.surrender_focus(id);
                }
            });
        }
        let focus_first = ctx.memory(|m| m.focused().is_none());
        if focus_first {
            ctx.request_repaint(); // the focus lands next frame: draw it
        }
        egui::TopBottomPanel::bottom("gm_hint").frame(egui::Frame::new().fill(BG).inner_margin(10.0)).show(ctx, |ui| {
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("A  select     B  back     ✚  move     ◀ ▶  change").size(17.0).color(DIM));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.add(egui::Label::new(egui::RichText::new(&self.status).size(15.0).color(DIM)).truncate());
                });
            });
        });
        egui::CentralPanel::default().frame(egui::Frame::new().fill(BG).inner_margin(egui::Margin::symmetric(60, 24))).show(ctx, |ui| {
            ui.label(egui::RichText::new("Chantelise Mods").size(38.0).color(GOLD).strong());
            ui.add_space(4.0);
            if self.pending.is_some() {
                return self.gm_progress(ui, focus_first);
            }
            match screen {
                Screen::Setup => self.gm_setup(ui, focus_first),
                Screen::Home => self.gm_home(ui, ctx, focus_first),
                Screen::Mods => self.gm_mods(ui, focus_first),
                Screen::Settings => self.gm_settings(ui, focus_first),
                Screen::GameSettings => self.gm_game_settings(ui, focus_first),
                Screen::Uninstall => self.gm_uninstall(ui, focus_first),
                Screen::Note { title, body, then_close } => {
                    ui.label(egui::RichText::new(title).size(28.0).color(TEXT));
                    ui.add_space(8.0);
                    ui.label(egui::RichText::new(body).size(20.0).color(TEXT));
                    ui.add_space(20.0);
                    let r = row(ui, "OK", None, true);
                    if focus_first {
                        r.request_focus();
                    }
                    if r.clicked() {
                        if then_close {
                            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                        } else if let Some(g) = self.gm.as_mut() {
                            g.go(Screen::Home);
                        }
                    }
                }
            }
        });
    }

    /// A download is running: what, how far, Cancel.
    fn gm_progress(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        let Some(p) = &self.pending else { return };
        ui.add_space(90.0);
        ui.label(egui::RichText::new(&p.title).size(30.0).color(TEXT));
        ui.add_space(18.0);
        let (r, _) = ui.allocate_exact_size(egui::vec2(ui.available_width(), 30.0), egui::Sense::hover());
        let paint = ui.painter();
        paint.rect_filled(r, 15.0_f32, egui::Color32::from_rgb(50, 46, 84));
        let mut full = r;
        full.set_width((r.width() * p.shown).max(r.height())); // a full round cap from the start
        paint.rect_filled(full, 15.0_f32, GOLD);
        ui.add_space(10.0);
        ui.horizontal(|ui| {
            ui.label(egui::RichText::new(p.detail()).size(19.0).color(DIM));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.label(egui::RichText::new(format!("{:.0} %", p.shown * 100.0)).size(24.0).color(GOLD));
            });
        });
        ui.add_space(26.0);
        let cancel = row(ui, "Cancel", None, false);
        if focus_first {
            cancel.request_focus();
        }
        if cancel.clicked() {
            self.cancel_pending();
        }
    }

    fn gm_state_line(&self) -> (String, egui::Color32) {
        let Some(g) = &self.game else { return ("Chantelise not found in your Steam libraries".into(), WARN) };
        let on = self.installed.iter().filter(|m| self.mod_enabled(&m.id)).count();
        match self.proxy {
            Some(ProxyState::Disabled) => ("Stock game: the loader is off".into(), WARN),
            Some(ProxyState::Installed) | Some(ProxyState::Outdated) => match platform::prefix_state(g) {
                PrefixState::NoPrefix => ("Modded — start the game once from Steam first (Proton sets up on the first start)".into(), WARN),
                _ => (format!("Modded — {on} of {} mods on", self.installed.len()), OK),
            },
            _ => ("Loader not installed — Play installs it".into(), WARN),
        }
    }

    pub(crate) fn mod_enabled(&self, id: &str) -> bool {
        !matches!(self.mods_cfg.get(&format!("{MOD_ENABLED_PREFIX}{id}")), Some("false") | Some("0") | Some("off") | Some("no"))
    }

    fn gm_home(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, focus_first: bool) {
        let (line, col) = self.gm_state_line();
        ui.label(egui::RichText::new(line).size(20.0).color(col));
        if let Some(p) = self.game.as_ref().and_then(platform::proton_line) {
            ui.label(egui::RichText::new(p).size(15.0).color(DIM));
        }
        ui.add_space(10.0);
        let stock = self.proxy == Some(ProxyState::Disabled);
        let updates = self.outdated_mods().len();
        let on = self.installed.iter().filter(|m| self.mod_enabled(&m.id)).count();
        let mods_sub = format!("{on} of {} on", self.installed.len());
        let upd_sub = if self.fetch_rx.is_some() { "checking…".to_string() } else {
            let mods = format!("{updates} mod{}", if updates == 1 { "" } else { "s" });
            match (self.launcher_update(), updates) {
                (None, 0) => "up to date".to_string(),
                (None, _) => mods,
                (Some(r), 0) => format!("mod loader {}", r.version),
                (Some(r), _) => format!("mod loader {} and {mods}", r.version),
            }
        };
        let play = row(ui, "▶  Play with mods", stock.then_some("turns the loader back on"), true);
        if focus_first {
            play.request_focus();
        }
        let play_stock = row(ui, "Play stock (no mods)", Some("if something broke"), false);
        let mods = row(ui, "Mods", Some(&mods_sub), false);
        let settings = row(ui, "Settings", Some("display, frame rate, pacing…"), false);
        let game_settings = row(ui, "Game settings", Some("the game's own options and buttons"), false);
        let orig = self.game.as_ref().and_then(platform::original_tool).is_some();
        let orig_tool = orig.then(|| row(ui, "Original configuration tool", Some("the game's own, keys and pad buttons"), false));
        let update = row(ui, "Update", Some(&upd_sub), self.launcher_update().is_some() || updates > 0);
        let repair = row(ui, "Set up / repair", Some("loader, recommended settings and mods in one go"), false);
        // (as the game's custom.exe we can't put the original back over ourselves)
        let uninstall = (!platform::as_config_tool()).then(|| row(ui, "Uninstall", Some("the game as Steam installed it"), false));
        let quit = row(ui, "Quit", None, false);
        ui.add_space(8.0);
        ui.label(
            egui::RichText::new("Your choice sticks: the game's own tile in the library starts the same way.  Hold L1 while the game starts for a one-time stock run.")
                .size(16.0)
                .color(DIM),
        );
        if play.clicked() {
            self.gm_play(ctx, false);
        }
        if play_stock.clicked() {
            self.gm_play(ctx, true);
        }
        if mods.clicked() {
            self.gm.as_mut().unwrap().go(Screen::Mods);
        }
        if settings.clicked() {
            self.gm.as_mut().unwrap().go(Screen::Settings);
        }
        if game_settings.clicked() {
            self.gm.as_mut().unwrap().go(Screen::GameSettings);
        }
        if orig_tool.is_some_and(|r| r.clicked()) {
            if let Some(g) = self.game.clone() {
                match platform::run_original_tool(&g) {
                    Ok(()) => ctx.send_viewport_cmd(egui::ViewportCommand::Close),
                    Err(e) => self.note("Couldn't start it", format!("{e:#}"), false),
                }
            }
        }
        if update.clicked() {
            self.gm_update();
        }
        if repair.clicked() {
            let gm = self.gm.as_mut().unwrap();
            gm.repair = true;
            gm.setup_log.clear();
            gm.pick.clear();
            gm.go(Screen::Setup);
        }
        if uninstall.is_some_and(|r| r.clicked()) {
            self.gm.as_mut().unwrap().go(Screen::Uninstall);
        }
        if quit.clicked() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
    }

    fn gm_uninstall(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        ui.label(egui::RichText::new("Uninstall — your saves are not touched").size(20.0).color(TEXT));
        ui.add_space(8.0);
        let back = row(ui, "Back", None, true);
        if focus_first {
            back.request_focus();
        }
        let keep = row(ui, "Remove the mod loader", Some("mods and settings stay in the game folder for another time"), false);
        let all = row(ui, "Remove everything", Some("the loader, all mods and their settings"), false);
        if back.clicked() {
            self.gm.as_mut().unwrap().go(Screen::Home);
        }
        if keep.clicked() || all.clicked() {
            let log = self.run_uninstall(all.clicked());
            let ok = !log.iter().any(|l| l.starts_with('✗'));
            let mut body = log.join("\n");
            if !cfg!(windows) {
                body += &format!("\n\n“{}” stays in your library until you remove it there (Options → Manage); it can install the mods again.", platform::SHORTCUT_NAME);
            }
            self.note(if ok { "Chantelise is as Steam installed it" } else { "Not everything worked" }, body, false);
        }
    }

    /// Take the loader out again (`purge`: mods, settings and logs too); one line per step.
    pub(crate) fn run_uninstall(&mut self, purge: bool) -> Vec<String> {
        let Some(g) = self.game.clone() else { return vec!["✗ Chantelise not found".into()] };
        if steam::game_running() {
            return vec!["✗ the game is running — quit it and try again".into()];
        }
        let mut log = Vec::new();
        let mut step = |what: &str, r: anyhow::Result<()>| log.push(match r {
            Ok(()) => format!("✓ {what}"),
            Err(e) => format!("✗ {what}: {}", platform::plain(&e)),
        });
        step("mod loader removed (d3d8.dll)", self.proxy_installer().uninstall(&g));
        step("the game's own Configuration Tool is back", g.restore_config_tool());
        if let Some(app) = steam::app_of(&g.root).filter(|a| a.user_reg().is_file()) {
            step("Proton setting removed", steam::set_override(&app.user_reg(), false).map(|_| ()));
        }
        if purge {
            step("mods and settings removed", cml_core::install::purge(&g, &mut self.manifest));
        }
        self.use_game_dir();
        for l in &log {
            platform::log(&format!("uninstall: {l}"));
        }
        log
    }

    fn note(&mut self, title: &str, body: String, then_close: bool) {
        match self.gm.as_mut() {
            Some(g) => g.go(Screen::Note { title: title.into(), body, then_close }),
            None => self.status = format!("{title}: {}", body.replace('\n', "  ·  ")), // the full launcher's Update
        }
    }

    /// Play modded / stock.
    fn gm_play(&mut self, ctx: &egui::Context, stock: bool) {
        let Some(g) = self.game.clone() else {
            return self.note("Chantelise not found", "Install it in Steam (any library, SD card too), then open Chantelise Mods again.".into(), false);
        };
        if steam::game_running() {
            return self.note("The game is running", "Quit it first.".into(), false);
        }
        let pi = self.proxy_installer();
        let r = if stock {
            pi.set_stock(&g, true)
        } else {
            pi.install(&g).map(|_| ()).and_then(|_| platform::ensure_override(&g).map(|_| ()))
        };
        self.proxy = self.detect_proxy();
        if let Err(e) = r {
            return self.note("Couldn't prepare the game", platform::plain(&e), false);
        }
        let first_run = !stock && platform::prefix_state(&g) == PrefixState::NoPrefix;
        match platform::launch(&g, &self.game_exe) {
            Ok(msg) => {
                platform::log(&format!("play ({}): {msg}", if stock { "stock" } else { "modded" }));
                self.status = msg;
                if first_run {
                    let close = self.gm.as_ref().is_some_and(|x| x.game_mode);
                    return self.note(
                        "First start on this device",
                        "Proton is setting the game up, so this first run has no mods.\nQuit the game, then press Play here again: the mods load from then on.".into(),
                        close,
                    );
                }
                if let Some(gm) = self.gm.as_mut() {
                    if gm.game_mode {
                        gm.close_at = Some(Instant::now() + Duration::from_millis(1500));
                    }
                }
                self.status = format!("starting Chantelise {}…", if stock { "stock" } else { "with mods" });
                ctx.request_repaint();
            }
            Err(e) => self.note("Couldn't start the game", format!("{e:#}"), false),
        }
    }

    /// Mods that have a newer version: `(id, version)`.
    fn outdated_mods(&self) -> Vec<(String, String)> {
        self.installed.iter().filter_map(|m| self.latest_available(&m.id).filter(|v| crate::newer(v, &m.version)).map(|v| (m.id.clone(), v))).collect()
    }

    /// Update: every newer mod, the launcher and the loader.  Downloads first (gm_progress), then
    /// [`Self::apply_update`].
    pub(crate) fn gm_update(&mut self) {
        if self.fetch_rx.is_some() {
            self.status = "still checking the mod list…".into();
            return;
        }
        if self.catalog.iter().all(|s| s.result.is_err()) {
            self.begin_fetch(); // offline at the start, maybe not any more
            return self.note("The mod list couldn't be loaded", "Check the internet connection, then try Update again.".into(), false);
        }
        if steam::game_running() {
            return self.note("The game is running", "Quit it first.".into(), false);
        }
        let mut items = Vec::new();
        for (id, v) in self.outdated_mods() {
            items.extend(self.items_for(&id, &v));
        }
        if let Some(f) = self.launcher_update().and_then(|r| r.linux) {
            items.push(Item { label: "mod loader".into(), url: f.url, sha256: f.sha256, size: f.size });
        }
        if items.is_empty() {
            let mut lines = self.refresh_loader();
            let title = if lines.is_empty() { "Up to date" } else { "Updated" };
            lines.push("The mod loader and every installed mod are at their latest version.".into());
            return self.note(title, lines.join("\n"), false);
        }
        self.begin_download("Updating", items, crate::Then::Update);
    }

    /// The downloads are here: mods, then the launcher, which restarts as the new one ([`Self::finish_update`]).
    pub(crate) fn apply_update(&mut self) {
        let mut done = Vec::new();
        for (id, v) in self.outdated_mods() {
            self.do_install(&id, &v, Default::default());
            let ok = self.manifest.get(&id).is_some_and(|m| m.version == v);
            done.push(if ok { format!("✓ {id} {v}") } else { format!("✗ {id}: {}", self.status) });
        }
        if let Some(r) = self.launcher_update() {
            let bytes = r.linux.as_ref().zip(self.fetched.as_ref()).map(|(f, got)| got.fetch(&f.url));
            let put = bytes.unwrap_or_else(|| Err(anyhow::anyhow!("not downloaded"))).and_then(|b| platform::replace_installed(&b));
            match put {
                Ok(()) => {
                    platform::log(&format!("launcher {} -> {}: restarting", env!("CARGO_PKG_VERSION"), r.version));
                    done.push(format!("✓ mod loader and launcher {}", r.version));
                    let e = platform::restart(&done.join("\n"));
                    done.push(format!("✗ {e:#} — open Chantelise Mods again"));
                }
                Err(e) => done.push(format!("✗ mod loader {}: {e:#}", r.version)),
            }
        }
        self.finish_update(done.join("\n"));
    }

    /// The end of an update (after the restart, when the launcher was part of it): this launcher's loader goes into the
    /// game folder, then the result.
    pub(crate) fn finish_update(&mut self, lines: String) {
        let mut lines: Vec<String> = lines.lines().map(str::to_owned).collect();
        lines.extend(self.refresh_loader());
        for l in &lines {
            platform::log(&format!("update: {l}"));
        }
        let bad = lines.iter().any(|l| l.starts_with('✗'));
        self.note(if bad { "Not everything could be updated" } else { "Updated" }, lines.join("\n"), false);
    }

    /// Put this launcher's loader where an older one is (a newer one stays; stock mode and unmodded folders too), and
    /// refresh our copy that stands in for the Configuration Tool.
    fn refresh_loader(&mut self) -> Vec<String> {
        let mut out = Vec::new();
        let Some(g) = self.game.clone() else { return out };
        let pi = self.proxy_installer();
        if matches!(pi.detect(&g), Ok(ProxyState::Outdated)) {
            out.push(match pi.install(&g) {
                Ok(_) => format!("✓ mod loader {}", env!("CARGO_PKG_VERSION")),
                Err(e) => format!("✗ mod loader: {e:#}"),
            });
        }
        // (Linux only: the embedded Windows build is this release's; a Windows launcher may be an older copy)
        if !cfg!(windows) && g.config_tool() == ConfigTool::Ours {
            if let Some(Err(e)) = platform::config_tool_bytes().map(|b| g.install_config_tool(&b)) {
                out.push(format!("✗ Configuration Tool: {e:#}"));
            }
        }
        self.proxy = self.detect_proxy();
        out
    }

    fn gm_mods(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        ui.label(egui::RichText::new("Mods — A turns one on / off (applies at the next start)").size(20.0).color(TEXT));
        ui.add_space(10.0);
        let rows: Vec<(String, String, String)> = self
            .installed
            .iter()
            .map(|m| (m.id.clone(), m.manifest.as_ref().map(|x| x.name.clone()).unwrap_or_else(|| m.id.clone()), m.version.clone()))
            .collect();
        let mut flip: Option<String> = None;
        let mut back_clicked = false;
        egui::ScrollArea::vertical().show(ui, |ui| {
            for (i, (id, name, ver)) in rows.iter().enumerate() {
                let on = self.mod_enabled(id);
                let label = format!("{}  {name}", if on { "●" } else { "○" });
                let r = row(ui, &label, Some(&format!("v{ver}  {}", if on { "on" } else { "off" })), on);
                if focus_first && i == 0 {
                    r.request_focus();
                }
                if ui.memory(|m| m.has_focus(r.id)) {
                    r.scroll_to_me(None);
                }
                if r.clicked() {
                    flip = Some(id.clone());
                }
            }
            if rows.is_empty() {
                ui.label(egui::RichText::new("No mods installed. Set up / repair installs the recommended ones; the full launcher has them all.").size(17.0).color(DIM));
            }
            let back = row(ui, "Back", None, false);
            if focus_first && rows.is_empty() {
                back.request_focus();
            }
            back_clicked = back.clicked();
        });
        if back_clicked {
            self.gm.as_mut().unwrap().go(Screen::Home);
        }
        if let Some(id) = flip {
            let key = format!("{MOD_ENABLED_PREFIX}{id}");
            if self.mod_enabled(&id) {
                self.mods_cfg.set(&key, "false");
            } else {
                self.mods_cfg.remove(&key);
            }
            self.save_mods_cfg();
        }
    }

    fn gm_settings(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        ui.label(egui::RichText::new("Settings — ◀ ▶ or A to change (applies at the next start)").size(20.0).color(TEXT));
        ui.add_space(8.0);
        let lr = self.gm.as_mut().map(|g| std::mem::take(&mut g.lr)).unwrap_or(0);
        let fields: Vec<_> = self.loader_schema.config.iter().filter(|f| HANDHELD_KEYS.contains(&f.key.as_str())).cloned().collect();
        let mut changed = false;
        let mut back = false;
        egui::ScrollArea::vertical().show(ui, |ui| {
            for (i, f) in fields.iter().enumerate() {
                let label = f.label.clone().unwrap_or_else(|| f.key.clone());
                let cur = f.current(&self.loader_cfg, "");
                let shown = match f.kind {
                    FieldKind::Bool => (if cur.as_bool() { "on" } else { "off" }).to_string(),
                    _ => cur.clone().into_text(),
                };
                let r = row(ui, &format!("{label}   ◀ {shown} ▶"), None, false);
                if focus_first && i == 0 {
                    r.request_focus();
                }
                let focused = ui.memory(|m| m.has_focus(r.id));
                if focused {
                    r.scroll_to_me(None);
                }
                let step = if r.clicked() { 1 } else if focused { lr } else { 0 };
                if step == 0 {
                    continue;
                }
                let next = match f.kind {
                    FieldKind::Bool => Some(ConfigValue::Bool(!cur.as_bool())),
                    FieldKind::Text if !f.values.is_empty() => {
                        let s = cur.into_text();
                        let at = f.values.iter().position(|v| *v == s).map_or(0, |p| p as i32);
                        Some(ConfigValue::Text(f.values[(at + step).rem_euclid(f.values.len() as i32) as usize].clone()))
                    }
                    _ => None,
                };
                if let Some(v) = next {
                    f.store(&mut self.loader_cfg, "", v);
                    changed = true;
                }
            }
            back = row(ui, "Back", None, false).clicked();
        });
        if back {
            self.gm.as_mut().unwrap().go(Screen::Home);
        }
        if changed {
            self.save_loader_cfg();
        }
    }

    /// The Configuration Tool's options that still matter (chante.ini); the superseded ones listed below.
    fn gm_game_settings(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        ui.label(egui::RichText::new("Game settings — ◀ ▶ or A to change (applies at the next start)").size(20.0).color(TEXT));
        ui.add_space(8.0);
        let lr = self.gm.as_mut().map(|g| std::mem::take(&mut g.lr)).unwrap_or(0);
        let ini = self.game.as_ref().map(|g| (g.ini_path(), Ini::load(&g.ini_path())));
        let Some((path, Ok(mut ini))) = ini else {
            ui.label(egui::RichText::new("chante.ini wasn't found in the game folder.").size(19.0).color(WARN));
            let back = row(ui, "Back", None, false);
            if focus_first {
                back.request_focus();
            }
            if back.clicked() {
                self.gm.as_mut().unwrap().go(Screen::Home);
            }
            return;
        };
        let mut changed = false;
        let mut back = false;
        egui::ScrollArea::vertical().show(ui, |ui| {
            let lay = ini.pad_layout();
            let (title, sub) = match lay {
                PadLayout::Recommended => ("●  Recommended buttons", PAD_RECOMMENDED_TEXT),
                PadLayout::BuiltIn => ("○  Recommended buttons", "off: the game's defaults (pause on LB)"),
                PadLayout::Custom => ("○  Recommended buttons", "off: your own layout (A = replace it)"),
            };
            let r = row(ui, title, Some(sub), lay == PadLayout::Recommended);
            if focus_first {
                r.request_focus();
            }
            if ui.memory(|m| m.has_focus(r.id)) {
                r.scroll_to_me(None);
            }
            if r.clicked() && lay != PadLayout::Recommended {
                ini.set_recommended_pad();
                changed = true;
            }
            for o in GAME_OPTIONS {
                let at = ini.choice(o);
                let r = row(ui, &format!("{}   ◀ {} ▶", o.label, o.choices[at].0), None, false);
                let focused = ui.memory(|m| m.has_focus(r.id));
                if focused {
                    r.scroll_to_me(None);
                }
                let step = if r.clicked() { 1 } else if focused { lr } else { 0 };
                if step != 0 {
                    ini.set_choice(o, (at as i32 + step).rem_euclid(o.choices.len() as i32) as usize);
                    changed = true;
                }
            }
            ui.add_space(8.0);
            ui.label(egui::RichText::new("Handled by the mod loader instead:").size(17.0).color(DIM));
            for (what, where_) in SUPERSEDED {
                ui.label(egui::RichText::new(format!("{what} → {where_}")).size(16.0).color(DIM));
            }
            back = row(ui, "Back", None, false).clicked();
        });
        if back {
            self.gm.as_mut().unwrap().go(Screen::Home);
        }
        if changed {
            self.status = if steam::game_running() {
                "quit the game first (it rewrites chante.ini when it exits)".into()
            } else {
                match ini.save(&path) { Ok(()) => "saved chante.ini".into(), Err(e) => format!("{e:#}") }
            };
        }
    }

    /// Out of the setup: Home in Game Mode, else the full launcher.
    fn leave_setup(&mut self) {
        match self.gm.as_mut() {
            Some(g) if g.game_mode => g.go(Screen::Home),
            _ => self.gm = None,
        }
    }

    /// First run (the downloaded binary double-clicked): one button does the whole install.
    fn gm_setup(&mut self, ui: &mut egui::Ui, focus_first: bool) {
        let log = self.gm.as_ref().map(|g| g.setup_log.clone()).unwrap_or_default();
        if !log.is_empty() {
            return self.gm_setup_done(ui, focus_first, &log);
        }
        let Some(g) = self.game.clone() else {
            ui.label(egui::RichText::new("Chantelise wasn't found in your Steam libraries. Install it in Steam first, or show where it is.").size(19.0).color(WARN));
            ui.add_space(12.0);
            let pick = row(ui, "Choose the game folder…", Some("the one with chantelise.exe"), true);
            if focus_first {
                pick.request_focus();
            }
            let full = row(ui, "Open the full launcher", None, false);
            if pick.clicked() {
                if let Some(d) = rfd::FileDialog::new().set_title("The Chantelise folder").pick_folder() {
                    if d.join(steam::GAME_EXE).is_file() {
                        self.game_path = platform::path_str(&d);
                        self.game_exe = steam::GAME_EXE.into();
                        self.use_game_dir();
                    } else {
                        self.status = format!("no chantelise.exe in {}", d.display());
                    }
                }
            }
            if full.clicked() {
                self.gm = None;
            }
            return;
        };
        let busy = self.fetch_rx.is_some();
        let game_mode = self.gm.as_ref().is_some_and(|g| g.game_mode);
        let cands = self.setup_candidates();
        if let Some(gm) = self.gm.as_mut() {
            for (id, _, _, on) in &cands {
                gm.pick.entry(id.clone()).or_insert(*on);
            }
        }
        ui.label(egui::RichText::new(format!("Found Chantelise: {}", g.root.display())).size(17.0).color(OK));
        let heal = self.setup_resets();
        let mut lines: Vec<&str> = vec!["This installs the mod loader and the mods picked below. Your saves are not touched."];
        if heal {
            lines.push("An earlier mod setup is here: it is updated and its settings go back to the recommended ones (a backup is kept).");
        }
        if !cfg!(windows) {
            lines.push("It also adds “Chantelise Mods” to Steam (open that in Game Mode) and makes Steam's Configuration Tool open it.");
        }
        for l in lines {
            ui.label(egui::RichText::new(l).size(17.0).color(TEXT));
        }
        ui.add_space(10.0);
        let go = ui
            .add_enabled_ui(!busy, |ui| row(ui, if busy { "Loading the mod list…" } else if heal { "Update and repair" } else { "Install Chantelise Mods" }, None, true))
            .inner;
        if focus_first {
            go.request_focus();
        }
        let mut flip: Option<String> = None;
        let mut skip = false;
        egui::ScrollArea::vertical().show(ui, |ui| {
            for (id, name, about, _) in &cands {
                let on = self.gm.as_ref().is_some_and(|g| g.pick.get(id).copied().unwrap_or(false));
                let r = row(ui, &format!("{}  {name}", if on { "●" } else { "○" }), Some(about), false);
                if ui.memory(|m| m.has_focus(r.id)) {
                    r.scroll_to_me(None);
                }
                if r.clicked() {
                    flip = Some(id.clone());
                }
            }
            if !busy && cands.is_empty() {
                let failed = self.catalog.iter().all(|s| s.result.is_err());
                let why = if failed { "The mod list couldn't be loaded (no internet?)." } else { "No mods are released yet." };
                ui.label(egui::RichText::new(format!("{why} The loader is installed anyway; run this again later for the mods.")).size(17.0).color(WARN));
            }
            // the full launcher needs a pointer: in Game Mode the way out is Home
            skip = row(ui, if game_mode { "Back" } else { "Skip — open the full launcher" }, None, false).clicked();
        });
        if let (Some(id), Some(g)) = (flip, self.gm.as_mut()) {
            let v = g.pick.get(&id).copied().unwrap_or(false);
            g.pick.insert(id, !v);
        }
        if go.clicked() {
            let items = self.setup_items();
            self.begin_download("Installing", items, crate::Then::Setup); // then run_setup
        }
        if skip {
            self.leave_setup();
        }
    }

    /// The setup ran: its result, then Play.
    fn gm_setup_done(&mut self, ui: &mut egui::Ui, focus_first: bool, log: &[String]) {
        let bad = log.iter().any(|l| l.starts_with('✗'));
        ui.label(egui::RichText::new(if bad { "Not everything worked" } else { "Ready to play" }).size(26.0).color(if bad { WARN } else { OK }));
        ui.add_space(6.0);
        let play = row(ui, "▶  Play", Some(if self.proxy != Some(ProxyState::Installed) { "without mods: the loader isn't in the game folder" } else if cfg!(windows) { "from now on starting the game from Steam works the same" } else { "through Steam" }), true);
        if focus_first {
            play.request_focus();
        }
        let game_mode = self.gm.as_ref().is_some_and(|g| g.game_mode);
        let close = row(ui, if game_mode { "Back" } else { "Close" }, None, false);
        let full = !game_mode && row(ui, "Open the full launcher", Some("all mods, every setting"), false).clicked();
        ui.add_space(8.0);
        egui::ScrollArea::vertical().show(ui, |ui| {
            for l in log {
                let col = if l.starts_with('✗') { WARN } else { DIM };
                ui.label(egui::RichText::new(l).size(15.0).color(col));
            }
        });
        if play.clicked() {
            let ctx = ui.ctx().clone();
            self.gm_play(&ctx, false);
            if let Some(g) = self.gm.as_mut() {
                if !matches!(g.screen, Screen::Note { .. }) {
                    g.close_at = Some(Instant::now() + Duration::from_millis(2500)); // set up and playing: done here
                }
            }
        }
        if close.clicked() {
            if game_mode {
                self.leave_setup();
            } else {
                ui.ctx().send_viewport_cmd(egui::ViewportCommand::Close);
            }
        }
        if full {
            self.gm = None;
        }
    }

    /// Whether the setup puts the loader settings back to the recommended ones: "Set up / repair" asked for by hand
    /// on an install that is there.
    fn setup_resets(&self) -> bool {
        self.gm.as_ref().is_some_and(|x| x.repair) && self.game.as_ref().is_some_and(|g| g.d3d8_dll().exists() && g.cml_loader_cfg().exists())
    }

    /// The mods the setup offers: `(id, name, what it is, picked)` — every released mod of the sources that needs no file
    /// from the player.  Picked: what the player has on; else the ones the registry recommends (`"default": true`),
    /// unless left out / removed after an earlier setup.
    fn setup_candidates(&self) -> Vec<(String, String, String, bool)> {
        let man = self.game.as_ref().map(|g| InstalledManifest::load(g).unwrap_or_default()).unwrap_or_default();
        let mut out: Vec<(String, String, String, bool)> = Vec::new();
        for reg in self.catalog.iter().filter_map(|s| s.result.as_ref().ok()) {
            for m in &reg.mods {
                let Some(v) = m.latest() else { continue };
                let user_file = v.files.iter().any(|f| matches!(f, cml_core::registry::FileSpec::UserSupplied { .. }));
                if user_file || out.iter().any(|o| o.0 == m.id) {
                    continue;
                }
                let on = if man.is_installed(&m.id) { self.mod_enabled(&m.id) } else { !man.offered.contains(&m.id) && m.recommended };
                let about = m.description.split(['.', ':']).next().unwrap_or("").trim();
                let about = if about.chars().count() > 72 { about.chars().take(70).collect::<String>() + "…" } else { about.to_owned() };
                out.push((m.id.clone(), m.name.clone(), about, on));
            }
        }
        out
    }

    /// The mods the setup installs: the ones picked on its screen (the CLI: the screen's defaults).
    fn setup_picks(&self, cands: &[(String, String, String, bool)]) -> Vec<String> {
        let pick = self.gm.as_ref().map(|g| &g.pick);
        cands.iter().filter(|c| pick.and_then(|p| p.get(&c.0).copied()).unwrap_or(c.3)).map(|c| c.0.clone()).collect()
    }

    /// What [`Self::run_setup`] will need from the net.
    fn setup_items(&self) -> Vec<Item> {
        if steam::game_running() {
            return Vec::new(); // the setup says so
        }
        let mut items = Vec::new();
        for id in self.setup_picks(&self.setup_candidates()) {
            let Some(v) = self.latest_available(&id) else { continue };
            if self.manifest.get(&id).is_none_or(|h| crate::newer(&v, &h.version)) {
                items.extend(self.items_for(&id, &v));
            }
        }
        items
    }

    /// The whole install, step by step; each line reports one step (`cli`: also printed).
    pub(crate) fn run_setup(&mut self, cli: bool) -> Vec<String> {
        let log = self.run_setup_steps();
        for l in &log {
            if cli {
                println!("{l}");
            }
            platform::log(&format!("setup: {l}"));
        }
        log
    }

    fn run_setup_steps(&mut self) -> Vec<String> {
        let mut log: Vec<String> = Vec::new();
        let Some(g) = self.game.clone() else {
            return vec!["✗ Chantelise not found (install it in Steam)".into()];
        };
        if steam::game_running() {
            return vec!["✗ the game is running — quit it and try again".into()];
        }
        if platform::loader_dll().is_none() {
            return vec!["✗ this launcher build carries no loader (d3d8.dll)".into()];
        }
        // the mods: the ones picked on the setup screen (the CLI: the screen's defaults)
        let cands = self.setup_candidates();
        let defaults = self.setup_picks(&cands);
        let picks = self.gm.as_ref().map(|g| g.pick.clone()).unwrap_or_default();
        let reset = self.setup_resets();
        // 1. loader
        let had_chain = g.chain_dll().exists();
        if let Err(e) = self.proxy_installer().install(&g) {
            return vec![format!("✗ loader: {}", platform::plain(&e))];
        }
        log.push(format!("✓ mod loader installed ({})", g.d3d8_dll().display()));
        if !had_chain && g.chain_dll().exists() {
            log.push("! another d3d8.dll was there: kept as d3d8_chain.dll (Uninstall puts it back)".into());
        }
        self.proxy = self.detect_proxy();
        // 2. loader settings: back to the recommended ones on a repair; the defaults when there are none
        if reset {
            match cml_core::install::reset_loader_settings(&g) {
                Ok(true) => log.push("✓ recommended settings (the old ones: cml_loader.cfg.bak)".into()),
                Ok(false) => {}
                Err(e) => log.push(format!("✗ settings: {e:#}")),
            }
        }
        match platform::write_default_cfg(&g) {
            Ok(true) => log.push("✓ first settings (cml_loader.cfg)".into()),
            Ok(false) => {}
            Err(e) => log.push(format!("✗ cml_loader.cfg: {e:#}")),
        }
        self.use_game_dir();
        if self.catalog.iter().all(|s| s.result.is_err()) {
            let why = self.catalog.iter().filter_map(|s| s.result.as_ref().err()).next().cloned().unwrap_or_else(|| "no source".into());
            log.push(format!("! the mod list couldn't be loaded ({why}) — the loader is set up, mods later from Set up / repair"));
        }
        // 3. mods (never a downgrade)
        for id in &defaults {
            let have = self.manifest.get(id).map(|m| m.version.clone());
            let latest = self.latest_available(id);
            if let Some(h) = &have {
                if !latest.as_deref().is_some_and(|l| crate::newer(l, h)) {
                    continue; // installed, nothing newer
                }
            }
            self.do_install(id, latest.as_deref().unwrap_or(""), Default::default());
            let now = self.manifest.get(id).map(|m| m.version.clone());
            log.push(match (&have, &now) {
                (_, Some(v)) if now != have => format!("✓ {id} {v}"),
                _ => format!("✗ {id}: {}", self.status),
            });
        }
        // a mod that is there but not picked: off; picked but switched off: on again
        let mut cfg_changed = false;
        for c in cands.iter().filter(|c| self.manifest.is_installed(&c.0)) {
            let key = format!("{MOD_ENABLED_PREFIX}{}", c.0);
            let on = picks.get(&c.0).copied().unwrap_or(c.3);
            if on != self.mod_enabled(&c.0) {
                if on {
                    self.mods_cfg.remove(&key);
                } else {
                    self.mods_cfg.set(&key, "false");
                }
                cfg_changed = true;
                log.push(format!("✓ {} {}", c.0, if on { "on" } else { "off" }));
            }
        }
        if cfg_changed {
            self.save_mods_cfg();
        }
        // done here: remembered, so the setup doesn't come back by itself
        self.manifest.setup_rev = SETUP_REV;
        for c in &cands {
            if !self.manifest.offered.contains(&c.0) {
                self.manifest.offered.push(c.0.clone());
            }
        }
        if let Err(e) = self.manifest.save(&g) {
            log.push(format!("✗ {e:#}"));
        }
        // 4. controller
        match platform::recommend_pad(&g) {
            Ok(Some(m)) => log.push(m),
            Ok(None) => {}
            Err(e) => log.push(format!("✗ chante.ini: {e:#}")),
        }
        if cfg!(windows) {
            return log; // the game starts from Steam as before; this exe stays where the player keeps it
        }
        // 5. Linux / Steam Deck
        match platform::ensure_override(&g) {
            Ok(PrefixState::On) => log.push("✓ Proton told to load the mod loader (user.reg)".into()),
            Ok(PrefixState::NoPrefix) => log.push("! start the game once from Steam (Proton sets up on the first start), then use Chantelise Mods".into()),
            Ok(_) => {}
            Err(e) => log.push(format!("✗ Proton override: {e:#}")),
        }
        match platform::config_tool_bytes().map(|b| g.install_config_tool(&b)) {
            Some(Ok(())) => log.push("✓ Steam's “Configuration Tool” now opens Chantelise Mods (the original is kept)".into()),
            Some(Err(e)) => log.push(format!("✗ Configuration Tool: {e:#}")),
            None => {}
        }
        match platform::self_install() {
            Ok(p) => log.push(format!("✓ launcher installed ({})", p.display())),
            Err(e) => log.push(format!("✗ launcher copy: {e:#}")),
        }
        match platform::add_desktop_entry() {
            Ok(Some(p)) => log.push(format!("✓ menu entry “{}” ({})", platform::SHORTCUT_NAME, p.display())),
            Ok(None) => {}
            Err(e) => log.push(format!("✗ menu entry: {e:#}")),
        }
        match platform::add_steam_shortcut() {
            Ok((user, id)) => log.push(if platform::on_deck() {
                format!("✓ added to Steam — Return to Gaming Mode: “{}” is in your library (Non-Steam)", platform::SHORTCUT_NAME)
            } else {
                format!("✓ added to Steam as “{}” (shortcut {id}, {}; shows after Steam restarts)", platform::SHORTCUT_NAME, user.display())
            }),
            Err(e) => log.push(format!("✗ Steam shortcut: {e:#}")),
        }
        log
    }
}

/// The setup screen opens by itself: on Linux when the downloaded copy (not the installed one) starts — a first install,
/// or a newer download that refreshes the loader and the launcher; on Windows when a game folder needs it
/// (`platform::windows_needs_setup`).  "Skip" opens the full launcher.
pub fn needs_setup() -> bool {
    if cfg!(windows) {
        platform::windows_needs_setup()
    } else {
        !platform::running_installed()
    }
}
