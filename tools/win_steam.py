#!/usr/bin/env python3
"""win_steam.py — the Steam exe (app 70420) in Steam's own folder with our d3d8.dll for a while, then the folder exactly as it was.

  tools/win_steam.py TAG [--mods all|a,b|-] [--cfg k=v ...] [--modcfg mod.k=v ...] [--secs 40]

The one test that needs Steam's wrapped exe; everything else runs in copies (win_run.py, win_launcher.py).  A job in the interactive
session lists the folder (sizes, dates, hashes), keeps chante.ini and save.dat aside, puts in build/d3d8.dll, the cfg files and the mods,
starts chantelise.exe as Steam's app (no chooser), stops it after --secs (or at a mod's done.txt), takes out what is new, puts back what
changed, and lists again: the two listings must be equal, else exit 1.  Refuses when d3d8.dll, mods\\ or a running game is there.
Muted; windowed unless --cfg says otherwise.  Results: /mnt/ephemeral/chantelise-mod-loader/win/TAG (cml.log, pictures, before.txt, after.txt).
"""
import argparse, os, shutil, sys
import win_common as w


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("--mods", default="all"); ap.add_argument("--cfg", nargs="*", default=["display=windowed"])
    ap.add_argument("--modcfg", nargs="*", default=[]); ap.add_argument("--secs", type=int, default=40)
    a = ap.parse_args()
    out = os.path.join(w.HOME, "win", a.tag); loc = os.path.join(out, "stage")
    shutil.rmtree(out, ignore_errors=True); os.makedirs(os.path.join(loc, "mods"))
    shutil.copy(os.path.join(w.ROOT, "build", "d3d8.dll"), loc)
    repo = os.path.join(w.MODS_REPO, "mods")
    names = sorted(os.listdir(repo)) if a.mods == "all" else [] if a.mods == "-" else a.mods.split(",")
    for m in names:
        src = next((p for p in (os.path.join(repo, m), os.path.join(w.ROOT, "tests", "mods", m)) if os.path.isdir(p)), None) or sys.exit(f"mod {m}?")
        shutil.copytree(src, os.path.join(loc, "mods", m))
    open(os.path.join(loc, "cml_loader.cfg"), "w").write("".join(kv + "\n" for kv in ["mute=1"] + a.cfg))
    open(os.path.join(loc, "cml_mods.cfg"), "w").write("".join(kv.replace("=", " = ", 1) + "\n" for kv in a.modcfg))
    w.guard()
    st = f"{w.STAGE}\\{a.tag}"
    w.ssh(f"Remove-Item -Recurse -Force '{st}' -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force '{st}\\out','{st}\\keep' | Out-Null")
    w.put(loc, f"{st}\\put")
    print(w.job(a.tag, w.LISTING + w.watch(f"'{w.STEAM}'", w.takes_screen(a.cfg)) + f"""
$g = '{w.STEAM}'; $s = '{st}'
if ((Test-Path "$g\\d3d8.dll") -or (Test-Path "$g\\mods") -or (Get-Process chantelise -ErrorAction SilentlyContinue)) {{ 'REFUSED: d3d8.dll, mods\\ or a running game is there'; exit 3 }}
$before = @(Listing $g); $before | Set-Content -Encoding UTF8 "$s\\out\\before.txt"
foreach ($f in 'chante.ini','save.dat') {{ if (Test-Path "$g\\$f") {{ Copy-Item "$g\\$f" "$s\\keep" }} }}
$had = @(Get-ChildItem $g -Force | ForEach-Object Name)
Copy-Item -Recurse "$s\\put\\*" $g
$env:SteamAppId = '70420'; $env:SteamGameId = '70420'
$p = Start-Process -FilePath "$g\\chantelise.exe" -WorkingDirectory $g -PassThru
$t0 = Get-Date
while (((Get-Date) - $t0).TotalSeconds -lt {a.secs} -and -not $p.HasExited -and -not (Get-ChildItem "$g\\mods" -Recurse -Filter done.txt)) {{ Start-Sleep -Milliseconds 500 }}
$q = @(Get-Process chantelise -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like "$g\\*" }})
"started pid $($p.Id), exited=$($p.HasExited); running after $([int]((Get-Date) - $t0).TotalSeconds) s: $($q | ForEach-Object {{ '{{0}} {{1}}' -f $_.Id, $_.MainWindowTitle }})"
$q | ForEach-Object {{ Stop-Process -Id $_.Id -Force; Wait-Process -Id $_.Id -Timeout 20 -ErrorAction SilentlyContinue }}
Start-Sleep 2; [CmlPc]::Quiet()
foreach ($f in 'cml.log','cml_crash.log','chante.ini') {{ if (Test-Path "$g\\$f") {{ Copy-Item "$g\\$f" "$s\\out" }} }}
Get-ChildItem "$g\\mods" -Recurse -Filter *.bmp | Copy-Item -Destination "$s\\out"
$new = @(Get-ChildItem $g -Force | Where-Object {{ $_.Name -notin $had }})
$new | ForEach-Object {{ Remove-Item -Recurse -Force $_.FullName }}
"taken out: $($new.Name -join ', ')"
foreach ($f in Get-ChildItem "$s\\keep") {{
  if ((Get-FileHash $f.FullName).Hash -ne (Get-FileHash "$g\\$($f.Name)").Hash) {{ "put back: $($f.Name)" }}
  Copy-Item $f.FullName "$g\\$($f.Name)" }}
$after = @(Listing $g); $after | Set-Content -Encoding UTF8 "$s\\out\\after.txt"
$d = @(Compare-Object $before $after)
if ($d) {{ 'DIFFERENT:'; $d | ForEach-Object {{ $_.SideIndicator + ' ' + $_.InputObject }}; exit 1 }}
"the folder is as it was: $($before.Count) entries equal"
""", a.secs + 150))
    w.get(f"{st}\\out\\*", out)
    w.ssh(f"Remove-Item -Recurse -Force '{st}'", check=False)
    shutil.rmtree(loc)
    ok = os.path.isfile(os.path.join(out, "after.txt")) and open(os.path.join(out, "before.txt")).read() == open(os.path.join(out, "after.txt")).read()
    print("\n".join(sorted(os.path.join(out, f) for f in os.listdir(out))))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
