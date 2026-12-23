#!/usr/bin/env python3
"""cml — run the REAL retail Chantelise with the mod loader in it, under wine, for agents and tests.

  tools/cml up R [--exe unpacked|steam] [--mods hello,...] [--save @fresh|SHA|PATH] [--cfg k=v ...] [--modcfg mod.k=v ...] [--no-proxy]
  tools/cml ping R                       # frame / armed / edition / presents (no Lua)
  tools/cml lua R 'return mod.edition'   # Lua on the engine thread, JSON result; -f FILE for a file
  tools/cml wait R 'expr'                # poll a Lua expression until truthy
  tools/cml shot R [OUT.png] [--x|--game] # the output of the next Present (--game: the render-scale game buffer, --x: the X screen)
  tools/cml log R [-n 40]                # tail of cml.log
  tools/cml replay R leg-16-palace [--mods ..]   # a whole recording: does it end as retail did?
  tools/cml down R | down --all
  tools/cml ls

Forked from ../sotes-mod-loader/tools/sml.py.  Everything lives under $CML_HOME
(/mnt/ephemeral/chantelise-mod-loader): its OWN wine prefix (copies per parallel run), one Xvfb per run,
run dirs of symlinked game assets + a hard-linked exe + copied save/ini.  Processes are stopped by pid
only; `wineserver -k` only on the run's own prefix.

Exes: `unpacked` = the Steamless exe (../chantelise-foss `game/`); `steam` = the SteamStub exe — under wine
there is no Steam client, so SteamStub stops at "Application load error 5:0000065434" after imports
resolve: `up` then only proves the DllMain attach (the full Steam check runs on cutestation with Steam).

Saves: @fresh (no save.dat), a sha256 prefix of a blob in $CHF_EPHE/saves/, or a
path (.sav.gz or raw save.dat).
"""
import argparse
import binascii
import glob
import gzip
import hashlib
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time

HOME = os.environ.get("CML_HOME", "/mnt/ephemeral/chantelise-mod-loader")
PREFIX = os.path.join(HOME, "prefix")
RUNS = os.path.join(HOME, "runs")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOSS = os.environ.get("CHF_ROOT", "/opt/src/chantelise-foss")
EPHE = os.environ.get("CHF_EPHE", "/mnt/ephemeral/chantelise-foss")
MODS_REPO = os.environ.get("CML_MODS", "/opt/src/chantelise-mods")
STAGED = os.path.join(EPHE, "game")
EXES = {"unpacked": os.path.join(STAGED, "chantelise.unpacked.exe"), "steam": os.path.join(STAGED, "chantelise.exe")}
ASSETS = ["bgm", "bin", "bmpdata.bin", "lnkdatas.bin", "locdatas.bin", "xfile", "chan_op.wmv", "chan_manual", "custom.exe"]
LOG = "cml.log"



# the launcher's recommended pad layout (launcher/core/src/recetini.rs PAD_RECOMMENDED)
PAD_RECOMMENDED = dict(zip(["pad1%d" % i for i in range(9)] + ["skill1%d" % i for i in range(5)],
                           [40, 41, 42, 43, 44, 45, 46, 47, 51, 48, 49, 50, 52, 53]))


def set_ini(path, items):
    """chante.ini edits: section.key=v; keeps every other line (the game's own GetPrivateProfileInt reads it)."""
    sets = []
    for it in items:
        if it == "pad=recommended":
            sets += [("option", k, str(v)) for k, v in PAD_RECOMMENDED.items()]
            continue
        sk, v = it.split("=", 1)
        sec, k = sk.split(".", 1)
        sets.append((sec, k, v))
    lines = open(path, newline="").read().splitlines()
    for sec, k, v in sets:
        cur, hit, end = None, None, None
        for i, l in enumerate(lines):
            t = l.strip()
            if t.startswith("["):
                if cur == sec.lower() and end is None:
                    end = i
                cur = t.strip("[]").lower()
            elif cur == sec.lower() and t.split("=", 1)[0].strip().lower() == k.lower():
                hit = i
        if hit is not None:
            lines[hit] = f"{k}={v}"
        elif end is not None:
            lines.insert(end, f"{k}={v}")
        elif cur == sec.lower():
            lines.append(f"{k}={v}")
        else:
            lines += [f"[{sec}]", f"{k}={v}"]
    open(path, "w", newline="").write("\r\n".join(lines) + "\r\n")

def die(msg, code=1):
    print(msg, file=sys.stderr)
    sys.exit(code)


def run_dir(r):
    return os.path.join(RUNS, r)


def meta(r):
    p = os.path.join(run_dir(r), "run.json")
    if not os.path.exists(p):
        die(f"no run {r} (cml up {r})")
    return json.load(open(p))


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def slot_prefix(slot):
    return PREFIX if slot == 0 else f"{PREFIX}-{slot}"


def ensure_prefix():
    if not os.path.exists(os.path.join(PREFIX, "system.reg")):
        os.makedirs(PREFIX, exist_ok=True)
        subprocess.run(["wineboot", "-i"], env=dict(os.environ, WINEPREFIX=PREFIX, WINEDEBUG="-all"),
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["wineserver", "-w"], env=dict(os.environ, WINEPREFIX=PREFIX))


def free_slot():
    """one run per wine prefix (one wineserver each; never touch another run's).  Slot 0 = the base prefix."""
    used = set()
    for r in os.listdir(RUNS) if os.path.isdir(RUNS) else []:
        p = os.path.join(RUNS, r, "run.json")
        if os.path.exists(p):
            m = json.load(open(p))
            if alive(m["game_pid"]):
                used.add(m.get("slot", 0))
    slot = next(i for i in range(64) if i not in used)
    if slot and not os.path.exists(os.path.join(slot_prefix(slot), "system.reg")):
        ensure_prefix()
        subprocess.run(["cp", "-a", PREFIX, slot_prefix(slot)], check=True)
    return slot


NULL_SINK = "cml_silent"


def silent_sink():
    """a PipeWire/Pulse null sink: DirectSound keeps a real device, nothing reaches the speakers."""
    try:
        sinks = subprocess.run(["pactl", "list", "short", "sinks"], capture_output=True, text=True, timeout=5).stdout
        if NULL_SINK not in sinks:
            subprocess.run(["pactl", "load-module", "module-null-sink", f"sink_name={NULL_SINK}",
                            f"sink_properties=device.description={NULL_SINK}"], capture_output=True, timeout=5)
        return NULL_SINK
    except (OSError, subprocess.SubprocessError):
        return None


def wine_env(display, port, slot, proxy):
    e = dict(os.environ)
    ov = "mscoree,mshtml="
    if proxy:
        ov = "d3d8=n,b;" + ov
    e.update(WINEPREFIX=slot_prefix(slot), WINEDEBUG="-all", WINEDLLOVERRIDES=ov, DISPLAY=display,
             CML_DEVSERVER=str(port))
    sink = silent_sink()
    if sink:
        e["PULSE_SINK"] = sink
    else:
        e["WINEDLLOVERRIDES"] += ";winepulse.drv,winealsa.drv=d"
    return e


def free_display():
    for n in range(400, 500):
        if not os.path.exists(f"/tmp/.X11-unix/X{n}") and not os.path.exists(f"/tmp/.X{n}-lock"):
            return n
    die("no free X display")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def find_save(spec):
    if os.path.exists(spec):
        return spec
    spec = spec[5:] if spec.startswith("save:") else spec
    hits = sorted(glob.glob(os.path.join(EPHE, "saves", spec + "*.dat")))
    if len(hits) != 1:
        die(f"save {spec}: {len(hits)} matches in {EPHE}/saves")
    return hits[0]


def movie_save(path):
    """a flat trace's {"savefile": "../_saves/<sha>.sav.gz"} (relative to the trace) -> a save path"""
    for line in open(path):
        if line.startswith("{") and '"savefile"' in line:
            rel = json.loads(line)["savefile"]
            if rel == "@fresh":
                return "@fresh"
            if rel.startswith("save:"):
                return find_save(rel)
            p = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(path)), rel))
            return p if os.path.exists(p) else find_save(os.path.basename(rel).split(".")[0])
    return None


def resolve_movie(spec):
    """a path, or a chantelise-foss scenario name (tests/scenarios/<name>/trace.jsonl)"""
    if os.path.exists(spec):
        return spec
    p = os.path.join(FOSS, "tests", "scenarios", spec, "trace.jsonl")
    if os.path.exists(p):
        return p
    die(f"movie {spec}: no such file or chantelise-foss scenario")


# ── the dev-server client ─────────────────────────────────────────────────────
def request(m, line, timeout=30):
    s = socket.create_connection(("127.0.0.1", m["port"]), timeout=timeout)
    s.sendall(line.encode() + b"\n")
    buf = b""
    while not buf.endswith(b"\n"):
        k = s.recv(65536)
        if not k:
            break
        buf += k
    s.close()
    txt = buf.decode(errors="replace").rstrip("\n")
    st, _, payload = txt.partition(" ")
    out, i = [], 0
    while i < len(payload):
        c = payload[i]
        if c == "\\" and i + 1 < len(payload):
            out.append({"n": "\n", "r": "\r", "\\": "\\"}.get(payload[i + 1], payload[i + 1]))
            i += 2
        else:
            out.append(c)
            i += 1
    return st == "ok", "".join(out)


def lua(m, code, timeout=30):
    return request(m, "lua " + binascii.hexlify(code.encode()).decode(), timeout)


def read_log(d):
    p = os.path.join(d, LOG)
    return open(p, errors="replace").read() if os.path.exists(p) else ""


# ── commands ──────────────────────────────────────────────────────────────────
def cmd_up(a):
    exe_src = EXES.get(a.exe) or die(f"--exe: {' | '.join(EXES)}")
    d = run_dir(a.run)
    if os.path.exists(os.path.join(d, "run.json")) and alive(meta(a.run)["game_pid"]):
        die(f"run {a.run} is up (cml down {a.run})")
    kept_modcfg = None   # --keep-modcfg: the run's saved mod settings survive the run dir's rebuild
    if getattr(a, "keep_modcfg", False) and os.path.exists(os.path.join(d, "cml_mods.cfg")):
        kept_modcfg = open(os.path.join(d, "cml_mods.cfg")).read()
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    if kept_modcfg is not None:
        open(os.path.join(d, "cml_mods.cfg"), "w").write(kept_modcfg)
    for f in ASSETS:
        src = os.path.join(STAGED, f)
        if os.path.exists(src):
            os.symlink(os.path.realpath(src), os.path.join(d, f))
    shutil.copy(os.path.join(STAGED, "chante.ini"), d)
    if getattr(a, "ini", None):
        set_ini(os.path.join(d, "chante.ini"), a.ini)
    for it in getattr(a, "put", None) or []:                    # small files for a test (a boot state, a cfg)
        n, _, txt = it.partition("=")
        open(os.path.join(d, n), "w").write(txt.replace("\\n", "\n"))
    try:
        os.link(exe_src, os.path.join(d, "chantelise.exe"))      # hard link: the app dir stays the run dir
    except OSError:
        shutil.copy(exe_src, os.path.join(d, "chantelise.exe"))
    if not a.no_proxy:
        dll = os.path.join(ROOT, "build", "d3d8.dll")
        if not os.path.exists(dll):
            die("no build/d3d8.dll — nix develop --command make -C core")
        shutil.copy(dll, d)
        for x in getattr(a, "dll", None) or []:
            shutil.copy(x, d)
        os.makedirs(os.path.join(d, "mods"))
        for mname in filter(None, (a.mods or "").split(",")):
            for base in (os.path.join(MODS_REPO, "mods"), os.path.join(ROOT, "examples"), os.path.join(ROOT, "tests", "mods")):
                src = os.path.join(base, mname)
                if os.path.isdir(src):
                    if not os.path.exists(os.path.join(src, "init.lua")) and os.path.exists(os.path.join(src, mname + ".dll")):
                        shutil.copy(os.path.join(src, mname + ".dll"), os.path.join(d, "mods"))   # native mod
                    else:
                        shutil.copytree(src, os.path.join(d, "mods", mname))
                    break
            else:
                die(f"mod {mname}: not in {MODS_REPO}/mods, examples/ or tests/mods/")
        cfg = {}
        if a.lockstep or a.movie or a.record:
            cfg.update(lockstep="1", pace=a.pace or ("realtime" if a.record else "turbo"))
            if a.end_at: cfg["end_at"] = str(a.end_at)
            if a.hash_every: cfg["hash_every"] = str(a.hash_every)
            if a.dump_at: cfg["dump_at"] = a.dump_at
            if a.movie:
                cut = getattr(a, "cut", None)
                with open(a.movie) as src, open(os.path.join(d, "movie.jsonl"), "w") as dst:
                    for line in src:   # --cut F: the movie's input up to frame F only (then the run is yours)
                        if cut is not None and line.startswith('{"frame') and json.loads(line)["frame"] >= cut:
                            dst.write(json.dumps({"frame": cut, "buttons": "0x0000"}) + "\n")
                            break
                        dst.write(line)
                cfg["movie"] = "movie.jsonl"
            if a.record:
                cfg["record"] = "record.jsonl"
            vol = a.volatile or (VOLATILE if os.path.exists(VOLATILE) else None)
            if vol:
                with open(os.path.join(d, "volatile.txt"), "w") as vf:   # + the structural D3D environment
                    vf.write(open(vol).read())
                    if os.path.exists(ENV_D3D):
                        vf.write(open(ENV_D3D).read())
                cfg["volatile"] = "volatile.txt"
        for kv in a.cfg or []:
            k, _, v = kv.partition("=")
            cfg[k] = v
        with open(os.path.join(d, "cml_loader.cfg"), "w") as f:
            for k, v in cfg.items():
                f.write(f"{k}={v}\n")
        # cml_mods.cfg: per-mod values ("<modid>.<key>=v"), as the display page saves them.  A run starts from the
        # given values only (a reused run dir would otherwise carry a mod's saved state into the next run / det side)
        # unless --keep-modcfg.
        mc = os.path.join(d, "cml_mods.cfg")
        if not getattr(a, "keep_modcfg", False):
            with open(mc, "w") as f:
                for kv in getattr(a, "modcfg", None) or []:
                    k, _, v = kv.partition("=")
                    f.write(f"{k} = {v}\n")
    if a.save is None and a.movie:
        a.save = movie_save(a.movie) or "@fresh"
    if a.save is None:
        a.save = "@fresh"
    if a.save != "@fresh":
        src = find_save(a.save)
        raw = gzip.open(src).read() if src.endswith(".gz") else open(src, "rb").read()
        open(os.path.join(d, "save.dat"), "wb").write(raw)

    import fcntl
    ensure_prefix()
    lk = open(os.path.join(HOME, "display.lock"), "w")
    fcntl.flock(lk, fcntl.LOCK_EX)        # parallel `up`s claim display + port + prefix slot one at a time
    disp, port, slot = free_display(), free_port(), free_slot()
    log = open(os.path.join(d, "x.log"), "w")
    xv = subprocess.Popen(["Xvfb", f":{disp}", "-screen", "0", f"{getattr(a, 'screen', None) or '2560x1600'}x24", "-nolisten", "tcp"],
                          stdout=log, stderr=log, start_new_session=True)
    for _ in range(100):
        if os.path.exists(f"/tmp/.X11-unix/X{disp}"):
            break
        time.sleep(0.05)
    wl = open(os.path.join(d, "wine.log"), "w")
    env = wine_env(f":{disp}", port, slot, not a.no_proxy)
    if getattr(a, "no_sound", False):
        env["WINEDLLOVERRIDES"] += ";dmime=d"
    for x in getattr(a, "dll", None) or []:
        env["WINEDLLOVERRIDES"] += f";{os.path.splitext(os.path.basename(x))[0]}=n"
    g = subprocess.Popen(["wine", "chantelise.exe"], cwd=d, env=env,
                         stdout=wl, stderr=wl, start_new_session=True)
    m = {"run": a.run, "exe": a.exe, "proxy": not a.no_proxy, "display": f":{disp}", "port": port, "xvfb_pid": xv.pid,
         "game_pid": g.pid, "slot": slot, "dir": d, "started": time.time()}
    json.dump(m, open(os.path.join(d, "run.json"), "w"), indent=1)
    fcntl.flock(lk, fcntl.LOCK_UN)
    t0 = time.time()
    while time.time() - t0 < a.timeout:
        if not alive(g.pid):
            die(f"game exited during boot — cml log {a.run}", 2)
        log_txt = read_log(d)
        if a.no_proxy:
            if time.time() - t0 > a.settle:
                print(f"{a.run}: up (no proxy) display {m['display']} dir {d}")
                return
        elif a.exe == "steam":
            if "attach host=" in log_txt and time.time() - t0 > 8:
                up = "bring-up" in log_txt
                print(f"{a.run}: steam exe — attach logged; bring-up {'REACHED' if up else 'not reached (no Steam client)'}"
                      f" display {m['display']} dir {d}")
                return
        else:
            try:
                ok, txt = request(m, "ping", timeout=2)
                if ok and "armed=1" in txt:
                    print(f"{a.run}: up ({txt}) display {m['display']} port {port} dir {d}")
                    return
            except OSError:
                pass
        time.sleep(0.5)
    die(f"{a.run}: not up after {a.timeout}s — cml log {a.run}", 3)


def cmd_ping(a):
    ok, txt = request(meta(a.run), "ping", timeout=5)
    print(txt)
    sys.exit(0 if ok else 1)


def cmd_lua(a):
    code = open(a.file).read() if a.file else " ".join(a.code)
    ok, txt = lua(meta(a.run), code, timeout=a.timeout)
    print(txt)
    sys.exit(0 if ok else 1)


def cmd_wait(a):
    """poll a Lua expression until truthy (prints its last value); exit 4 on timeout"""
    m = meta(a.run)
    t0, txt = time.time(), ""
    while time.time() - t0 < a.timeout:
        ok, txt = lua(m, a.expr)
        if not ok:
            die(txt)
        if txt not in ("null", "false", "0", '""'):
            print(txt)
            return
        time.sleep(a.every)
    print(f"timeout; last = {txt}")
    sys.exit(4)


def winpath(p):
    return "Z:" + os.path.realpath(p).replace("/", "\\")


def cmd_shot(a):
    """the back buffer of the next Present (the game's own frame); --x = the whole X screen"""
    m = meta(a.run)
    out = a.out or os.path.join(m["dir"], f"shot-{int(time.time() * 1000)}.png")
    if not a.x and m.get("proxy"):
        bmp = os.path.join(m["dir"], f"_shot-{int(time.time() * 1000)}.bmp")   # unique: the log line is the done-signal
        if os.path.exists(bmp):
            os.unlink(bmp)
        ok, txt = lua(m, f"return mod.screen.shot([[{winpath(bmp)}]], '{'game' if a.game else 'output'}')")
        if ok and txt == "true":
            # the "[shot] … -> path" log line is written after fclose: wait for it so the BMP is complete
            want, t0 = f"-> {winpath(bmp)}", time.time()
            while want not in read_log(m["dir"]) and time.time() - t0 < 10:
                time.sleep(0.1)
            subprocess.run(["magick", bmp, out], check=True)
            os.unlink(bmp)
            print(out)
            return
        print(f"back-buffer shot failed ({txt}); falling back to the X screen", file=sys.stderr)
    xwd = subprocess.run(["xwd", "-root", "-display", m["display"], "-silent"], capture_output=True, check=True).stdout
    subprocess.run(["magick", "xwd:-", out], input=xwd, check=True)
    print(out)


def cmd_tap(a):
    """rd-style input (U D L R A B C X Y 1-5, '.', '~', *N), one token per tick; --wait blocks until played"""
    m = meta(a.run)
    ok, txt = lua(m, f"return dev.tap([[{' '.join(a.spec)}]])")
    if not ok:
        die(txt)
    if a.wait:
        t0 = time.time()
        while time.time() - t0 < a.timeout:
            ok, txt = lua(m, "return dev.tap_left()")
            if txt == "0":
                break
            time.sleep(0.2)
    print(txt)


def cmd_test(a):
    """run a Lua test file in the dev env; it sets TEST = {done, pass, fail, log}; exit 1 on any failure"""
    m = meta(a.run)
    ok, txt = lua(m, open(a.file).read())
    if not ok:
        die(txt)
    t0 = time.time()
    while time.time() - t0 < a.timeout:
        ok, txt = lua(m, "return TEST and TEST.done and TEST")
        if ok and txt not in ("null", "false"):
            t = json.loads(txt)
            for line in t.get("log", []):
                print(line)
            print(f"{a.file}: {t['pass']} passed, {t['fail']} failed")
            sys.exit(1 if t["fail"] else 0)
        time.sleep(0.25)
    die(f"{a.file}: not done after {a.timeout}s", 4)


def cmd_log(a):
    lines = read_log(meta(a.run)["dir"]).splitlines()
    print("\n".join(lines[-a.n:]))


def stop(m):
    for k in ("game_pid", "xvfb_pid"):
        pid = m.get(k)
        if pid and alive(pid):
            try:
                os.killpg(pid, signal.SIGTERM)
            except OSError:
                pass
    for _ in range(50):
        if not any(m.get(k) and alive(m[k]) for k in ("game_pid", "xvfb_pid")):
            return
        time.sleep(0.2)
    for k in ("game_pid", "xvfb_pid"):
        pid = m.get(k)
        if pid and alive(pid):
            try:
                os.killpg(pid, signal.SIGKILL)
            except OSError:
                pass


def cmd_down(a):
    runs = sorted(os.listdir(RUNS)) if a.all else [a.run]
    for r in runs:
        p = os.path.join(RUNS, r, "run.json")
        if os.path.exists(p):
            m = json.load(open(p))
            was_up = alive(m["game_pid"])
            stop(m)
            if was_up:   # that run's own prefix only
                subprocess.run(["wineserver", "-k"], env=dict(os.environ, WINEPREFIX=slot_prefix(m.get("slot", 0))),
                               stderr=subprocess.DEVNULL)
            print(f"{r}: down")


def cmd_ls(a):
    for r in sorted(os.listdir(RUNS)) if os.path.isdir(RUNS) else []:
        p = os.path.join(RUNS, r, "run.json")
        if os.path.exists(p):
            m = json.load(open(p))
            up = "game_pid" in m and alive(m["game_pid"])   # a script's own run may lack keys
            print(f"{r:16} {m.get('exe', '?'):8} {'proxy' if m.get('proxy') else 'vanilla':7} "
                  f"{'UP' if up else 'down':5} {m.get('display', '?')} port {m.get('port', '?')}")


def lockstep_args(p):
    p.add_argument("--lockstep", action="store_true", help="deterministic run (core/lockstep.h)")
    p.add_argument("--movie", type=lambda v: resolve_movie(v), help="flat trace to replay (path or chantelise-foss scenario); implies --lockstep")
    p.add_argument("--cut", type=int, help="replay the movie's input only up to this frame (pad released there)")
    p.add_argument("--record", action="store_true", help="record the real input to <run>/record.jsonl (lockstep, realtime)")
    p.add_argument("--pace", choices=["turbo", "realtime"])
    p.add_argument("--end-at", type=int); p.add_argument("--hash-every", type=int); p.add_argument("--dump-at")
    p.add_argument("--volatile", help="dword addresses masked in the state hash")


# ── state dumps (core/lockstep.c dump_state: "CMLD" v1 frame lo hi, then {va, 4096 B} per non-zero page) ──
def read_dump(path):
    import struct
    b = open(path, "rb").read()
    magic, ver, frame, lo, hi = struct.unpack_from("<5I", b, 0)
    if magic != 0x444C4D43:
        die(f"{path}: not a CMLD dump")
    if ver >= 2:
        npages, o = struct.unpack_from("<I", b, 20)[0], 24
    else:
        npages, o = (len(b) - 20) // 4100, 20
    pages = {}
    for _ in range(npages):
        va = struct.unpack_from("<I", b, o)[0]
        pages[va] = b[o + 4:o + 4100]
        o += 4100
    ext = b[o:o + (1 << 17)] if ver >= 2 else None
    return frame, lo, hi, pages, ext


def is_ext(ext, v):
    return ext is not None and v >= 0x10000 and (ext[v >> 15] >> ((v >> 12) & 7)) & 1


def diff_dumps(pa, pb, vol=(), ptrs=None):
    """-> sorted list of (addr, a, b) dword diffs outside `vol`; with `ptrs` (a list), diffs whose two values
    are both external pointers (non-exe mappings in their own run) go there instead"""
    import struct
    _, _, _, A, ea = read_dump(pa)
    _, _, _, B, eb = read_dump(pb)
    z = bytes(4096)
    out = []
    for va in sorted(set(A) | set(B)):
        x, y = A.get(va, z), B.get(va, z)
        if x == y:
            continue
        xa, ya = struct.unpack("<1024I", x), struct.unpack("<1024I", y)
        for i in range(1024):
            if xa[i] != ya[i] and va + 4 * i not in vol:
                t = (va + 4 * i, xa[i], ya[i])
                if ptrs is not None and is_ext(ea, xa[i]) and is_ext(eb, ya[i]):
                    ptrs.append(t)
                else:
                    out.append(t)
    return out


def volatile_set():
    """volatile.txt (learned) + env-d3d.txt (structural D3D environment)"""
    return read_volatile(VOLATILE) | read_volatile(ENV_D3D)


def read_volatile(path):
    if not path or not os.path.exists(path):
        return set()
    out = set()
    for l in open(path):
        if not l.strip() or l.startswith("#"):
            continue
        t = l.split()[0]
        if "-" in t:   # lo-hi inclusive dword range
            lo, hi = (int(x, 16) & ~3 for x in t.split("-"))
            out.update(range(lo, hi + 4, 4))
        else:
            out.add(int(t, 16) & ~3)
    return out


def ranges(diffs, gap=16):
    """group dword diffs into address ranges"""
    out = []
    for a, x, y in diffs:
        if out and a - out[-1][1] <= gap:
            out[-1][1] = a; out[-1][2] += 1
        else:
            out.append([a, a, 1])
    return out


def cmd_diffdump(a):
    vol = read_volatile(a.volatile) | read_volatile(ENV_D3D)
    d = diff_dumps(a.a, a.b, vol)
    print(f"{len(d)} dword diff(s) outside {len(vol)} volatile")
    for lo, hi, n in ranges(d)[:a.n]:
        ex = next(t for t in d if t[0] == lo)
        print(f"  {lo:08x}..{hi + 4:08x} {n:6d} dw   e.g. {ex[1]:08x} vs {ex[2]:08x}")


DET = os.environ.get("CML_DET", "det")   # the run name of `det`: one per agent
VOLATILE = os.path.join(ROOT, "tests", "lockstep", "volatile.txt")
ENV_D3D = os.path.join(ROOT, "tests", "lockstep", "env-d3d.txt")
ENV_SIZE = os.path.join(ROOT, "tests", "lockstep", "env-size.txt")
ENV_DRAW = os.path.join(ROOT, "tests", "lockstep", "env-draw.txt")


def wait_result(m, timeout):
    t0 = time.time()
    while time.time() - t0 < timeout:
        for line in read_log(m["dir"]).splitlines():
            if line.startswith("RESULT "):
                return dict(kv.split("=", 1) for kv in line.split()[1:])
        if "[crash] exception" in read_log(m["dir"]):
            die(f"{m['run']}: the game crashed before RESULT — cml log {m['run']}", 2)
        if not alive(m["game_pid"]):
            die(f"{m['run']}: game exited before RESULT — cml log {m['run']}", 2)
        time.sleep(0.5)
    die(f"{m['run']}: no RESULT after {timeout}s", 3)


def det_reuse(tag):
    """the kept dump + log of an earlier det side (det-out/<tag>.{rmld,log})"""
    keep = os.path.join(RUNS, DET + "-out")
    log = open(os.path.join(keep, f"{tag}.log"), errors="replace").read().splitlines()
    res = next((dict(kv.split("=", 1) for kv in l.split()[1:]) for l in log if l.startswith("RESULT ")), {})
    return res, [l for l in log if l.startswith("hash f")], os.path.join(keep, f"{tag}.cmld")


def det_run(name, a, mods, save, cfg=None):
    ns = argparse.Namespace(run=name, exe="unpacked", mods=mods, save=save, cfg=(a.cfg or []) + (cfg or []), no_proxy=False, settle=0,
                            modcfg=getattr(a, "modcfg", None),
                            timeout=120, lockstep=True, movie=a.movie, record=False, pace="turbo", end_at=a.end_at,
                            hash_every=a.hash_every, dump_at=",".join([str(a.end_at)] + [str(x) for x in a.also_dump]), volatile=VOLATILE if os.path.exists(VOLATILE) else None)
    with open(os.devnull, "w") as dn:
        old = sys.stdout; sys.stdout = dn
        try:
            cmd_up(ns)
        finally:
            sys.stdout = old
    m = meta(name)
    res = wait_result(m, a.timeout)
    hashes = [l for l in read_log(m["dir"]).splitlines() if l.startswith("hash f")]
    dump = os.path.join(m["dir"], f"state_f{a.end_at:06d}.cmld")
    t0 = time.time()
    while not os.path.exists(dump) and time.time() - t0 < 30:
        time.sleep(0.2)
    cmd_down(argparse.Namespace(run=name, all=False))
    keep = os.path.join(RUNS, DET + "-out")
    os.makedirs(keep, exist_ok=True)
    kept = os.path.join(keep, f"{a.tag}.cmld")
    shutil.move(dump, kept)
    for f in a.also_dump:
        x = os.path.join(m["dir"], f"state_f{f:06d}.cmld")
        if os.path.exists(x):
            shutil.move(x, os.path.join(keep, f"{a.tag}_f{f}.cmld"))
    shutil.copy(os.path.join(m["dir"], LOG), os.path.join(keep, f"{a.tag}.log"))
    return res, hashes, kept


def lua_errors(text):
    """The log lines of a mod's or the loader's Lua failing: the game goes on, the mod does not."""
    return [l for l in text.splitlines() if re.search(r"^\[(ui|lua|cfg|store|exec|hook)\].*(\berror\b|failed|disabling|handler removed)|table overflow", l, re.I)]


def cmd_replay(a):
    """replay chantelise-foss scenarios to their end: same random numbers and scene there as retail's own recording = nothing drifted"""
    bad = 0
    for sc in a.scenario:
        a.movie = resolve_movie(sc)
        if '{"wait"' in open(a.movie).read():
            print(f"SKIP     {sc}: a segmented trace (waits for anchors), only rhost plays it")
            continue
        with open(os.path.join(os.path.dirname(a.movie), "expected.wine-headless.json")) as f:
            exp = json.load(f)
        a.end_at, a.hash_every, a.also_dump, a.tag = int(exp["frame"]), 0, [], "replay"
        t0 = time.time()
        res, _, _ = det_run(a.run, a, a.mods or "", movie_save(a.movie) or "@fresh")
        errs = lua_errors(read_log(run_dir(a.run)))
        ok = res["rng"] == exp["rng"] and res["scene"] == str(exp["scene"]) and not errs
        bad += not ok
        sv = os.path.join(run_dir(a.run), "save.dat")
        sha = hashlib.sha256(open(sv, "rb").read()).hexdigest()[:12] if os.path.exists(sv) else "-"
        print(f"{'SAME' if ok else 'DRIFTED'}  {os.path.basename(os.path.dirname(a.movie)):22} tick {exp['frame']:>6}  rng {res['rng']} / {exp['rng']}  "
              f"scene {res['scene']} / {exp['scene']}  {time.time() - t0:.0f} s  save.dat {sha}  mods {a.mods or '-'}", flush=True)
        for l in errs[:5]:
            print("     log: " + l[:300])
    sys.exit(1 if bad else 0)


def cmd_det(a):
    """replay MOVIE with and without --mods (or twice the same: --calibrate / no --mods) and compare state"""
    save = a.save or (movie_save(a.movie) if a.movie else None) or "@fresh"
    sides = [("base", a.base or "", a.cfg_a), ("mod", a.mods or a.base or "", a.cfg_b)]
    if a.calibrate:
        sides = [("cal1", a.base or "", a.cfg_a), ("cal2", a.base or "", a.cfg_a)]
    out = {}
    for tag, mods, cfg in sides:
        name = DET              # one run dir for both sides: the game keeps its path in memory
        a.tag = tag
        print(f"{name}: mods={mods or '-'} cfg={' '.join((a.cfg or []) + (cfg or [])) or '-'} movie={a.movie or '-'} "
              f"save={save} end_at={a.end_at} ...", flush=True)
        out[tag] = det_reuse(tag) if a.reuse else det_run(name, a, mods, save, cfg)
        print(f"  RESULT {out[tag][0]}")
    (ra, ha, da), (rb, hb, db) = out[sides[0][0]], out[sides[1][0]]
    vol = read_volatile(VOLATILE) if a.calibrate else volatile_set()
    if not a.calibrate and sorted(a.cfg_a or []) != sorted(a.cfg_b or []):
        vol |= read_volatile(ENV_SIZE)
        print(f"  sides differ in cfg: render-size fields masked ({os.path.relpath(ENV_SIZE, ROOT)})")
    if not a.calibrate and sides[0][1] != sides[1][1] and os.path.exists(ENV_DRAW):
        vol |= read_volatile(ENV_DRAW)
        print(f"  sides differ in mods: 2D draw scratch masked ({os.path.relpath(ENV_DRAW, ROOT)})")
    ptrs = [] if not a.calibrate else None
    d = diff_dumps(da, db, vol, ptrs)
    if a.calibrate:
        new = vol | {x[0] for x in d}
        for f in a.also_dump:
            pa, pb = (os.path.join(RUNS, DET + "-out", f"{t}_f{f}.cmld") for t, _, _ in sides)
            if os.path.exists(pa) and os.path.exists(pb):
                new |= {x[0] for x in diff_dumps(pa, pb, vol)}
        os.makedirs(os.path.dirname(VOLATILE), exist_ok=True)
        with open(VOLATILE, "w") as f:
            f.write("# cml lockstep volatile dwords: differ between two identical runs (pointers / handles / env).\n"
                    "# Learned by `cml det --calibrate`; masked in the state hash + dump diff.\n")
            for x in sorted(new):
                f.write(f"{x:08x}\n")
        print(f"calibrated {VOLATILE}: {len(vol)} -> {len(new)} address(es)")
        for lo, hi, n in ranges(d)[:20]:
            print(f"  {lo:08x}..{hi + 4:08x} {n} dw")
        return
    first = next((x for x, y in zip(ha, hb) if x != y), None)
    for f in a.also_dump:
        pa, pb = (os.path.join(RUNS, DET + "-out", f"{t}_f{f}.cmld") for t, _, _ in sides)
        if os.path.exists(pa) and os.path.exists(pb):
            dd = diff_dumps(pa, pb, vol)
            print(f"  f{f}: {len(dd)} dword diff(s)")
            for lo, hi, n in ranges(dd)[:12]:
                ex = next(t for t in dd if t[0] == lo)
                print(f"    {lo:08x}..{hi + 4:08x} {n:6d} dw   e.g. {ex[1]:08x} vs {ex[2]:08x}")
    errs = [] if a.calibrate else [f"{t}: {l}" for t, _, _ in sides for l in lua_errors(open(os.path.join(RUNS, DET + "-out", f"{t}.log"), errors="replace").read())]
    for l in errs[:5]:
        print("  LUA ERROR " + l[:300])
    same = not d
    print(f"{'IDENTICAL' if same else 'DIFFERENT'}: {len(d)} dword diff(s) at f{a.end_at} (outside {len(vol)} volatile); "
          f"hash lines {len(ha)}/{len(hb)}, first differing: {first or '-'}")
    if ptrs:
        print(f"  + {len(ptrs)} external-pointer diff(s) (both values point into non-exe mappings: heap / COM / DLL "
              f"addresses shifted by the loader's allocations — not game state):")
        for t in ptrs[:8]:
            print(f"    {t[0]:08x}: {t[1]:08x} vs {t[2]:08x}")
    for lo, hi, n in ranges(d)[:20]:
        ex = next(t for t in d if t[0] == lo)
        print(f"  {lo:08x}..{hi + 4:08x} {n:6d} dw   e.g. {ex[1]:08x} vs {ex[2]:08x}")
    sys.exit(0 if same and not errs else 1)


def main():
    ap = argparse.ArgumentParser(prog="cml", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest="cmd", required=True)
    p = sp.add_parser("up"); p.add_argument("run"); p.add_argument("--exe", default="unpacked")
    p.add_argument("--mods"); p.add_argument("--save"); p.add_argument("--cfg", nargs="*")
    p.add_argument("--modcfg", nargs="*", help="cml_mods.cfg <modid>.<key>=v (per-mod saved settings)")
    p.add_argument("--put", nargs="*", help="NAME=TEXT: a file in the game dir before the start (\\n = newline)")
    p.add_argument("--ini", nargs="*", help="chante.ini <section>.<key>=v (e.g. option.pad18=51; 'pad=recommended' = "
                   "the launcher's recommended pad layout)")
    p.add_argument("--keep-modcfg", action="store_true", help="keep the run dir's cml_mods.cfg (restart persistence)")
    p.add_argument("--no-proxy", action="store_true", help="vanilla: no d3d8.dll (baseline)")
    p.add_argument("--dll", nargs="*", help="extra DLLs put beside the exe and loaded instead of wine's (e.g. Microsoft's d3dx9_43.dll)")
    p.add_argument("--no-sound", action="store_true", help="DirectMusic does not start, as on a PC without a sound output")
    p.add_argument("--settle", type=float, default=20, help="--no-proxy: seconds to wait before returning")
    p.add_argument("--timeout", type=float, default=90)
    p.add_argument("--screen", default="2560x1600", help="the Xvfb screen size (borderless / exclusive see it)")
    lockstep_args(p); p.set_defaults(f=cmd_up)
    p = sp.add_parser("ping"); p.add_argument("run"); p.set_defaults(f=cmd_ping)
    p = sp.add_parser("lua"); p.add_argument("run"); p.add_argument("code", nargs="*"); p.add_argument("-f", "--file")
    p.add_argument("--timeout", type=float, default=30); p.set_defaults(f=cmd_lua)
    p = sp.add_parser("wait"); p.add_argument("run"); p.add_argument("expr"); p.add_argument("--timeout", type=float, default=60)
    p.add_argument("--every", type=float, default=0.25); p.set_defaults(f=cmd_wait)
    p = sp.add_parser("shot"); p.add_argument("run"); p.add_argument("out", nargs="?")
    p.add_argument("--x", action="store_true", help="the X screen instead of the back buffer")
    p.add_argument("--game", action="store_true", help="the game buffer (render-scale resolution) instead of the output")
    p.set_defaults(f=cmd_shot)
    p = sp.add_parser("tap"); p.add_argument("run"); p.add_argument("spec", nargs="+"); p.add_argument("--wait", action="store_true")
    p.add_argument("--timeout", type=float, default=120); p.set_defaults(f=cmd_tap)
    p = sp.add_parser("test"); p.add_argument("run"); p.add_argument("file"); p.add_argument("--timeout", type=float, default=60)
    p.set_defaults(f=cmd_test)
    p = sp.add_parser("log"); p.add_argument("run"); p.add_argument("-n", type=int, default=40); p.set_defaults(f=cmd_log)
    p = sp.add_parser("down"); p.add_argument("run", nargs="?"); p.add_argument("--all", action="store_true"); p.set_defaults(f=cmd_down)
    p = sp.add_parser("ls"); p.set_defaults(f=cmd_ls)
    p = sp.add_parser("diffdump"); p.add_argument("a"); p.add_argument("b"); p.add_argument("--volatile", default=VOLATILE)
    p.add_argument("-n", type=int, default=40); p.set_defaults(f=cmd_diffdump)
    p = sp.add_parser("replay", help="does a chantelise-foss scenario end as recorded (rand() and scene at its last tick)?")
    p.add_argument("run"); p.add_argument("scenario", nargs="+"); p.add_argument("--mods"); p.add_argument("--modcfg", nargs="*")
    p.add_argument("--cfg", nargs="*", default=["draw=0", "width=160", "height=120", "mute=1"], help="default: nothing drawn (draw=0), silent")
    p.add_argument("--timeout", type=float, default=7200); p.set_defaults(f=cmd_replay)
    p = sp.add_parser("det", help="render-only proof: replay with/without --mods, compare state")
    p.add_argument("movie", nargs="?", type=lambda v: resolve_movie(v)); p.add_argument("--mods"); p.add_argument("--base", help="mods on both sides")
    p.add_argument("--save"); p.add_argument("--end-at", type=int, default=1800); p.add_argument("--hash-every", type=int, default=60)
    p.add_argument("--modcfg", nargs="*", help="cml_mods.cfg <modid>.<key>=v on both sides")
    p.add_argument("--cfg", nargs="*", help="cml_loader.cfg k=v on both sides")
    p.add_argument("--cfg-a", nargs="*", help="base side only (e.g. backend=d3d8)")
    p.add_argument("--cfg-b", nargs="*", help="mod side only (e.g. backend=d3d9 scale=2)")
    p.add_argument("--calibrate", action="store_true")
    p.add_argument("--reuse", action="store_true", help="don't replay: re-judge the last det-out dumps (same args)")
    p.add_argument("--also-dump", type=lambda v: [int(x) for x in v.split(",")], default=[], help="F,F: extra dumps diffed too")
    p.add_argument("--timeout", type=float, default=900); p.set_defaults(f=cmd_det)
    a = ap.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()
