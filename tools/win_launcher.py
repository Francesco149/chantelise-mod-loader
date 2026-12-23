#!/usr/bin/env python3
"""win_launcher.py — the release on a clean game copy on cutestation: install → launch → what the loader logged.

  tools/win_launcher.py TAG [--mods a,b|all] [--secs 40] [--port 8777] [--keep] [--cfg k=v ...]

The S12 gate as one command.  Stages build/dist/chantelise-mod-loader-<ver>/ (tools/release.py) to
C:\\cml-stage\\TAG, serves ../chantelise-mods here over HTTP with a registry generated for that address
(nothing is pushed anywhere), and queues a job for the chantelise-foss rhost runner (interactive session: the launcher needs a
desktop, the game a real D3D device) that:
  1. makes C:\\cml-clean once (game data from the Steam dir, the unpacked exe from $CHF_EPHE/game; the Steam install is not touched)
     and removes every loader file from it (d3d8.dll, d3d8_chain.dll, mods\\, cml_*.cfg, cml.log, cml_installed.json);
  2. runs `chantelise-launcher.exe --smoke --game C:\\cml-clean --registry URL --install MODS --proxy --launch`
     (the Browse / Install / Launch code paths, headless; its own %APPDATA%, so the owner's launcher settings stay);
  3. lets the game run --secs, stops it, fetches smoke.txt, cml.log, cml_installed.json and the file list.
--cfg: cml_loader.cfg lines written before the launch (the launcher keeps an existing file).  --keep: leave the
installed loader + mods in C:\\cml-clean afterwards.  Host: $RHOST_WIN (default win-wifi).
"""
import argparse, functools, glob, http.server, json, os, socket, subprocess, sys, tempfile, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODS = os.path.join(ROOT, "..", "chantelise-mods")
HOST = os.environ.get("RHOST_WIN", "win-wifi")
STEAM = r"C:\Program Files (x86)\Steam\steamapps\common\Chantelise"
EXE = os.path.join(os.environ.get("CHF_EPHE", "/mnt/ephemeral/chantelise-foss"), "game", "chantelise.unpacked.exe")
CLEAN = r"C:\cml-clean"
STAGE = r"C:\cml-stage"
QUEUE = r"C:\chf-rhost\queue"
OURS = "'d3d8.dll','d3d8_chain.dll','mods','mod_data','cml_saves','cml_loader.cfg','cml_mods.cfg','cml.log','cml_installed.json','cml_crash.log'"


def ssh(cmd, check=True):
    r = subprocess.run(["ssh", HOST, cmd], capture_output=True, text=True)
    if check and r.returncode:
        sys.exit(f"ssh {HOST}: {cmd[:80]}… failed: {r.stderr.strip()[-400:]}")
    return r.stdout


def my_ip():   # the address cutestation reaches us at
    host = subprocess.run(["ssh", "-G", HOST], capture_output=True, text=True).stdout
    name = next(l.split()[1] for l in host.splitlines() if l.startswith("hostname "))
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.connect((socket.gethostbyname(name), 9)); ip = s.getsockname()[0]; s.close()
    return ip


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("--mods", default="all"); ap.add_argument("--secs", type=int, default=40)
    ap.add_argument("--port", type=int, default=8777); ap.add_argument("--keep", action="store_true")
    ap.add_argument("--cfg", nargs="*", default=[]); ap.add_argument("--out")
    a = ap.parse_args()
    dist = sorted(glob.glob(os.path.join(ROOT, "build", "dist", "chantelise-mod-loader-*/")))
    if not dist:
        sys.exit("no build/dist/chantelise-mod-loader-*/ — tools/release.py")
    out = a.out or f"/mnt/ephemeral/chantelise-mod-loader/win/{a.tag}"
    os.makedirs(out, exist_ok=True)

    # the mods repo over HTTP, with a registry whose URLs point back here
    web = tempfile.mkdtemp(prefix="cml-web-")
    os.symlink(os.path.join(MODS, "mods"), os.path.join(web, "mods"))
    base = f"http://{my_ip()}:{a.port}"
    subprocess.run([sys.executable, os.path.join(MODS, "tools", "registry", "registry.py"), "--base", base,
                    "--out", os.path.join(web, "registry.json")], check=True, stdout=subprocess.DEVNULL)
    ids = [m["id"] for m in json.load(open(os.path.join(web, "registry.json")))["mods"]]
    mods = ids if a.mods == "all" else a.mods.split(",")
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=web)
    handler.log_message = lambda *x: None
    srv = http.server.ThreadingHTTPServer(("0.0.0.0", a.port), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    st = f"{STAGE}\\{a.tag}"
    ssh(f"Remove-Item -Recurse -Force '{st}' -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force '{st}' | Out-Null")
    subprocess.run(["scp", "-q", "-r", dist[-1].rstrip("/"), f"{HOST}:{st.replace(chr(92), '/')}/dist"], check=True)
    if ssh(f"Test-Path '{CLEAN}\\chantelise.exe'").strip() != "True":
        subprocess.run(["scp", "-q", EXE, f"{HOST}:{st.replace(chr(92), '/')}/chantelise.exe"], check=True)
    cfg = "".join(f"Add-Content (Join-Path $c 'cml_loader.cfg') '{kv}'\n" for kv in a.cfg)
    clean = "" if a.keep else f"foreach ($n in {OURS}) {{ Remove-Item -Recurse -Force (Join-Path $c $n) -ErrorAction SilentlyContinue }}\n'cleaned'\n"
    job = f"""$ErrorActionPreference = 'Continue'
$g = '{STEAM}'; $c = '{CLEAN}'; $s = '{st}'; $o = Join-Path $s 'out'
New-Item -ItemType Directory -Force $c, $o, (Join-Path $s 'appdata') | Out-Null
foreach ($d in 'bgm','bin','chan_manual','xfile') {{ if (-not (Test-Path "$c\\$d") -and (Test-Path "$g\\$d")) {{ Copy-Item -Recurse "$g\\$d" $c }} }}
foreach ($f in 'bmpdata.bin','lnkdatas.bin','locdatas.bin','chante.ini','chan_op.wmv','custom.exe','save.dat') {{ if (-not (Test-Path "$c\\$f") -and (Test-Path "$g\\$f")) {{ Copy-Item "$g\\$f" $c }} }}
if (-not (Test-Path "$c\\chantelise.exe")) {{ Copy-Item "$s\\chantelise.exe" $c }}
foreach ($n in {OURS}) {{ Remove-Item -Recurse -Force (Join-Path $c $n) -ErrorAction SilentlyContinue }}
{cfg}(Get-FileHash "$c\\save.dat" -Algorithm SHA256).Hash | Set-Content (Join-Path $o 'save_before.txt')
$env:APPDATA = Join-Path $s 'appdata'
$l = Start-Process -FilePath (Join-Path $s 'dist\\chantelise-launcher.exe') -WorkingDirectory $s -PassThru `
  -ArgumentList '--smoke','--game',$c,'--registry','{base}/registry.json','--install','{",".join(mods)}','--proxy','--launch' `
  -RedirectStandardOutput (Join-Path $o 'smoke.txt') -RedirectStandardError (Join-Path $o 'smoke.err.txt')
$l.WaitForExit()   # not -Wait: that also waits for the game it starts
'launcher exit ' + $l.ExitCode
Start-Sleep -Seconds {a.secs}
Get-Process chantelise -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like "$c*" }} | ForEach-Object {{ 'game was running: pid ' + $_.Id; Stop-Process -Id $_.Id -Force }}
Start-Sleep -Seconds 2
foreach ($f in 'cml.log','cml_installed.json','cml_loader.cfg','cml_mods.cfg','cml_crash.log') {{ Copy-Item (Join-Path $c $f) $o -ErrorAction SilentlyContinue }}
Get-ChildItem $c -Recurse -File | Where-Object {{ $_.FullName -notmatch '\\\\(bgm|bin|chan_manual|xfile)\\\\' }} | ForEach-Object {{ $_.FullName.Substring($c.Length + 1) + ' ' + $_.Length }} | Set-Content (Join-Path $o 'files.txt')
(Get-FileHash "$c\\save.dat" -Algorithm SHA256).Hash | Set-Content (Join-Path $o 'save_after.txt')
{clean}"""
    jid = f"cml-{a.tag}-{int(time.time())}"
    jl = os.path.join(out, "job.ps1")
    open(jl, "w").write(job)
    subprocess.run(["scp", "-q", jl, f"{HOST}:{QUEUE.replace(chr(92), '/')}/{jid}.job.ps1.tmp"], check=True)
    ssh(f"Move-Item '{QUEUE}\\{jid}.job.ps1.tmp' '{QUEUE}\\{jid}.job.ps1'")
    t0 = time.time()
    while time.time() - t0 < a.secs + 300:
        time.sleep(3)
        if ssh(f"Test-Path '{QUEUE}\\{jid}.done'").strip() == "True":
            break
    else:
        sys.exit(f"job {jid} not done after {a.secs + 300}s")
    print(ssh(f"Get-Content '{QUEUE}\\{jid}.out'", check=False).strip())
    subprocess.run(["rm", "-rf", os.path.join(out, "out")])
    subprocess.run(["scp", "-q", "-r", f"{HOST}:{st.replace(chr(92), '/')}/out", out])
    for f in sorted(os.listdir(os.path.join(out, "out"))):
        print(os.path.join(out, "out", f))


if __name__ == "__main__":
    main()
