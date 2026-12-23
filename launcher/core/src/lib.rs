//! cml-core — the Chantelise mod-loader launcher's engine (plumbing; GUI-free).
//!
//! Modules mirror `launcher/DESIGN.md` "Architecture (modules)". Everything here is pure
//! logic — unit-tested and runnable on Linux — so the eframe GUI (`cml-gui`) can stay a
//! thin layer on top, and the Windows cross-toolchain is only needed for that GUI.
//!
//! | module | DESIGN module | does |
//! |---|---|---|
//! | [`registry`] | registry | parse / validate / merge a source's `registry.json` (the pkg-mgr contract) |
//! | [`verify`]   | install  | sha256 integrity — every download checked against the trusted registry |
//! | [`modconfig`]| config   | parse a mod's `mod.toml [config]` SCHEMA (the generic settings editor) |
//! | [`cfg`]      | gamedir  | the loader's flat `cml_mods.cfg` / `cml_loader.cfg`, byte-compatible |
//! | [`gamedir`]  | gamedir  | locate/validate the install + the `d3d8.dll` proxy (+ the Configuration Tool) |
//! | [`install`]  | install  | resolve a version's files → download + sha256-verify → place; installed manifest |
//! | [`download`] | install  | background downloads with progress |
//! | [`steam`]    | platform | Steam libraries, Proton's DLL override, shortcuts.vdf (Linux / Deck) |
//! | [`chanteini`]| config   | `chante.ini`: the game's own options and controller layout |

pub mod cfg;
pub mod chanteini;
pub mod download;
pub mod gamedir;
pub mod install;
pub mod launcher_cfg;
pub mod modconfig;
pub mod registry;
pub mod steam;
pub mod verify;
