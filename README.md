# Chantelise Mod Loader

Mods for *Chantelise - A Tale of Two Sisters* (Steam): a real widescreen picture, high refresh rate, a modern camera, a guide to the hidden chests, a wardrobe for
Elise and Chante, small comforts, and a proper Steam Deck version. And the loader and mod API they are built on.

![Elise and Chante in town in the Aqua outfit, 16:10](site/img/town-aqua.jpg)

> **Early days.** Everything here is tested in scripted runs of the real game on Windows, Linux and a Steam Deck, but nobody has played the whole game with it yet.
> Reports are welcome: [issues](https://github.com/Francesco149/chantelise-mod-loader/issues).

Pictures of every feature: [francesco149.github.io/chantelise-mod-loader](https://francesco149.github.io/chantelise-mod-loader/).

## Install

You need Chantelise on Steam (English, version 1.16), installed. The game's exe and your saves are not changed.

**Windows**
1. Download `chantelise-mod-loader-0.1.0.zip` from the [latest release](https://github.com/Francesco149/chantelise-mod-loader/releases/latest) and unzip it anywhere outside the
   game folder.
2. Run `chantelise-launcher.exe`. The program is not signed, so Windows may stop it: *More info*, then *Run anyway*. (With Smart App Control on, Windows 11 does not run
   unsigned programs at all.)
3. Pick the mods, press **Install Chantelise Mods**, then **Play**. From then on you can start the game from Steam as usual.

**Steam Deck, Linux**
1. Start the game once from Steam if it has never run on this machine.
2. In Desktop Mode, download `ChanteliseModLauncher` from the [latest release](https://github.com/Francesco149/chantelise-mod-loader/releases/latest), double-click it and press
   **Install Chantelise Mods**.
3. Back in Gaming Mode, **Chantelise Mods** is in your library: play with or without mods, switch mods, change settings, update, uninstall.

Hold L1 while the game starts for one run without mods. If a start fails, the next one asks whether to go on without them.

**In the game:** Options, on the title screen or in the pause menu, then Left / Right: each mod has its page.

**Uninstall:** the launcher's *Uninstall* puts the game folder back as Steam installed it. Your saves stay.

## The mods

| | |
|---|---|
| **Display Settings** | widescreen of any shape, borderless or true full screen (the game's own full screen crashes on many PCs of today), render scale, frame rate up to your screen's |
| **Modern Camera** | right stick and mouse look, zoom, walls no longer hide Elise, lock-on options |
| **Quality of Life** | try an area again after a defeat, arrows to the last enemies, spell names, shop details, an alarm that stops, save backups |
| **Treasure Guide** | is this stage's hidden chest still out there? A nudge first, then the answer, with a live count |
| **Wardrobe** | nine outfits for the two sisters, or your own colours |

The comforts are on from the start. Whatever makes the game easier is off, on a page of its own. Every mod's source and details:
[chantelise-mods](https://github.com/Francesco149/chantelise-mods).

The loader itself also cures a camera that spins without end with DualShock-type pads, lets you plug a pad in while playing, and shows the opening movie where it stayed
invisible.

## Steam Deck

Measured on an LCD Deck with Proton 11.0, against the unmodded game:

| | without | with the loader |
|---|---|---|
| speed at 40 or 50 Hz, or with a 30 fps limit | slow motion | full speed |
| chip power in town | 8.6 W | 4.1 W |
| music | silent every second pass | loops |
| picture | squashed, black sides | fills the screen |

More, with settings for the longest battery: [docs/STEAMDECK.md](docs/STEAMDECK.md).

## Making mods

The loader is a `d3d8.dll` beside the game's exe. Mods are folders with a `mod.toml` and Lua (LuaJIT with FFI) or a native DLL. They get hooks that chain, the game's state by
name, its files, its input and its own menu pages. A mod that fails is switched off instead of taking the game down, and a mod that only draws can be proven to leave the game's
state alone by a replay.

- [docs/MOD-FORMAT.md](docs/MOD-FORMAT.md): the format and the whole API. [examples/](examples/): small mods to start from.
- [docs/DESIGN.md](docs/DESIGN.md): how it works. [docs/GRAPHICS.md](docs/GRAPHICS.md): widescreen and high refresh. [docs/TESTING.md](docs/TESTING.md): how it is tested.

Build: `nix develop --command make -C core`. Run the game under wine with mods: `tools/cml up NAME --mods hello`. Release files: `tools/release.py`.

Related: [chantelise-foss](https://github.com/Francesco149/chantelise-foss), an open reimplementation of the game's engine and the source of what this loader knows about it;
[recettear-mod-loader](https://github.com/Francesco149/recettear-mod-loader) and [sotes-mod-loader](https://github.com/Francesco149/sotes-mod-loader), its siblings.

## Licence

MIT ([LICENSE](LICENSE)). Bundled: MinHook (BSD-2), d3d8to9 (BSD-2), Dear ImGui (MIT), LuaJIT (MIT), Comic Relief (OFL 1.1), DejaVu Sans (its own free licence). No game files are in this repository or
in the downloads: outfits and other changes are made on your PC from your own copy. Not affiliated with EasyGameStation or Carpe Fulgur. The screenshots show the game running
with these mods.
