# launcher/ — Chantelise Mods (the package-manager launcher)

One binary (Rust + egui; Windows and Linux / Steam Deck) that finds the game, installs / updates / removes mods from
registries (`Francesco149/chantelise-mods` `registry.json` by default; every file sha256-pinned), edits mod settings
(`mod.toml [config]` -> `cml_mods.cfg`), the loader's own (`../loader.toml` -> `cml_loader.cfg`) and the game's
(`chante.ini`), puts the loader (`d3d8.dll`) beside the exe and starts the game.  From `../sotes-mod-loader/launcher`
0.2.3 plus the Recettear launcher's d3d8 proxy, Configuration Tool and game-ini page; history: [DESIGN.md](DESIGN.md).

- `core/` = `cml-core`: registry, download, verify, mod config schema, cfg files, `chante.ini`, game dir + proxy,
  install, Steam.  Tests: `nix develop .#launcher --command cargo test --manifest-path launcher/Cargo.toml`
- `gui/` = `cml-gui` -> `chantelise-launcher(.exe)`; art: `gui/assets/make_art.py` (Pillow, no game art).
- Builds and the release bundle: `tools/release.py` (run cargo under `nix-lab/utils/cap-run.sh`).
  Embeds: `CML_EMBED_DLL` (the loader; both targets), `CML_EMBED_WINEXE` (Linux: the Windows launcher for custom.exe).

## Behaviour
- Modes: a downloaded copy (Linux), or a game folder that needs it (Windows), opens the one-button **setup**
  (`--setup [--game DIR] [--registry URL|PATH]` = the same without a window); `--gamemode` (the Steam shortcut), a
  gamescope session or running as `custom.exe` = the controller-first screen; else the full launcher (`--full`).
  `--smoke` = a headless report (`--game --registry --install a,b --proxy --launch`).
- Proxy: a foreign `d3d8.dll` -> `d3d8_chain.dll` (back on uninstall); stock mode parks ours as `d3d8.dll.cml-off`.
  A loader is known by the string `cml_loader.cfg`, its version by `cml_loader_version=X;`: **a newer one is never
  replaced by an older one.**  Replacing a loader deletes `cml_boot.state`.
- Uninstall (Game Mode's row, `--uninstall [--purge] [--game DIR]`): the loader, the Proton override and our `custom.exe` go, the game's own come
  back; `--purge` / "Remove everything" takes mods, settings and logs too.  Saves and `cml_saves` stay.
- Play goes through `steam://launch/70420/default`: no "Play / Config Utility" question from Steam.
- Mods: on / off = `cml.enabled.<id>` in `cml_mods.cfg`.  The setup ticks the registry's `"default": true` mods; one
  left out or removed is not picked again.  String settings may list `values = [...]` -> a drop-down.
- Update = mods + loader + (Linux, the installed copy) the launcher itself: the release pinned in the default
  registry's `launcher` = `{"version", "linux": {"url", "sha256", "size"}}`; it restarts as the new one.
- Controller: the shipped `chante.ini` already has the recommended pad row; the setup writes it only over the exe's
  built-in defaults (no pad rows: pause on LB).  A player's own layout is kept.

- Windows: a first setup writes `borderless`, `aspect=fill`, `vsync=on`. A refused write (Program Files; Steam's own folder is not protected) is explained (`platform::plain`). The window shrinks to the room above
  the taskbar (`fit_window`). SmartScreen: unsigned; Defender finds nothing (2026-12-23).

## Testing without the desktop or a real game
A fake Steam library in a temp `HOME` (`steamapps/appmanifest_70420.acf`, `common/Chantelise/{chantelise.exe,
chante.ini}`, `compatdata/70420/pfx/user.reg`, `userdata/<id>/config/`), a stub `steam` on `PATH`, a local registry
(`python3 -m http.server`; `CML_LAUNCHER_SOURCE` = its URL for the self-update), Xvfb + openbox, `xdotool`.  Run it
inside `unshare -U --map-current-user -pf --mount-proc`: the "game is running" check then ignores a `chantelise.exe`
another session has open.  Windows exe: wine in its own prefix, the same way.
