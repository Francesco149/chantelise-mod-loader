#!/usr/bin/env python3
"""release.py — build the player's downloads: build/dist/chantelise-mod-loader-<version>.zip (Windows; also as
chantelise-mod-loader.zip, a name that never changes) and build/dist/ChanteliseModLauncher (Linux / Steam Deck: one
file; upload it as its own release asset so
https://github.com/Francesco149/chantelise-mod-loader/releases/latest/download/ChanteliseModLauncher works)

  tools/release.py [--no-build]
  tools/release.py --registry     # AFTER the GitHub release is up: ../chantelise-mods/registry.json `launcher` = this
                                  # build/dist launcher (version, url, sha256, size).  Commit + push it there: that is
                                  # what makes installed Linux / Deck launchers offer the update

Zip contents: chantelise-launcher.exe (launcher/, 64-bit), d3d8.dll (core/, the loader; the launchers carry it too),
install-steamdeck.py (steamdeck/install.py), README.txt, LICENSES/.  No game files, no mods (the launcher installs
those from the registry).  Version = CML_ML_VERSION (core/loader_internal.h) = the launcher's (launcher/Cargo.toml),
and the DLL carries it as `cml_loader_version=X;` (a newer loader is never replaced by an older one).
Builds every part first (nix devshells) unless --no-build.
"""
import argparse, hashlib, json, os, re, shutil, subprocess, sys, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.path.join(ROOT, "launcher", "target", "x86_64-pc-windows-gnu", "release", "chantelise-launcher.exe")
DLL = os.path.join(ROOT, "build", "d3d8.dll")
REGISTRY = os.path.join(ROOT, "..", "chantelise-mods", "registry.json")
REPO = "https://github.com/Francesco149/chantelise-mod-loader"
LINUX = os.path.join(ROOT, "launcher", "target", "x86_64-unknown-linux-gnu", "release", "chantelise-launcher")

README = """Chantelise Mod Loader {ver}
===========================

Mods for Chantelise - A Tale of Two Sisters (Steam).  You need your own copy of the game.

Install (Windows)
  1. Unzip this folder anywhere (not inside the game folder).
  2. Run chantelise-launcher.exe.  It finds the Steam install; otherwise it asks for the game folder.
     Windows may say "Windows protected your PC": the program isn't signed.  More info -> Run anyway.  (With Windows 11's
     Smart App Control on there is no such button: unsigned programs don't run at all.)
  3. Pick the mods and press "Install Chantelise Mods", then "Play".  The launcher puts the loader (d3d8.dll) and the
     mods beside the game exe; chantelise.exe and your saves are not changed.  From then on, start the game from Steam
     as usual.

Steam Deck / Linux (Steam + Proton)
  Download ChanteliseModLauncher (a separate file on the release page), double-click it in Desktop Mode, press
  "Install Chantelise Mods", return to Gaming Mode: "Chantelise Mods" in your library plays (modded or stock), switches
  mods, holds the settings and updates everything.  The game's "Configuration Tool" opens the same screen (the game's
  own tool stays one button away).  Hold L1 while the game starts for a one-time run without mods.
  No launcher: install-steamdeck.py (Konsole: python3 install-steamdeck.py; --mods a,b | --all; uninstall; status).

Controller
  A attack / confirm, B jump / cancel, X magic, Y lock on, LB / RB camera, Menu pause (the game's shipped layout;
  "Game settings" shows and restores it).

Uninstall
  Steam Deck: "Chantelise Mods" in the library -> Uninstall.  Windows:
