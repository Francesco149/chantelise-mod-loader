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
install-steamdeck.py (steamdeck/install.py), README.txt, LICENSES/ (the loader's parts, the launcher's crates and fonts).  No game files, no mods (the launcher installs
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
  Steam Deck: "Chantelise Mods" in your library -> Uninstall.  Windows:
  Launch tab -> "Uninstall..." -> "Remove everything": the game folder is as before; your saves stay (cml_saves\\, if there
  is one: the mods' save backups).

Trouble
  "Windows doesn't let this program change the game folder": the game is in a protected folder.  Steam's own folder is
  not one; for another copy run the launcher as administrator, or move the game.
  The game folder's cml.log says what the loader did.  cml_loader.cfg: enabled=0 turns the loader off;
  backend=d3d8 is the plain graphics path.

Licences of the bundled parts: LICENSES\\.
"""


def sh(*cmd, env=None):
    print("+", " ".join(cmd)); subprocess.run(cmd, cwd=ROOT, check=True, env=env)


def nix_path(shell_var):
    return subprocess.run(["nix", "develop", "--command", "sh", "-c", f"echo ${shell_var}"], cwd=ROOT,
                          capture_output=True, text=True, check=True).stdout.strip().splitlines()[-1]


def cargo(*cmd, **embed):
    # panic messages carry source paths: none of this machine's
    home = os.path.expanduser("~")
    embed["CML_RUSTFLAGS"] = " ".join([f"--remap-path-prefix={home}/.cargo/registry/src=crates",
                                   f"--remap-path-prefix={os.path.realpath(ROOT)}=.", f"--remap-path-prefix={ROOT}=."])   # flake.nix hands them on
    sh("nix", "develop", ".#launcher", "--command", "cargo", *cmd, "--manifest-path", "launcher/Cargo.toml",
       "-p", "cml-gui", "--release", env=dict(os.environ, **embed))


def no_private_paths(*files):
    """Stop when a file to ship names this machine's folders, user or host."""
    words = {w.encode() for w in (os.path.expanduser("~"), os.path.basename(os.path.expanduser("~")), ROOT, os.path.realpath(ROOT), os.uname().nodename)}
    for f in files:
        b = open(f, "rb").read()
        for w in words:
            at = b.find(w)
            if at >= 0:
                sys.exit(f"{f} names this machine: {b[max(0, at - 20):at + 100]!r}")


def crate_licences():
    """The notices of everything cargo links into the two launchers: one text, each licence file once with the crates that
    carry it; and {name: path} of the licences of the fonts egui builds in."""
    seen, texts, bare, fonts, nodes, packs = set(), {}, [], {}, {}, {}
    for target in ("x86_64-pc-windows-gnu", "x86_64-unknown-linux-gnu"):
        meta = json.loads(subprocess.run(["nix", "develop", ".#launcher", "--command", "cargo", "metadata", "--format-version", "1", "--locked",
                                          "--filter-platform", target, "--manifest-path", "launcher/Cargo.toml"],
                                         cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip().splitlines()[-1])
        nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
        packs.update((p["id"], p) for p in meta["packages"])
        todo, walked = [i for i, p in packs.items() if p["name"] == "cml-gui"], set()
        while todo:
            i = todo.pop()
            if i in walked:
                continue
            walked.add(i); seen.add(i)
            todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
    for i in sorted(seen):
        p = packs[i]
        if p["name"].startswith("cml-"):
            continue
        d, who = os.path.dirname(p["manifest_path"]), f"{p['name']} {p['version']} ({p['license']})"
        if p["name"] == "epaint_default_fonts":
            fonts = {f"egui-fonts-{n}": os.path.join(d, "fonts", n) for n in sorted(os.listdir(os.path.join(d, "fonts"))) if n.endswith(".txt")}
        files = sorted(n for n in os.listdir(d) if re.match(r"(?i)(licen[cs]e|copying|notice|unlicense)", n) and os.path.isfile(os.path.join(d, n)))
        for n in files:
            texts.setdefault(open(os.path.join(d, n), errors="replace").read().strip(), []).append(who)
        if not files:
            bare.append(f"{who}: {', '.join(p['authors']) or p['repository'] or ''}")
    if not fonts:
        sys.exit("egui's font licences not found (epaint_default_fonts)")
    out = ["The Rust crates built into the Chantelise Mod Loader's launcher, and their licence files.\n"]
    for t, who in sorted(texts.items(), key=lambda kv: kv[1]):
        out.append("=" * 100 + "\n" + "\n".join(who) + "\n" + "-" * 100 + "\n" + t + "\n")
    if bare:
        out.append("=" * 100 + "\nNo licence file in the package (the licence named, as its authors publish it):\n" + "\n".join(bare) + "\n")
    return "\n".join(out), fonts


def version():
    core = re.search(r'CML_ML_VERSION "([^"]+)"', open(os.path.join(ROOT, "core", "loader_internal.h")).read()).group(1)
    launcher = re.search(r'^version = "([^"]+)"', open(os.path.join(ROOT, "launcher", "Cargo.toml")).read(), re.M).group(1)
    if core != launcher:
        sys.exit(f"the loader is {core} (core/loader_internal.h), the launcher {launcher} (launcher/Cargo.toml): the update "
                 "check compares the launcher's, so they are released as one")
    return core


def registry(ver):
    """Pin this build's Linux launcher in the registry's `launcher` (what the installed ones update to)."""
    lin = os.path.join(ROOT, "build", "dist", "ChanteliseModLauncher")
    b = open(lin, "rb").read()
    if f"cml_loader_version={ver};".encode() not in b:
        sys.exit(f"{lin} doesn't carry loader {ver}: run tools/release.py first")
    text = open(REGISTRY).read()
    reg = json.loads(text)
    reg["launcher"] = {"version": ver, "linux": {"url": f"{REPO}/releases/download/v{ver}/ChanteliseModLauncher",
                                                 "sha256": hashlib.sha256(b).hexdigest(), "size": len(b)}}
    new = json.dumps(reg, indent=2, ensure_ascii=False) + "\n"
    open(REGISTRY, "w").write(new)
    print(f"{REGISTRY}: launcher {ver} pinned.  Commit + push it.")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-build", action="store_true")
    ap.add_argument("--registry", action="store_true")
    a = ap.parse_args()
    ver = version()
    if a.registry:
        return registry(ver)
    if not a.no_build:
        sh("nix", "develop", "--command", "make", "-C", "core", "-j16")
    if f"cml_loader_version={ver};".encode() not in open(DLL, "rb").read():
        sys.exit(f"{DLL} lacks the version mark cml_loader_version={ver};")
    if not a.no_build:
        win = ("build", "--target", "x86_64-pc-windows-gnu")
        cargo(*win, CML_EMBED_DLL=DLL)     # Windows: run from inside the zip works too
        # the Linux one carries the loader and the Windows launcher (installed as the game's custom.exe)
        cargo("zigbuild", "--target", "x86_64-unknown-linux-gnu.2.28", CML_EMBED_DLL=DLL, CML_EMBED_WINEXE=EXE)
    name = f"chantelise-mod-loader-{ver}"
    out = os.path.join(ROOT, "build", "dist", name)
    shutil.rmtree(out, ignore_errors=True); os.makedirs(os.path.join(out, "LICENSES"))
    shutil.copy(EXE, out)
    shutil.copy(DLL, out)
    shutil.copy(os.path.join(ROOT, "steamdeck", "install.py"), os.path.join(out, "install-steamdeck.py"))
    open(os.path.join(out, "README.txt"), "w", newline="\r\n").write(README.format(ver=ver))
    lic = {"chantelise-mod-loader.txt": os.path.join(ROOT, "LICENSE"),
           "MinHook.txt": os.path.join(ROOT, "core", "minhook", "LICENSE.txt"),
           "d3d8to9.md": os.path.join(ROOT, "core", "d3d8to9", "LICENSE.md"),
           "DearImGui.txt": os.path.join(nix_path("IMGUI_DIR"), "LICENSE.txt"),
           "LuaJIT.txt": os.path.join(nix_path("LUAJIT_SRC"), "COPYRIGHT"),
           "ComicRelief-OFL.txt": os.path.join(ROOT, "core", "fonts", "ComicRelief-OFL.txt")}
    for dst, src in lic.items():
        shutil.copy(src, os.path.join(out, "LICENSES", dst)); os.chmod(os.path.join(out, "LICENSES", dst), 0o644)
    shutil.copy(os.path.join(ROOT, "launcher", "gui", "assets", "DejaVu-LICENSE.txt"), os.path.join(out, "LICENSES", "DejaVuSans.txt"))
    text, fonts = crate_licences()
    open(os.path.join(out, "LICENSES", "launcher-crates.txt"), "w", newline="\r\n").write(text)
    for dst, src in fonts.items():
        shutil.copy(src, os.path.join(out, "LICENSES", dst)); os.chmod(os.path.join(out, "LICENSES", dst), 0o644)
    no_private_paths(*(os.path.join(d, f) for d, _, fs in os.walk(out) for f in fs), LINUX)
    z = out + ".zip"
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for d, _, fs in os.walk(out):
            for f in sorted(fs):
                p = os.path.join(d, f); zf.write(p, os.path.join(name, os.path.relpath(p, out)))
    print(f"{z}: {os.path.getsize(z) / 1e6:.1f} MB  sha256 {hashlib.sha256(open(z, 'rb').read()).hexdigest()}")
    shutil.copy(z, os.path.join(ROOT, "build", "dist", "chantelise-mod-loader.zip"))
    lin = os.path.join(ROOT, "build", "dist", "ChanteliseModLauncher")
    shutil.copy(LINUX, lin); os.chmod(lin, 0o755)
    if open(DLL, "rb").read() not in open(lin, "rb").read():
        sys.exit("ChanteliseModLauncher doesn't embed this build's d3d8.dll (CML_EMBED_DLL)")
    print(f"{lin}: {os.path.getsize(lin) / 1e6:.1f} MB  sha256 {hashlib.sha256(open(lin, 'rb').read()).hexdigest()}")

    # the one-file launcher has no room for them: the notices go beside it on the release page
    # (a text, no zip: steamdeck/install.py takes the release's first zip for the loader)
    notices = os.path.join(ROOT, "build", "dist", "LICENSES.txt")
    ld = os.path.join(out, "LICENSES")
    with open(notices, "w", encoding="utf-8", newline="\r\n") as f:
        for n in sorted(os.listdir(ld)):
            f.write(f"{'=' * 100}\n{n}\n{'=' * 100}\n\n{open(os.path.join(ld, n), encoding='utf-8', errors='replace').read().rstrip()}\n\n\n")
    print(f"release: gh release create v{ver} <the zips> {lin} {notices}, then tools/release.py --registry")

if __name__ == "__main__":
    main()
