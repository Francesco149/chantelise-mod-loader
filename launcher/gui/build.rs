// Embeds the loader DLL into the launcher binary when CML_EMBED_DLL points at a built d3d8.dll (the release builds:
// one file to download, and the Windows zip still works when run from inside it).  Without it the slot is empty and
// the launcher uses the d3d8.dll beside its exe — see src/platform.rs.
use std::path::PathBuf;

fn embed(var: &str, name: &str, check: fn(&[u8]) -> bool) {
    println!("cargo:rerun-if-env-changed={var}");
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap()).join(name);
    match std::env::var(var) {
        Ok(p) if !p.is_empty() => {
            println!("cargo:rerun-if-changed={p}");
            let b = std::fs::read(&p).unwrap_or_else(|e| panic!("{var}={p}: {e}"));
            assert!(b.starts_with(b"MZ") && check(&b), "{var}={p} is not the expected Windows build");
            std::fs::write(&out, b).unwrap();
        }
        _ => std::fs::write(&out, b"").unwrap(),
    }
}

fn main() {
    embed("CML_EMBED_DLL", "d3d8.dll", |b| b.windows(14).any(|w| w == b"cml_loader.cfg"));
    // CML_EMBED_WINEXE (Linux build): the Windows launcher, written into the game folder as custom.exe (Steam's
    // "Configuration Tool" launch option then opens our launcher under Proton).
    embed("CML_EMBED_WINEXE", "custom.exe", |b| b.windows(18).any(|w| w == b"cml_installed.json"));
}
