#!/usr/bin/env python3
"""win_run.py — the unpacked exe with our d3d8.dll on cutestation (real GPU, Microsoft's Direct3D), muted, for a while; fetches cml.log + pictures.

  tools/win_run.py TAG --mods perf [--save SHA] [--cfg k=v ...] [--modcfg mod.k=v ...] [--secs 90] [--during FILE.ps1] [--test tests/lua/x.lua ...]

A folder of its own, C:\\cml-stage\\TAG (win_common's copy of the game, hard links), through the chf-rhost runner's queue; removed afterwards.
Ends when a mod writes done.txt.  display=borderless / exclusive (or --screen, for a mod that switches to them) only when nobody touched the
PC for 10 minutes, and the run ends as soon as somebody does.  --during: PowerShell beside the running game ($p = its process, $d = its folder;
input it makes itself goes through [CmlPc]::Mine([Action]{ ... })).
--test: as `cml test`, over an ssh tunnel to the dev server, one file after the other, then the run ends.  Results: /mnt/ephemeral/chantelise-mod-loader/win/TAG (peaks.txt = how loud, 10 a second).
"""
import argparse, json, os, shutil, subprocess, sys, time
import cml
import win_common as w


PORT = 7900 + os.getpid() % 90


def run_tests(a, d):
    """The tests through a tunnel that ends by itself (stop.txt, or the time is up): no ssh client is killed."""
    tun = subprocess.Popen(["ssh", "-o", "ExitOnForwardFailure=yes", "-L", f"{PORT}:127.0.0.1:{PORT}", w.HOST,
                            f"$t = Get-Date; while (-not (Test-Path '{d}\\stop.txt') -and ((Get-Date) - $t).TotalSeconds -lt {a.secs + 20}) {{ Start-Sleep 1 }}"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    m, bad, t0 = {"port": PORT}, 0, time.time()

    def lua(code):
        try: return cml.lua(m, code)
        except (OSError, ValueError): return False, "no answer"
    while not lua("return mod.edition")[0] and time.time() - t0 < 60:
        time.sleep(1)
    for f in a.test:
        ok, txt = lua(open(f).read())
        t0 = time.time()
        while ok and time.time() - t0 < a.timeout:
            ok2, txt = lua("return TEST and TEST.done and TEST")
            if ok2 and txt not in ("null", "false"):
                t = json.loads(txt); bad += t["fail"]
                print("\n".join(t.get("log", [])) + f"\n{f}: {t['pass']} passed, {t['fail']} failed", flush=True)
                break
            time.sleep(0.5)
        else:
            bad += 1; print(f"{f}: not done ({txt[:300]}); {lua('return TEST and TEST.log')[1]}", flush=True)
    w.ssh(f"New-Item -ItemType File -Force '{d}\\stop.txt' | Out-Null", check=False)
    tun.wait()
    return bad


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("--cfg", nargs="*", default=[]); ap.add_argument("--mods", default="perf")
    ap.add_argument("--modcfg", nargs="*", default=[]); ap.add_argument("--save", default="f831ca37a6967151"); ap.add_argument("--secs", type=int, default=90)
    ap.add_argument("--screen", action="store_true"); ap.add_argument("--during")
    ap.add_argument("--ini", nargs="*", default=[], help="chante.ini: key=value, e.g. winmode=0 (full screen as the game does it)")
    ap.add_argument("--test", nargs="*", default=[]); ap.add_argument("--timeout", type=int, default=150)
    a = ap.parse_args()
    out = os.path.join(cml.HOME, "win", a.tag)
    shutil.rmtree(out, ignore_errors=True)
    st = os.path.join(out, "stage"); os.makedirs(os.path.join(st, "mods"))
    shutil.copy(os.path.join(cml.ROOT, "build", "d3d8.dll"), st)
    if a.save != "@fresh":
        shutil.copy(cml.find_save(a.save), os.path.join(st, "save.dat"))
    for m in filter(None, a.mods.split(",")):
        src = next((os.path.join(b, m) for b in (os.path.join(cml.MODS_REPO, "mods"), os.path.join(cml.ROOT, "tests", "mods")) if os.path.isdir(os.path.join(b, m))), None)
        shutil.copytree(src or sys.exit(f"mod {m}?"), os.path.join(st, "mods", m))
    open(os.path.join(st, "cml_loader.cfg"), "w").write("".join(kv + "\n" for kv in ["mute=1"] + ([f"devserver={PORT}", "keepactive=1"] if a.test else []) + a.cfg))
    open(os.path.join(st, "cml_mods.cfg"), "w").write("".join(kv.replace("=", " = ", 1) + "\n" for kv in a.modcfg))
    w.make_clean()
    d = f"{w.STAGE}\\{a.tag}"
    w.ps(f"Remove-Item -Recurse -Force '{d}' -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force '{d}' | Out-Null\n" + w.FORK + f"Fork-Clean '{d}'\n" + "".join(
        f"(Get-Content '{d}\\chante.ini') -replace '^{kv.split('=')[0]}\\s*=.*', '{kv}' | Set-Content '{d}\\chante.ini'\n" for kv in a.ini))
    w.put([os.path.join(st, n) for n in os.listdir(st)], d + "\\")
    during = open(a.during, encoding="utf-8-sig").read() if a.during else ""
    jid = w.start_job(a.tag, w.watch(f"'{d}'", a.screen or w.takes_screen(a.cfg) or "winmode=0" in a.ini) + f"""$d = '{d}'
$p = Start-Process -FilePath "$d\\chantelise.exe" -WorkingDirectory $d -PassThru; $null = $p.Handle
$t0 = Get-Date
{during}
while (((Get-Date) - $t0).TotalSeconds -lt {a.secs} -and -not $p.HasExited -and -not (Get-ChildItem "$d\\mods" -Recurse -Filter done.txt) -and -not (Test-Path "$d\\stop.txt")) {{ Start-Sleep -Milliseconds 500 }}
"exited=$($p.HasExited) after $([int]((Get-Date) - $t0).TotalSeconds) s"
if (-not $p.HasExited) {{ Stop-Process -Id $p.Id -Force; Wait-Process -Id $p.Id -Timeout 20 -ErrorAction SilentlyContinue }}
[CmlPc]::Quiet()
[CmlPc]::Peaks | Set-Content "$d\\peaks.txt"
Get-ChildItem "$d\\mods" -Recurse -Filter *.bmp | Copy-Item -Destination $d
""")
    failed = run_tests(a, d) if a.test else 0
    print(w.wait_job(jid, a.secs + 90) or f"job {jid} not done in time")
    subprocess.run(["scp", "-q", f"{w.HOST}:{w.win(d)}/*.bmp", out], stderr=subprocess.DEVNULL)
    for f in ("cml.log", "cml_crash.log", "peaks.txt"):
        subprocess.run(["scp", "-q", f"{w.HOST}:{w.win(d)}/{f}", out], stderr=subprocess.DEVNULL)
    shutil.rmtree(st)
    w.ssh(f"Remove-Item -Recurse -Force '{d}'", check=False)
    print("\n".join(sorted(os.listdir(out))))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
