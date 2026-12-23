#!/usr/bin/env python3
"""win_launcher.py — the release as a player gets it, on cutestation: unzip, set up, play, uninstall, compare the folder.

  tools/win_launcher.py TAG [--name "Folder Name"] [--mods all|a,b] [--secs 40] [--cfg k=v ...] [--old DLL] [--readonly] [--no83] [--keep]

Takes build/dist/chantelise-mod-loader.zip (tools/release.py) and serves the committed state of ../chantelise-mods here (port 8777) with a
registry made for this address; nothing is pushed.  A job in the interactive session (the player's rights) then:
  1. makes the game folder C:\\cml-stage\\TAG\\NAME from C:\\cml-clean (Steam's files, the unpacked exe) and lists it;
     --old DLL: an older loader with its settings is there already; --readonly: the player may not write to the folder;
  2. runs `chantelise-launcher.exe --setup --game DIR --registry URL`, the setup screen's button without the window (its own %APPDATA% and
     %LOCALAPPDATA%), then starts the game the way Play does;
  3. after --secs stops it, keeps cml.log, runs `--uninstall --purge`, lists again: equal = the folder is as it was.
Muted and windowed unless --cfg says otherwise (those lines are written after the setup).  Results: /mnt/ephemeral/chantelise-mod-loader/win/TAG.
"""
import argparse, functools, http.server, os, shutil, subprocess, sys, tempfile, threading
import win_common as w

ZIP = os.path.join(w.ROOT, "build", "dist", "chantelise-mod-loader.zip")


def serve(port):
    """The mods repo's HEAD over HTTP + its registry; returns (URL, stop())."""
    web = tempfile.mkdtemp(prefix="cml-web-"); repo = os.path.join(web, "repo")
    subprocess.run(["git", "clone", "-q", "--depth", "1", "file://" + w.MODS_REPO, repo], check=True)
    base = f"http://{w.my_ip()}:{port}"
    subprocess.run([sys.executable, "-B", os.path.join(repo, "tools", "registry", "registry.py"), "--base", base], check=True, stdout=subprocess.DEVNULL)

    class H(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *x): pass
    srv = http.server.ThreadingHTTPServer(("0.0.0.0", port), functools.partial(H, directory=repo))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return f"{base}/registry.json", lambda: (srv.shutdown(), shutil.rmtree(web, ignore_errors=True))


def unstage(st):
    w.ssh(f"if (Test-Path '{st}') {{ icacls '{st}' /reset /T /C /Q | Out-Null; Remove-Item -Recurse -Force '{st}' }}", check=False)


def stage(st, name, old=None, readonly=False, no83=False):
    """The unzipped release and a game folder st\\name; an older loader in it; no write permission for the player."""
    unstage(st)
    w.ssh(f"New-Item -ItemType Directory -Force '{st}\\out','{st}\\roam','{st}\\local' | Out-Null")
    w.put(ZIP, f"{st}\\dl.zip")
    s = f"$s = '{st}'; $g = Join-Path $s '{name}'\n" + w.FORK + "Expand-Archive \"$s\\dl.zip\" \"$s\\unzipped\"\nFork-Clean $g\n"
    if old:
        w.put(old, f"{st}\\old.dll")
        s += "Copy-Item \"$s\\old.dll\" \"$g\\d3d8.dll\"; Set-Content \"$g\\cml_loader.cfg\" \"display=windowed`r`nscale=1\"; Set-Content \"$g\\cml_boot.state\" '2'\n"
    if no83:   # as on a drive without 8.3 names
        s += "fsutil file setshortname $g '\"\"'\n"
    if readonly:   # as in C:\\Program Files: administrators write, users read
        s += "icacls $g /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q | Out-Null\nicacls $g /setowner '*S-1-5-32-544' /T /Q | Out-Null\n"
    w.ps(s)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("--name", default="Chantelise"); ap.add_argument("--secs", type=int, default=40)
    ap.add_argument("--cfg", nargs="*", default=["display=windowed"]); ap.add_argument("--port", type=int, default=8777)
    ap.add_argument("--old"); ap.add_argument("--readonly", action="store_true"); ap.add_argument("--keep", action="store_true")
    ap.add_argument("--no83", action="store_true", help="the game folder has no 8.3 name")
    ap.add_argument("--serve", action="store_true", help="only serve the mods until ^C and print the registry's address")
    a = ap.parse_args()
    url, stop = serve(a.port)
    if a.serve:
        print(url, flush=True)
        try: threading.Event().wait()
        finally: stop()
    out = os.path.join(w.HOME, "win", a.tag)
    shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
    w.make_clean()
    st = f"{w.STAGE}\\{a.tag}"
    stage(st, a.name, a.old, a.readonly, a.no83)
    pre = f"$s = '{st}'; $g = Join-Path $s '{a.name}'\n"
    kvs = ["mute=1"] + a.cfg
    keys = "|".join(kv.split("=")[0] for kv in kvs)
    cfg = f"$c = Join-Path $g 'cml_loader.cfg'; $k = @(Get-Content -LiteralPath $c -ErrorAction SilentlyContinue | Where-Object {{ $_ -notmatch '^({keys})=' }}); Set-Content -LiteralPath $c ($k + @({', '.join(repr(k) for k in kvs)}))\n"
    print(w.job(a.tag, w.LISTING + pre + w.watch("$s", w.takes_screen(a.cfg)) + f"""
$l = (Get-ChildItem "$s\\unzipped" -Recurse -Filter chantelise-launcher.exe).FullName; $o = "$s\\out"
$roam, $local = $env:APPDATA, $env:LOCALAPPDATA; $env:APPDATA = "$s\\roam"; $env:LOCALAPPDATA = "$s\\local"
function Launcher($name, $arg) {{
  $p = Start-Process -FilePath $l -ArgumentList $arg -PassThru -RedirectStandardOutput "$o\\$name.txt" -RedirectStandardError "$o\\$name.err.txt"
  $null = $p.Handle; $p.WaitForExit(); "-- $name exit $($p.ExitCode)"; Get-Content -Encoding UTF8 "$o\\$name.txt" }}
$before = @(Listing $g); $before | Set-Content -Encoding UTF8 "$o\\before.txt"
Launcher 'setup' "--setup --game `"$g`" --registry {url}"
{cfg}Get-ChildItem -LiteralPath $g -Recurse -File | ForEach-Object {{ $_.FullName.Substring($g.Length + 1) }} | Where-Object {{ $_ -notmatch '^(bgm|bin|chan_manual|xfile)\\\\' }} | Set-Content -Encoding UTF8 "$o\\installed.txt"
$env:LOCALAPPDATA = "$s\\local"
Launcher 'play' "--smoke --game `"$g`" --launch"
Start-Sleep {a.secs}
$q = @(Get-Process chantelise -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like "$s\\*" }})
if ($q) {{ $q | ForEach-Object {{ "game running: pid $($_.Id) window '$($_.MainWindowTitle)' responding=$($_.Responding)"; Stop-Process -Id $_.Id -Force; Wait-Process -Id $_.Id -Timeout 20 -ErrorAction SilentlyContinue }} }} else {{ 'THE GAME IS NOT RUNNING' }}
Start-Sleep 1; [CmlPc]::Quiet()
foreach ($f in 'cml.log','cml_installed.json','cml_loader.cfg','cml_mods.cfg','cml_crash.log','chante.ini') {{ Copy-Item -LiteralPath (Join-Path $g $f) $o -ErrorAction SilentlyContinue }}
Copy-Item "$s\\local\\chantelise-mod-loader\\launcher.log" $o -ErrorAction SilentlyContinue
if (-not ${str(a.keep).lower()}) {{
  Launcher 'uninstall' "--uninstall --purge --game `"$g`""
  $after = @(Listing $g); $after | Set-Content -Encoding UTF8 "$o\\after.txt"
  $d = @(Compare-Object $before $after)
  if ($d) {{ 'DIFFERENT after uninstall:'; $d | ForEach-Object {{ $_.SideIndicator + ' ' + $_.InputObject }} }} else {{ "after uninstall the folder is as it was: $($before.Count) entries equal" }}
}}
""", a.secs + 170))
    stop()
    w.get(f"{st}\\out\\*", out)
    if not a.keep:
        unstage(st)
    print("\n".join(sorted(os.path.join(out, f) for f in os.listdir(out))))


if __name__ == "__main__":
    main()
