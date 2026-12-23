#!/usr/bin/env python3
"""deck — drive a Steam Deck (Game Mode) over ssh, for agents: screenshots, keys, launch, refresh, TDP, power.

  tools/deck/deck shot [OUT.png]            # gamescope screenshot of what the panel shows (default /tmp/deck.png)
  tools/deck/deck key KEY[:MS] ...          # virtual keyboard taps (uinput, root): enter, z, x, up, f10, ... ; :MS = hold
  tools/deck/deck pad CMD ...               # a virtual Xbox pad (tools/pad/xpad.py, root): "A" "START:300" "RX=32767" "wait:500"
                                            #   "hold:LB" "release:LB"; stays until `pad stop`: Steam shows it as an external pad
  tools/deck/deck launch [APPID] [--chooser]  # start the game past Steam's launch chooser (--chooser: as the library tile does)
  tools/deck/deck stop                      # kill the running game (wineserver/proton of the game, not Steam)
  tools/deck/deck refresh [HZ|reset]        # panel refresh (40..60 LCD, 45..90 OLED): gamescope refresh cycle; prints the DRM mode
  tools/deck/deck fpslimit [N|0]            # the GAMESCOPE_FPS_LIMIT root atom (no effect measured; refresh N limits)
  tools/deck/deck tdp [W|reset]             # APU power cap (amdgpu power1_cap); reset = 15 W default
  tools/deck/deck power [--secs N] [--every S] [--csv F]  # sample APU W, battery W, clocks, temps, fan, game CPU%
  tools/deck/deck awake [SECS|off|status]   # keep the Deck awake: an F24 tap every SECS (default 120) from the daemon
  tools/deck/deck input-stop                # end the input daemon (and the keep-awake)
  tools/deck/deck ticks [--secs N] [--god]  # the running game's ticks/s, tick gaps, loads, scene/map, per-thread CPU, GPU
  tools/deck/deck peek ADDR [TYPE [COUNT]]  # read its memory (u8..s32, f32); poke ADDR TYPE VALUE writes
  tools/deck/deck warp MAP                  # from the field: load map 0..44 (the game's own warp request).  ~10 warps fill the
                                            #   game's texture list: restart.  ticks --god keeps HP full
  tools/deck/deck info                      # model, SteamOS, panel rates, AC, battery, gamescope
  tools/deck/deck lua 'return 1' | ping     # the loader's dev server (devserver=47700 in cml_loader.cfg) through ssh
  tools/deck/deck sh 'cmd'                  # run as deck (Game Mode env: XDG_RUNTIME_DIR, DISPLAY=:0)

Host: DECK_HOST (default steamdeck); needs ssh keys for deck@ and root@.  Nothing is installed on the deck: every
command is a one-shot ssh with an inline script; `key` starts tools/deck/input_daemon.py as root in /tmp (one
persistent uinput keyboard: Steam's UI swallows the first key of a NEW device; gone at reboot,
`deck input-stop` ends it).  gamescope reads uinput like a USB keyboard: the focused window gets it, Steam's UI too.  Doc: docs/STEAMDECK.md.
"""
import argparse
import csv
import json
import os
import subprocess
import sys
import time

HOST = os.environ.get("DECK_HOST", "steamdeck")
ENV = "export XDG_RUNTIME_DIR=/run/user/1000 DISPLAY=:0;"


def ssh(user, script, timeout=120, check=False, capture=True, stdin=None):
    r = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", f"{user}@{HOST}", "bash -s"],
                       input=script, text=True, capture_output=capture, timeout=timeout)
    if check and r.returncode:
        sys.exit(f"deck: {user}@{HOST} failed ({r.returncode}): {r.stderr.strip()}")
    return r


HERE = os.path.dirname(os.path.abspath(__file__))


def inject(mode, keys, pre=""):
    budget = 30 + sum(int(k.partition(':')[2] or 80) for k in keys) // 1000
    daemon = open(os.path.join(HERE, "input_daemon.py")).read()
    r = ssh("root", f"""
if ! [ -f /tmp/deck_input.pid ] || ! kill -0 "$(cat /tmp/deck_input.pid)" 2>/dev/null; then
  cat > /tmp/deck_input.py <<'DAEMONEOF'
{daemon}
DAEMONEOF
  nohup python3 /tmp/deck_input.py >/tmp/deck_input.log 2>&1 &
  for i in $(seq 50); do [ -p /tmp/deck_input.fifo ] && break; sleep 0.1; done
  sleep 2.5   # the new devices settle in libinput / gamescope / Steam
fi
{pre}
[ -z "{' '.join(keys)}" ] && exit 0
d=/tmp/deck_input.done.$$
echo "{mode} {' '.join(keys)} $d" > /tmp/deck_input.fifo
for i in $(seq {budget * 10}); do [ -f $d ] && break; sleep 0.1; done
unlink $d 2>/dev/null
""", timeout=budget + 30)
    if r.returncode:
        sys.exit(r.stderr)


def cmd_shot(a):
    out = a.out or "/tmp/deck.png"
    ssh("deck", ENV + "rm -f /tmp/deck_shot.png; gamescopectl screenshot /tmp/deck_shot.png >/dev/null 2>&1;"
        "for i in $(seq 30); do [ -s /tmp/deck_shot.png ] && break; sleep 0.2; done", check=True)
    time.sleep(0.3)
    subprocess.run(["scp", "-q", f"deck@{HOST}:/tmp/deck_shot.png", out], check=True)
    print(out)


def cmd_key(a):
    inject("key", a.keys)





def cmd_pad(a):
    lines, budget = [], 5.0
    for t in a.cmds:
        k, _, v = t.partition(":")
        if k == "wait":
            lines.append(f"wait {int(v)}"); budget += int(v) / 1000
        elif k in ("hold", "release"):
            lines.append(f"{k} {v}")
        elif "=" in t:
            lines.append("axis " + t.replace("=", " "))
        elif t == "stop":
            lines.append("quit")
        else:
            lines += [f"press {k} {int(v or 120)}", "wait 150"]; budget += int(v or 120) / 1000 + 0.15
    src = open(os.path.join(HERE, "..", "pad", "xpad.py")).read()
    r = ssh("root", f"""
F=/tmp/deck_pad.fifo
if ! [ -f /tmp/deck_pad.pid ] || ! kill -0 "$(cat /tmp/deck_pad.pid)" 2>/dev/null; then
  [ "{a.cmds[0]}" = stop ] && {{ echo 'not running'; exit 0; }}
  rm -f $F
  cat > /tmp/deck_xpad.py <<'PADEOF'
{src}
PADEOF
  : >/tmp/deck_pad.log
  nohup python3 /tmp/deck_xpad.py serve $F >>/tmp/deck_pad.log 2>&1 &
  echo $! > /tmp/deck_pad.pid
  for i in $(seq 50); do [ -p $F ] && break; sleep 0.1; done
  sleep 3   # Steam adopts the new pad
fi
rm -f /tmp/deck_pad.done
printf '%s\n' {' '.join("'" + l + "'" for l in lines)} 'done /tmp/deck_pad.done' > $F
[ "{a.cmds[-1]}" = stop ] && {{ sleep 0.5; rm -f /tmp/deck_pad.pid; echo stopped; exit 0; }}
for i in $(seq {int(budget * 10)}); do [ -f /tmp/deck_pad.done ] && break; sleep 0.1; done
if grep -a . /tmp/deck_pad.log | grep -a -v ' up, reading ' >&2; then : >/tmp/deck_pad.log; exit 1; fi
[ -f /tmp/deck_pad.done ] || {{ echo 'the pad did not get through its commands' >&2; exit 1; }}
""", timeout=budget + 40)
    if r.returncode:
        sys.exit(r.stderr)
    if r.stdout.strip():
        print(r.stdout.strip())


def game_running(game="chantelise.exe"):
    r = ssh("deck", f"pgrep -f -i 'common/.*/{game}' | head -1")
    return bool(r.stdout.strip())


def cmd_launch(a):
    if game_running(a.exe):
        sys.exit("deck: the game is already running (deck stop first)")
    # …/default = the first launch option, without Steam's chooser.  In the foreground: a backgrounded call dies with ssh
    url = f"steam://launch/{a.appid}/default" if not a.chooser else f"steam://rungameid/{a.appid}"
    ssh("deck", ENV + f"timeout 20 steam -ifrunning {url} >/dev/null 2>&1")
    if a.chooser:
        return print("asked Steam; its chooser is up (deck shot)")
    for _ in range(30):
        time.sleep(1)
        if game_running(a.exe):
            return print("launched", a.appid)
    sys.exit("deck: no game process after 30 s (deck shot to look)")


def cmd_stop(a):
    r = ssh("deck", f"""
for p in $(pgrep -f 'steamapps/common/{a.game}/.*\\.exe'); do kill $p 2>/dev/null; done
sleep 2
for p in $(pgrep -f 'compatdata/{a.appid}/pfx.*wineserver|steamapps/common/{a.game}/'); do kill -9 $p 2>/dev/null; done
pgrep -f -a 'steamapps/common/{a.game}/' | grep -v pgrep || echo stopped""")
    print(r.stdout.strip())


def xprop(atom, val):
    if val is None:
        return ENV + f"xprop -root {atom}"
    if val == "reset":
        return ENV + f"xprop -root -remove {atom}; xprop -root {atom}"
    return ENV + f"xprop -root -f {atom} 32c -set {atom} {int(val)}; xprop -root {atom}"


def panel_mode():
    r = ssh("root", "grep -m1 -h 'mode:' /sys/kernel/debug/dri/0/state")
    return r.stdout.strip()


def cmd_refresh(a):
    # gamescope's own refresh-cycle command switches the panel mode (what Steam's QAM refresh slider ends up doing);
    # setting the GAMESCOPE_DYNAMIC_REFRESH root atom by hand does NOT change the mode (measured, SteamOS 3.9.5).
    # Steam may put its own per-game value back when the focus changes.
    if a.hz is not None:
        ssh("deck", ENV + f"gamescopectl debug_set_fps_limit {60 if a.hz == 'reset' else int(a.hz)} >/dev/null 2>&1", check=True)
        time.sleep(1.5)
    print(panel_mode())


def cmd_fpslimit(a):
    print(ssh("deck", xprop("GAMESCOPE_FPS_LIMIT", a.n)).stdout.strip())


def cmd_tdp(a):
    w = 15 if a.w == "reset" else a.w
    s = "h=$(grep -l amdgpu /sys/class/hwmon/hwmon*/name | head -1 | xargs dirname);"
    if w is not None:
        s += f"echo {int(float(w) * 1e6)} > $h/power1_cap;"
    s += "echo cap=$(( $(cat $h/power1_cap) / 1000000 ))W max=$(( $(cat $h/power1_cap_max) / 1000000 ))W"
    print(ssh("root", s, check=True).stdout.strip())


SAMPLER = r'''
import glob, json, os, sys, time
secs, every, game = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
def hw(name):
    for d in glob.glob("/sys/class/hwmon/hwmon*"):
        if open(d + "/name").read().strip() == name: return d
gpu, deckhw, k10, bat = hw("amdgpu"), hw("steamdeck_hwmon"), hw("k10temp"), "/sys/class/power_supply/BAT1"
def rd(p, d=None):
    try: return open(p).read().strip()
    except OSError: return d
def num(p): v = rd(p); return float(v) if v not in (None, "") else None
def sclk():
    for l in (rd(gpu + "/device/pp_dpm_sclk") or "").splitlines():
        if "*" in l: return int(l.split()[1].rstrip("Mhz"))
def cpu_mhz():
    f = [num(p) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
    f = [x for x in f if x]; return round(sum(f) / len(f) / 1000) if f else None
def game_ticks():
    t = 0
    for p in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            if game.encode() in open(p, "rb").read():
                s = open(p[:-7] + "stat").read().rsplit(")", 1)[1].split(); t += int(s[11]) + int(s[12])
        except OSError: pass
    return t
hz = os.sysconf("SC_CLK_TCK"); t0 = time.time(); g0 = game_ticks(); last = t0
while time.time() - t0 < secs:
    time.sleep(every); now = time.time(); g1 = game_ticks()
    v, c = num(bat + "/voltage_now"), num(bat + "/current_now")
    r = {"t": round(now - t0, 1),
         "apu_w": round(num(gpu + "/power1_average") / 1e6, 2) if num(gpu + "/power1_average") else (round(num(gpu + "/power1_input") / 1e6, 2) if num(gpu + "/power1_input") else None),
         "bat_w": round(v * c / 1e12, 2) if v and c else None,
         "bat_status": rd(bat + "/status"), "bat_pct": rd(bat + "/capacity"),
         "gpu_mhz": sclk(), "cpu_mhz": cpu_mhz(), "gpu_busy": rd(gpu + "/device/gpu_busy_percent"),
         "apu_c": round(num(k10 + "/temp1_input") / 1000, 1) if k10 else None,
         "fan": rd(deckhw + "/fan1_input") if deckhw else None,
         "game_cpu": round((g1 - g0) / hz / (now - last) * 100, 1)}
    g0, last = g1, now
    print(json.dumps(r), flush=True)
'''


def cmd_power(a):
    r = ssh("deck", f"cat > /tmp/deck_sampler.py <<'EOF'\n{SAMPLER}\nEOF\npython3 /tmp/deck_sampler.py {a.secs} {a.every} '{a.game}'\n",
            timeout=a.secs + 60, check=True)
    rows = [json.loads(l) for l in r.stdout.splitlines() if l.startswith("{")]
    if a.csv:
        with open(a.csv, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
    if not a.quiet:
        for x in rows:
            print(json.dumps(x))
    def avg(k):
        v = [x[k] for x in rows if isinstance(x.get(k), (int, float))]
        return round(sum(v) / len(v), 2) if v else None
    def favg(k):
        v = [float(x[k]) for x in rows if x.get(k) not in (None, "")]
        return round(sum(v) / len(v), 1) if v else None
    print("AVG " + json.dumps({"n": len(rows), "apu_w": avg("apu_w"), "bat_w": avg("bat_w"), "gpu_mhz": avg("gpu_mhz"),
                               "cpu_mhz": avg("cpu_mhz"), "gpu_busy": favg("gpu_busy"), "apu_c": avg("apu_c"),
                               "fan": favg("fan"), "game_cpu": avg("game_cpu"),
                               "bat_status": rows[-1]["bat_status"] if rows else None}))


# The game's memory (chantelise.exe: fixed addresses, no relocation; names: ../chantelise-foss tools/drive/vars.json).
MEM = r'''
import json, os, struct, sys, time
def find():
    for d in os.listdir("/proc"):
        if not d.isdigit(): continue
        try:
            if not open(f"/proc/{d}/comm").read().startswith("chantelise"): continue
            if any(l.startswith("00400000-") for l in open(f"/proc/{d}/maps")): return int(d)
        except OSError: pass
    sys.exit("no chantelise.exe process")
pid = find(); fd = os.open(f"/proc/{pid}/mem", os.O_RDWR)
FMT = {"u8": "<B", "s8": "<b", "u16": "<H", "s16": "<h", "u32": "<I", "s32": "<i", "f32": "<f"}
def rd(a, t="s32"): return struct.unpack(FMT[t], os.pread(fd, struct.calcsize(FMT[t]), a))[0]
def wr(a, v, t="s32"): os.pwrite(fd, struct.pack(FMT[t], float(v) if t == "f32" else int(v)), a)
TICK, SCENE, MAP, LOADING, SIGN = 0x9b273ac, 0x9b27284, 0x9b272dc, 0x9dc0fdc, 0x9dc0fe0
HP, MAXHP = 0x9c48f44, 0x9c3c374
def actors(): return sum(rd(0x57fd30 + 2848 * i + 0x424) != 0 for i in range(100))
'''

TICKS = r'''
import glob
secs, god = float(sys.argv[1]), int(sys.argv[2])
HZ = os.sysconf("SC_CLK_TCK")
def threads():
    out = {}
    for p in glob.glob("/proc/[0-9]*/task/[0-9]*/stat"):
        try: s = open(p).read()
        except OSError: continue
        comm = s[s.index("(") + 1:s.rindex(")")]; f = s[s.rindex(")") + 1:].split()
        pp = int(p.split("/")[2]); out[(pp, int(p.split("/")[4]))] = (comm, int(f[11]) + int(f[12]), int(f[36]))
    return out
def cores():
    r = []
    for l in open("/proc/stat"):
        if l.startswith("cpu") and l[3].isdigit():
            v = [int(x) for x in l.split()[1:9]]; r.append((sum(v), v[3] + v[4]))
    return r
def hw(name):
    for d in glob.glob("/sys/class/hwmon/hwmon*"):
        if open(d + "/name").read().strip() == name: return d
gpu = hw("amdgpu")
def val(p):
    try: return float(open(p).read())
    except (OSError, ValueError): return None
def sclk():
    for l in open(gpu + "/device/pp_dpm_sclk"):
        if "*" in l: return int(l.split()[1].rstrip("Mhz\n"))
def pname(p):
    try: return open(f"/proc/{p}/comm").read().strip()
    except OSError: return "?"
t0th, t0c = threads(), cores()
gaps, loads, busy, clk, cmhz, apu = [], [], [], [], [], []
start = time.monotonic(); last = rd(TICK, "u32"); first = last; tlast = None; load_at = None; nxt = start; tg = start
seen = []; n = 0
while True:
    now = time.monotonic()
    if now - start >= secs: break
    v = rd(TICK, "u32")
    if v != last:
        if tlast is not None:
            gaps.append(((now - tlast) * 1000, round(now - start, 2), rd(SCENE), rd(MAP), v - last))
        tlast, last = now, v; n += 1
    l = rd(LOADING) or rd(SIGN)
    if l and load_at is None: load_at = now
    elif not l and load_at is not None:
        loads.append({"at_s": round(load_at - start, 2), "ms": round((now - load_at) * 1000), "scene": rd(SCENE), "map": rd(MAP)}); load_at = None
    if now >= nxt:
        nxt += 0.2
        busy.append(val(gpu + "/device/gpu_busy_percent")); clk.append(sclk()); apu.append(val(gpu + "/power1_average") or val(gpu + "/power1_input"))
        f = [val(p) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
        cmhz.append(sum(x for x in f if x) / max(1, len(f)) / 1000)
        s = (rd(SCENE), rd(MAP))
        if not seen or seen[-1] != s: seen.append(s)
        if god and rd(MAXHP) > 0 and rd(SCENE) == 1: wr(HP, rd(MAXHP), "f32")
    time.sleep(0.001)
el = time.monotonic() - start
if load_at is not None: loads.append({"at_s": round(load_at - start, 2), "ms_so_far": round((time.monotonic() - load_at) * 1000)})
t1th, t1c = threads(), cores()
g = sorted(x[0] for x in gaps)
def q(f): return round(g[min(len(g) - 1, int(len(g) * f))], 1) if g else None
def avg(a):
    a = [x for x in a if x is not None]; return round(sum(a) / len(a), 1) if a else None
cpu = []
for k, (comm, j, last_cpu) in t1th.items():
    d = j - t0th.get(k, (None, j))[1]
    pct = d / HZ / el * 100
    if pct >= 1: cpu.append((round(pct, 1), f"{pname(k[0])}/{comm}", "pid" if k[0] == pid else "", k[1]))
cpu.sort(reverse=True)
rss = [l for l in open(f"/proc/{pid}/status") if l.startswith(("VmRSS", "Threads"))]
print(json.dumps({"secs": round(el, 1), "ticks_s": round((last - first) / el, 2), "changes_s": round(n / el, 2),
    "gap_ms": {"p50": q(.5), "p99": q(.99), "p999": q(.999), "max": q(1.0), "gt25": sum(x > 25 for x in g), "gt50": sum(x > 50 for x in g), "gt100": sum(x > 100 for x in g)},
    "worst": [{"ms": round(a, 1), "at_s": b, "scene": c, "map": d} for a, b, c, d, e in sorted(gaps, reverse=True)[:5]],
    "loads": loads, "scene": rd(SCENE), "map": rd(MAP), "seen": seen[:20], "actors": actors(),
    "gpu_busy": avg(busy), "gpu_mhz": avg(clk), "cpu_mhz": avg(cmhz), "apu_w": round(avg(apu) / 1e6, 2) if avg(apu) else None,
    "cores_busy": [round(100 * (1 - (b[1] - a[1]) / max(1, b[0] - a[0]))) for a, b in zip(t0c, t1c)],
    "threads_cpu": [f"{p}% {n}{' [game]' if g_ else ''} t{t}" for p, n, g_, t in cpu[:14]],
    "game_proc": " ".join(" ".join(x.split()) for x in rss)}))
'''


def mem(body, args="", timeout=120):
    r = ssh("root", f"cat > /tmp/deck_mem.py <<'PYEOF'\n{MEM}\n{body}\nPYEOF\npython3 /tmp/deck_mem.py {args}\n", timeout=timeout)
    if r.returncode:
        sys.exit("deck: " + (r.stderr.strip() or r.stdout.strip()))
    return r.stdout.strip()


def cmd_ticks(a):
    print(mem(TICKS, f"{a.secs} {int(a.god)}", timeout=a.secs + 60))


def cmd_peek(a):
    size = {"u8": 1, "s8": 1, "u16": 2, "s16": 2}.get(a.type, 4)
    print(mem(f"print(*[rd({int(a.addr, 0)} + {size} * i, {a.type!r}) for i in range({a.count})])"))


def cmd_poke(a):
    print(mem(f"wr({int(a.addr, 0)}, {float(a.value)!r}, {a.type!r}); print(rd({int(a.addr, 0)}, {a.type!r}))"))


def cmd_warp(a):
    # the request map_warp_458c70() leaves (../chantelise-foss src/field.c, scene.c, fade.c), written last; field only
    print(mem(f'''
if rd(SCENE) != 1 or rd(LOADING): sys.exit("warp: only in the field with no loader running")
wr(0x9b27438, 1); wr(0x9b27434, 1); wr(0x9b27430, rd(0x52a148))  # a finished fade: the warp waits for one
wr(0x9dc0ff4, 1); wr(0x9dc0ff0, {a.map}); wr(0x9dc0ff8, 0); wr(0x9dc0fec, 1)
t = time.monotonic()
while time.monotonic() - t < 30:
    time.sleep(0.005)
    if not rd(0x9dc0fec) and not rd(LOADING) and not rd(SIGN): break
print("map", rd(MAP), "loaded in %.0f ms" % ((time.monotonic() - t) * 1000), "actors", actors())
'''))


DEV = r'''
import binascii, socket, sys
port, line = int(sys.argv[1]), sys.argv[2]
if line.startswith("lua "):
    line = "lua " + binascii.hexlify(line[4:].encode()).decode()
s = socket.create_connection(("127.0.0.1", port), timeout=30); s.sendall(line.encode() + b"\n"); buf = b""
while not buf.endswith(b"\n"):
    k = s.recv(65536)
    if not k: break
    buf += k
t = buf.decode(errors="replace").rstrip("\n"); st, _, p = t.partition(" ")
print(p.replace("\\n", "\n").replace("\\\\", "\\")); sys.exit(0 if st == "ok" else 1)
'''


def dev(port, line):
    r = ssh("deck", f"cat > /tmp/deck_dev.py <<'EOF'\n{DEV}\nEOF\npython3 /tmp/deck_dev.py {port} " + "'" + line.replace("'", "'\\''") + "'")
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def cmd_lua(a):
    ok, out = dev(a.port, ("lua " + a.code) if a.code != "ping" else "ping")
    print(out)
    sys.exit(0 if ok else 1)


def cmd_awake(a):
    if a.secs == "status":
        pass
    elif a.secs == "off":
        ssh("root", "rm -f /tmp/deck_input.awake", check=True)
    else:
        inject("key", [], pre=f"echo {float(a.secs or 120)} > /tmp/deck_input.awake")
    r = ssh("root", "cat /tmp/deck_input.awake 2>/dev/null || echo off;"
            "[ -f /tmp/deck_input.pid ] && kill -0 $(cat /tmp/deck_input.pid) 2>/dev/null && echo daemon up || echo daemon down")
    print("awake every", " ".join(r.stdout.split()))
    print(ssh("deck", ENV + "xprop -root GAMESCOPE_INPUT_COUNTER").stdout.strip())


def cmd_input_stop(a):
    print(ssh("root", "rm -f /tmp/deck_input.awake; [ -f /tmp/deck_input.pid ] && kill $(cat /tmp/deck_input.pid) && unlink /tmp/deck_input.pid && unlink /tmp/deck_input.fifo && echo stopped || echo 'not running'").stdout.strip())


def cmd_info(a):
    print(ssh("deck", ENV + """
echo "model: $(cat /sys/class/dmi/id/board_name) ($(cat /sys/class/dmi/id/product_name))"
. /etc/os-release; echo "os: $PRETTY_NAME $VERSION_ID $(cat /etc/steamos-release 2>/dev/null | head -1)"; uname -r
gamescopectl 2>/dev/null | grep -E 'Model|ValidRefresh|version'
echo "AC: $(cat /sys/class/power_supply/ACAD/online)  battery: $(cat /sys/class/power_supply/BAT1/status) $(cat /sys/class/power_supply/BAT1/capacity)%"
xprop -root GAMESCOPE_DYNAMIC_REFRESH GAMESCOPE_FPS_LIMIT 2>/dev/null
""").stdout.strip())


def cmd_sh(a):
    r = ssh("deck", ENV + a.cmd, capture=False, timeout=a.timeout)
    sys.exit(r.returncode)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    s = p.add_subparsers(dest="cmd", required=True)
    x = s.add_parser("shot"); x.add_argument("out", nargs="?"); x.set_defaults(f=cmd_shot)
    x = s.add_parser("key"); x.add_argument("keys", nargs="+"); x.set_defaults(f=cmd_key)
    x = s.add_parser("pad"); x.add_argument("cmds", nargs="+"); x.set_defaults(f=cmd_pad)
    x = s.add_parser("launch"); x.add_argument("appid", nargs="?", default="70420")
    x.add_argument("--chooser", action="store_true"); x.add_argument("--exe", default="chantelise.exe"); x.set_defaults(f=cmd_launch)
    x = s.add_parser("stop"); x.add_argument("--game", default="Chantelise"); x.add_argument("--appid", default="70420")
    x.set_defaults(f=cmd_stop)
    x = s.add_parser("refresh"); x.add_argument("hz", nargs="?"); x.set_defaults(f=cmd_refresh)
    x = s.add_parser("fpslimit"); x.add_argument("n", nargs="?"); x.set_defaults(f=cmd_fpslimit)
    x = s.add_parser("tdp"); x.add_argument("w", nargs="?"); x.set_defaults(f=cmd_tdp)
    x = s.add_parser("power"); x.add_argument("--secs", type=float, default=30); x.add_argument("--every", type=float, default=1)
    x.add_argument("--csv"); x.add_argument("--game", default="chantelise.exe"); x.add_argument("-q", "--quiet", action="store_true")
    x.set_defaults(f=cmd_power)
    x = s.add_parser("info"); x.set_defaults(f=cmd_info)
    x = s.add_parser("ticks"); x.add_argument("--secs", type=float, default=20); x.add_argument("--god", action="store_true")
    x.set_defaults(f=cmd_ticks)
    x = s.add_parser("peek"); x.add_argument("addr"); x.add_argument("type", nargs="?", default="s32"); x.add_argument("count", type=int, nargs="?", default=1)
    x.set_defaults(f=cmd_peek)
    x = s.add_parser("poke"); x.add_argument("addr"); x.add_argument("type"); x.add_argument("value"); x.set_defaults(f=cmd_poke)
    x = s.add_parser("warp"); x.add_argument("map", type=int); x.set_defaults(f=cmd_warp)
    x = s.add_parser("awake"); x.add_argument("secs", nargs="?"); x.set_defaults(f=cmd_awake)
    x = s.add_parser("input-stop"); x.set_defaults(f=cmd_input_stop)
    x = s.add_parser("lua"); x.add_argument("code"); x.add_argument("--port", type=int, default=int(os.environ.get("DECK_DEVPORT", 47700)))
    x.set_defaults(f=cmd_lua)
    x = s.add_parser("sh"); x.add_argument("cmd"); x.add_argument("--timeout", type=int, default=120); x.set_defaults(f=cmd_sh)
    a = p.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()
