#!/usr/bin/env python3
"""win_install.py — keep the owner's "Chantelise (modded)" desktop shortcut on cutestation on the latest build.

  tools/win_install.py [--no-build] [--force-cfg] [--check]

C:\\cml-play is a separate play copy (the Steam install stays vanilla): game data copied once from the Steam dir,
the unpacked exe ($CHF_EPHE/game/chantelise.unpacked.exe, chantelise-foss tools/setup) as chantelise.exe (no Steam
needed), a save.dat copied once if Steam's folder has one (after that the play copy keeps its own saves). Every run: build, then replace d3d8.dll + mods\\ (every mod in
../chantelise-mods/mods as committed) and write VERSION.txt; cml_loader.cfg is written only if missing (the owner may edit it;
--force-cfg resets it). Refuses while the play copy is running (the dll is locked). Creates / refreshes the
desktop shortcut.  --check: then start it once, muted and in a window, for 25 s, and look into cml.log (the sound is on again
afterwards: Windows remembers a mute per exe).  The launcher beside the game: tools/release.py's.
"""
import argparse, json, os, shutil, subprocess, sys, time, tomllib
import win_common as w

ROOT, HOST, PLAY = w.ROOT, w.HOST, r"C:\cml-play"
EXAMPLES = ["dashboard"]   # + these from examples/
CFG = """# cml_loader.cfg - Chantelise Mod Loader settings (keys: core/gfx.h in the mod-loader repo).
# Edit freely: tools/win_install.py never overwrites this file (unless --force-cfg).
display=borderless
scale=2
vsync=on
# frames between the game's 60 ticks, up to the monitor's rate (60 = the game's own)
fps=auto
# widescreen: the picture fills the monitor (Hor+), HUD at the screen edges (hud=0..100 % of the way)
aspect=fill
# width=1920
# height=1080
# backend=d3d8
"""


def ssh(cmd, check=True):
    # Stop on the first error, exit 0 otherwise (PowerShell's exit code is just the last command's $?)
    return w.ssh("$ErrorActionPreference = 'Stop'\n" + cmd + "\nexit 0", check).strip()


def git(*a, cwd=ROOT):
    return subprocess.run(["git", *a], cwd=cwd, capture_output=True, text=True).stdout.strip()


def check():
    """One silent start in a window, with the owner's cfg put back after."""
    print(w.job("play", w.watch(f"'{PLAY}'", False) + f"""$d = '{PLAY}'; $c = Get-Content "$d\\cml_loader.cfg"
$had = @(Get-ChildItem $d -Force | ForEach-Object Name); $keep = @{{}}; foreach ($f in 'chante.ini','cml_mods.cfg','save.dat') {{ if (Test-Path "$d\\$f") {{ $keep[$f] = [IO.File]::ReadAllBytes("$d\\$f") }} }}
try {{ @($c -notmatch '^display=') + 'display=windowed' + 'mute=1' | Set-Content "$d\\cml_loader.cfg"
  $p = Start-Process -FilePath "$d\\chantelise.exe" -WorkingDirectory $d -PassThru; $null = $p.Handle; [void]$p.WaitForExit(25000); $p.Refresh()
  "exited=$($p.HasExited) window '$($p.MainWindowTitle)' responding=$($p.Responding)"
  if (-not $p.HasExited) {{ Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(9000) }}
}} finally {{ $c | Set-Content "$d\\cml_loader.cfg" }}
[CmlPc]::Quiet()
Select-String -Path "$d\\cml.log" -Pattern 'mod ok','ERROR','FAILED','\\[gfx\\] backend' | ForEach-Object {{ $_.Line }}
foreach ($f in $keep.Keys) {{ [IO.File]::WriteAllBytes("$d\\$f", $keep[$f]) }}
Get-ChildItem $d -Force | Where-Object {{ $_.Name -notin $had }} | ForEach-Object {{ "left out again: $($_.Name)"; Remove-Item -Recurse -Force $_.FullName }}
""", 120))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-build", action="store_true"); ap.add_argument("--force-cfg", action="store_true")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    if not a.no_build:
        r = subprocess.run(["/opt/src/nix-lab/utils/cap-run.sh", "nix", "develop", "--command", "make", "-C", "core", "-j16"], cwd=ROOT, capture_output=True, text=True)
        if r.returncode:
            sys.exit("build failed:\n" + r.stdout[-1500:] + r.stderr[-1500:])
    dll = os.path.join(ROOT, "build", "d3d8.dll")

    running = ssh(f"Get-Process chantelise,chantelise.unpacked -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like '{PLAY}\\*' }} | "
                  "Select-Object -ExpandProperty Id", check=False)
    if running:
        sys.exit(f"the play copy is running (pid {running}) — close the game and rerun")

    # one-time: the play copy of the game
    w.guard()
    ssh(f"""$s = '{w.STEAM}'; $p = '{PLAY}'
New-Item -ItemType Directory -Force $p | Out-Null
foreach ($d in 'bgm','bin','chan_manual','xfile') {{ if (-not (Test-Path "$p\\$d") -and (Test-Path "$s\\$d")) {{ Copy-Item -Recurse "$s\\$d" $p }} }}
foreach ($f in 'bmpdata.bin','lnkdatas.bin','locdatas.bin','chante.ini','chan_op.wmv','custom.exe','save.dat') {{ if (-not (Test-Path "$p\\$f") -and (Test-Path "$s\\$f")) {{ Copy-Item "$s\\$f" $p }} }}
""")
    if ssh(f"Test-Path '{PLAY}\\chantelise.exe'") != "True":
        subprocess.run(["scp", "-q", w.UNPACKED, f"{HOST}:{PLAY.replace(chr(92), '/')}/chantelise.exe"], check=True)

    # the build + mods
    stage = "/mnt/ephemeral/chantelise-mod-loader/win/install"
    subprocess.run(["rm", "-rf", stage]); os.makedirs(os.path.join(stage, "mods"))
    subprocess.run(["cp", dll, stage], check=True)
    repo = os.path.join(stage, "..", "install-mods"); shutil.rmtree(repo, ignore_errors=True)   # HEAD: others may be editing the checkout
    subprocess.run(["git", "clone", "-q", "--depth", "1", "file://" + w.MODS_REPO, repo], check=True)
    MODS = os.path.join(repo, "mods")
    names = sorted(n for n in os.listdir(MODS) if os.path.isfile(os.path.join(MODS, n, "mod.toml")))
    for n in names:
        subprocess.run(["cp", "-r", os.path.join(MODS, n), os.path.join(stage, "mods", n)], check=True)
    for n in EXAMPLES:   # loader examples the owner uses too (dev overlay only: F10)
        subprocess.run(["cp", "-r", os.path.join(ROOT, "examples", n), os.path.join(stage, "mods", n)], check=True)
    names = names + EXAMPLES
    open(os.path.join(stage, "cml_loader.cfg"), "w", newline="\r\n").write(CFG)
    # the launcher beside the game (it then uses that d3d8.dll as its bundled loader) + its installed-mods list, so
    # these hand-copied mods show up in it with their settings
    man = {"mods": {}, "setup_rev": 1, "offered": names[:]}   # (else the launcher opens its first setup)
    for n in names:
        md = os.path.join(stage, "mods", n)
        t = tomllib.load(open(os.path.join(md, "mod.toml"), "rb"))["mod"]
        files = sorted(os.path.relpath(os.path.join(d, f), stage).replace(os.sep, "/") for d, _, fs in os.walk(md) for f in fs)
        man["mods"][t["id"]] = {"version": t["version"], "source": "examples" if n in EXAMPLES else "chantelise-mods", "files": files}
    json.dump(man, open(os.path.join(stage, "cml_installed.json"), "w"), indent=2)
    launcher = os.path.join(ROOT, "launcher", "target", "x86_64-pc-windows-gnu", "release", "chantelise-launcher.exe")
    if os.path.isfile(launcher):
        subprocess.run(["cp", launcher, stage], check=True)
    ver = (f"loader {git('log', '-1', '--format=%h %cs %s')}{' (+uncommitted)' if git('status', '--porcelain', '--', 'core') else ''}\n"
           f"mods   {git('log', '-1', '--format=%h %cs %s', cwd=w.MODS_REPO)}\n"
           f"mods:  {', '.join(names) or '-'}\ninstalled {time.strftime('%Y-%m-%d %H:%M')}\n")
    open(os.path.join(stage, "VERSION.txt"), "w", newline="\r\n").write(ver)
    up = PLAY.replace("\\", "/") + "/_new"
    ssh(f"Remove-Item -Recurse -Force '{PLAY}\\_new' -ErrorAction SilentlyContinue")
    subprocess.run(["scp", "-q", "-r", stage, f"{HOST}:{up}"], check=True)
    force = "$true" if a.force_cfg else "$false"
    ssh(f"""$p = '{PLAY}'; $n = "$p\\_new"
Copy-Item -Force "$n\\d3d8.dll" $p; Copy-Item -Force "$n\\VERSION.txt" $p; Copy-Item -Force "$n\\cml_installed.json" $p
if (Test-Path "$n\\chantelise-launcher.exe") {{
  if (Get-Process chantelise-launcher -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like "$p\\*" }}) {{ 'LAUNCHER OPEN - its exe was not replaced (close it and rerun)' }}
  else {{ Copy-Item -Force "$n\\chantelise-launcher.exe" $p }}
}}
if ({force} -or -not (Test-Path "$p\\cml_loader.cfg")) {{ Copy-Item -Force "$n\\cml_loader.cfg" $p }}
Remove-Item -Recurse -Force "$p\\mods" -ErrorAction SilentlyContinue; Copy-Item -Recurse "$n\\mods" $p
Remove-Item -Recurse -Force $n
$w = New-Object -ComObject WScript.Shell
$l = $w.CreateShortcut([Environment]::GetFolderPath('Desktop') + '\\Chantelise (modded).lnk')
$l.TargetPath = "$p\\chantelise.exe"; $l.WorkingDirectory = $p; $l.IconLocation = "$p\\chantelise.exe,0"
$l.Description = 'Chantelise + Chantelise Mod Loader (latest build; see VERSION.txt, cml.log)'; $l.Save()""")
    print(ver.rstrip())
    print(f"installed to {HOST}:{PLAY} — desktop shortcut 'Chantelise (modded)'")
    shutil.rmtree(stage); shutil.rmtree(repo)
    if a.check:
        check()


if __name__ == "__main__":
    main()
