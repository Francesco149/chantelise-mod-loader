#!/usr/bin/env python3
"""suite — every tests/lua script on the present build, by default with all mods of ../chantelise-mods loaded together.
  tests/suite.py R [--only a,b] [--alone]      R = the run's name (one run at a time, stopped after each script); --alone = only the mod a script is about
Prints one line a script (passed / total), its FAIL lines, and `[mod] error` lines of the log.  Exit 1 = something failed."""
import argparse, json, os, re, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ALL = "display,guide,modern-camera,qol,wardrobe"
WIDE = ["width=854", "height=480", "aspect=fill"]
SAVE = "eda1a47743de6867"
# script → mods it needs, how to start, taps from the title; alone: it walks over the pages and wants only its own there
T = {
    "ui": dict(alone=True, mods="ui_demo", save=SAVE, cfg=WIDE),
    "ui_display": dict(mods="display", save=SAVE, cfg=WIDE),
    "wardrobe": dict(mods="wardrobe", save="aa25900b", cfg=WIDE),
    "camera": dict(mods="modern-camera", movie="leg-16-palace", cut=1200, cfg=[]),
    "camera_lock": dict(mods="modern-camera", save=SAVE, cfg=[]),
    "guide": dict(mods="guide", save="17667fb639ba7290", cfg=WIDE + ["keepactive=1"]),
    "qol_play": dict(mods="qol", save=SAVE, cfg=WIDE),
    "qol_save": dict(mods="qol", save=SAVE, cfg=[], modcfg=["qol.autosave=true", "qol.damage=50", "qol.coins=2"]),
    "qol_retry": dict(mods="qol", save=SAVE, cfg=[]),
    "qol_rows": dict(mods="qol", save=SAVE, cfg=WIDE),
    "qol_hud": dict(mods="qol", save=SAVE, cfg=["width=1280", "height=720", "aspect=fill", "hud=100"], modcfg=["qol.boss_gauge=true"]),
    "qol_lessons": dict(mods="qol", movie="leg-01-plains", cut=3340, cfg=["draw=0", "width=160", "height=120"]),
    "camera_lesson": dict(mods="modern-camera", movie="leg-01-plains", cut=2700, cfg=["draw=0", "width=160", "height=120"]),
    "together": dict(mods="", save=SAVE, cfg=WIDE),
    "mouse_jump": dict(mods="", save=SAVE, cfg=WIDE),
    "gfx": dict(mods="", movie="pause-pages", cut=330, cfg=WIDE),
    "wide": dict(mods="", movie="pause-pages", cut=330, cfg=WIDE),
    "apply": dict(mods="", movie="pause-pages", cut=330, cfg=WIDE),
    "lost_loading": dict(mods="", save="f831ca37", cfg=WIDE, tap="A .*90 A .*90"),
    "ffi_types": dict(mods="", save=SAVE, cfg=WIDE),
    "even": dict(mods="", save="f831ca37", cfg=["width=427", "height=240", "aspect=fill", "pace=40", "vsync=off"], tap="A .*90 A .*120"),
    "interp": dict(mods="", save="f831ca37", cfg=["width=214", "height=120", "aspect=fill", "fps=144", "vsync=off"], tap="A .*90 A .*90"),
}

def cml(*a, timeout=600):
    p = subprocess.run([os.path.join(ROOT, "tools", "cml"), *a], capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout + p.stderr

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("run"); ap.add_argument("--only"); ap.add_argument("--alone", action="store_true")
    a = ap.parse_args()
    bad = 0
    for name in (a.only.split(",") if a.only else T):
        t = T[name]
        mods = [m for m in (t["mods"] if a.alone or t.get("alone") else ALL + "," + t["mods"]).split(",") if m]
        mods = ",".join(dict.fromkeys(mods))
        up = ["up", a.run, "--mods", mods, "--cfg", "mute=1", *t["cfg"]]
        if "movie" in t: up += ["--movie", t["movie"], "--cut", str(t["cut"]), "--end-at", "99999999"]
        else: up += ["--save", t["save"]]
        if t.get("modcfg"): up += ["--modcfg", *t["modcfg"]]
        t0 = time.time()
        rc, out = cml(*up)
        if rc == 0:
            if "cut" in t: rc, out = cml("wait", a.run, f"mod.frame() > {t['cut']}", "--timeout", "240", "--every", "1")
            else: rc, out = cml("wait", a.run, "mod.game.scene.id() == 0 and mod.frame() > 200", "--timeout", "120", "--every", "1")
        if rc == 0 and t.get("tap"): rc, out = cml("tap", a.run, t["tap"], "--wait")
        if rc == 0 and t.get("tap"): rc, out = cml("wait", a.run, "mod.game.scene.id() == 1 and not mod.game.scene.loading()", "--timeout", "120", "--every", "1")
        if rc == 0: rc, out = cml("test", a.run, f"tests/lua/{name}.lua", "--timeout", "560")
        m = re.search(r"(\d+) passed, (\d+) failed", out)
        log = subprocess.run([os.path.join(ROOT, "tools", "cml"), "log", a.run, "-n", "100000"], capture_output=True, text=True).stdout
        errs = [l for l in log.splitlines() if re.search(r"error|disabled|faulted|traceback|crash", l, re.I) and " 0 disabled" not in l]
        cml("down", a.run)
        ok = m and m.group(2) == "0"
        bad += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {name:12} {m.group(1) if m else '-'} / {int(m.group(1)) + int(m.group(2)) if m else '-'}   {time.time() - t0:.0f} s", flush=True)
        for l in out.splitlines():
            if l.startswith(("FAIL", "SKIP")) or (not m): print("     " + l[:300])
        for l in errs[:6]: print("     log: " + l[:300])
    sys.exit(1 if bad else 0)

main()
