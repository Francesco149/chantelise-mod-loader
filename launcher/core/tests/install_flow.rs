//! The whole path on small fixtures (`tests/fixtures/`): registry → the recommended mod → download + verify + place →
//! its settings schema → the bundled `loader.toml`.

use cml_core::cfg::KvFile;
use cml_core::gamedir::GameDir;
use cml_core::install::{self, Fetcher, InstalledManifest};
use cml_core::modconfig::{ConfigValue, ModManifest};
use cml_core::registry::Registry;
use std::path::PathBuf;

fn fixture(p: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures").join(p)
}

struct Files;
impl Fetcher for Files {
    fn fetch(&self, url: &str) -> anyhow::Result<Vec<u8>> {
        Ok(std::fs::read(fixture("mods/hello").join(url))?)
    }
}

#[test]
fn installs_the_recommended_mod_and_reads_its_settings() {
    let sha = cml_core::verify::sha256_hex_file(&fixture("mods/hello/mod.toml")).unwrap();
    let text = std::fs::read_to_string(fixture("registry.json")).unwrap().replace("@MOD_TOML@", &sha);
    let reg = Registry::from_json_str(&text).unwrap();
    assert_eq!(reg.launcher.as_ref().unwrap().version, "0.1.0");
    let picked: Vec<_> = reg.mods.iter().filter(|m| m.recommended).collect();
    assert_eq!(picked.len(), 1);

    let td = tempfile::tempdir().unwrap();
    let g = GameDir::new(td.path());
    let mut manifest = InstalledManifest::default();
    let m = picked[0];
    install::install_version(&g, &Files, Some(&reg.source.name), m, m.latest().unwrap(), &Default::default(), &mut manifest).unwrap();
    assert!(InstalledManifest::load(&g).unwrap().is_installed("hello"));

    let schema = ModManifest::from_path(g.mods_dir().join("hello/mod.toml")).unwrap();
    assert_eq!(schema.field("colour").unwrap().values, ["red", "blue"]);
    let mut kv = KvFile::new();
    schema.field("every").unwrap().store(&mut kv, "hello", ConfigValue::Int(900));
    assert_eq!(kv.get("hello.every"), Some("900"));

    install::remove_mod(&g, "hello", &mut manifest).unwrap();
    assert!(!g.mods_dir().join("hello/mod.toml").exists());
}

#[test]
fn the_bundled_loader_schema_parses() {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../loader.toml");
    let m = ModManifest::from_path(&p).unwrap();
    for key in ["enabled", "display", "aspect", "vsync", "pace", "powersave", "bgmloop", "keepactive", "safeboot"] {
        assert!(m.field(key).is_some(), "loader.toml lacks {key}");
    }
}
