#!/usr/bin/env python3
"""win_run.py — the unpacked exe with our d3d8.dll on cutestation (real GPU, Microsoft's Direct3D), muted, for a while; fetches cml.log + pictures.

  tools/win_run.py TAG --mods perf [--save SHA] [--cfg k=v ...] [--modcfg mod.k=v ...] [--secs 90]

A folder of its own, C:\\chf-rhost\\cml\\TAG (the game's files hard-linked from C:\\chf-rhost\\game), through the chf-rhost runner's queue;
removed afterwards.  Ends when a mod writes done.txt.  Results: /mnt/ephemeral/chantelise-mod-loader/win/TAG.  Host: $RHOST_WIN (default win).
"""
import argparse, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cml

HOST = os.environ.get("RHOST_WIN", "win")
BASE = r"C:\chf-rhost"


def ssh(cmd, check=True):
    r = subprocess.run(["ssh", HOST, cmd], capture_output=True, text=True)
    if check and r.returncode:
        sys.exit(f"ssh {HOST}: {cmd[:80]}… failed: {r.stderr.strip()[-400:]}")
    return r.stdout


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("--cfg", nargs="*", default=[]); ap.add_argument("--mods", default="perf")
    ap.add_argument("--modcfg", nargs="*", default=[]); ap.add_argument("--save", default="f831ca37a6967151"); ap.add_argument("--secs", type=int, default=90)
    a = ap.parse_args()
    out = os.path.join(cml.HOME, "win", a.tag)
    shutil.rmtree(out, ignore_errors=True)
    st = os.path.join(out, "stage"); os.makedirs(os.path.join(st, "mods"))
    shutil.copy(os.path.join(cml.ROOT, "build", "d3d8.dll"), st)
    shutil.copy(cml.find_save(a.save), os.path.join(st, "save.dat"))
    for m in filter(None, a.mods.split(",")):
        src = next((os.path.join(b, m) for b in (os.path.join(cml.MODS_REPO, "mods"), os.path.join(cml.ROOT, "tests", "mods")) if os.path.isdir(os.path.join(b, m))), None)
        shutil.copytree(src or sys.exit(f"mod {m}?"), os.path.join(st, "mods", m))
    open(os.path.join(st, "cml_loader.cfg"), "w").write("".join(kv + "\n" for kv in ["mute=1"] + a.cfg))
    open(os.path.join(st, "cml_mods.cfg"), "w").write("".join(kv.replace("=", " = ", 1) + "\n" for kv in a.modcfg))
    d, jid = f"{BASE}\\cml\\{a.tag}", f"cml-{a.tag}-{int(time.time())}"
    print(ssh(f"""if ((Get-PSDrive C).Free -lt 30GB) {{ 'DISK LOW'; exit 9 }}
Remove-Item -Recurse -Force '{d}' -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force '{d}' | Out-Null
$g = '{BASE}\\game'
Get-ChildItem $g -Recurse -File | Where-Object {{ $_.Name -notin 'chantelise.exe','chante.ini','save.dat' }} | ForEach-Object {{
  $t = Join-Path '{d}' $_.FullName.Substring($g.Length + 1); New-Item -ItemType Directory -Force (Split-Path $t) | Out-Null
  New-Item -ItemType HardLink -Path $t -Target $_.FullName | Out-Null }}
Copy-Item "$g\\chante.ini" '{d}'""").strip())
    subprocess.run(["scp", "-q", "-r"] + [os.path.join(st, n) for n in os.listdir(st)] + [f"{HOST}:{d.replace(chr(92), '/')}/"], check=True)
    job = f"""$d = '{d}'
$p = Start-Process -FilePath "$d\\chantelise.unpacked.exe" -WorkingDirectory $d -PassThru
$t0 = Get-Date
while (((Get-Date) - $t0).TotalSeconds -lt {a.secs} -and -not $p.HasExited -and -not (Get-ChildItem "$d\\mods" -Recurse -Filter done.txt)) {{ Start-Sleep -Milliseconds 500 }}
"exited=$($p.HasExited) after $([int]((Get-Date) - $t0).TotalSeconds) s"
if (-not $p.HasExited) {{ Stop-Process -Id $p.Id -Force }}
"""
    open(os.path.join(out, "job.ps1"), "w").write(job)
    q = f"{BASE}\\queue\\{jid}"
    subprocess.run(["scp", "-q", os.path.join(out, "job.ps1"), f"{HOST}:{q.replace(chr(92), '/')}.tmp"], check=True)
    ssh(f"Move-Item '{q}.tmp' '{q}.job.ps1'")
    t0 = time.time()
    while time.time() - t0 < a.secs + 60:
        time.sleep(3)
        if ssh(f"Test-Path '{q}.done'").strip() == "True":
            break
    else:
        print(f"job {jid} not done in time")
    print(ssh(f"Get-Content '{q}.out'; Get-ChildItem '{d}\\mods' -Recurse -Filter *.bmp | Copy-Item -Destination '{d}'", check=False).strip())
    subprocess.run(["scp", "-q", f"{HOST}:{d.replace(chr(92), '/')}/*.bmp", f"{HOST}:{d.replace(chr(92), '/')}/cml.log", out])
    ssh(f"Start-Sleep 1; Remove-Item -Recurse -Force '{d}'; Remove-Item '{q}.*'", check=False)
    print("\n".join(sorted(os.listdir(out))))


if __name__ == "__main__":
    main()
