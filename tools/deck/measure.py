#!/usr/bin/env python3
"""measure.py — speed and power of the running game on the Deck, one line per setting (docs/STEAMDECK.md "Measure again").

  tools/deck/measure.py OUT.jsonl PLACE[,PLACE] [--at TDP:HZ ...] [--secs 40] [--tag NAME] [--lua 'even=mod.gfx.interp_set{even=true}' ...]

PLACE = title | town | a map number (entered with `deck warp` from the field; `here` = where the game is).  Per setting:
APU W over --secs, then 10 s of ticks (rate, gaps, threads) and the loader's own pacing numbers.  Restores TDP 15 W, 60 Hz.
"""
import argparse, json, os, re, subprocess, sys, time

DECK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "deck")
PACE = ('local p=mod.gfx.pace() local g=mod.gfx.info and mod.gfx.info() or {} return string.format('
        '"{\\"cap\\":%d,\\"loop\\":%d,\\"presents\\":%d,\\"display\\":%d,\\"mode\\":\\"%s\\"}",p.cap,p.ticks,p.presents,p.display_hz,p.mode)')


def deck(*a, ok=False):
    r = subprocess.run([DECK, *map(str, a)], capture_output=True, text=True)
    if r.returncode and not ok:
        sys.exit(f"deck {a}: {r.stderr or r.stdout}")
    return r.stdout.strip()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("out"); ap.add_argument("places")
    ap.add_argument("--at", nargs="*", default=["15:60", "4:60", "15:40"]); ap.add_argument("--secs", type=int, default=40)
    ap.add_argument("--tag", default=""); ap.add_argument("--lua", action="append", default=[], metavar="NAME=CODE",
                    help="measure each setting once per NAME, after running CODE in the loader (needs devserver=)")
    a = ap.parse_args()
    try:
        for pl in a.places.split(","):
            if pl.isdigit():
                print("warp", pl, deck("warp", pl)); time.sleep(3)
            for at, code in [(x, c) for x in a.at for c in (a.lua or [""])]:
                tdp, hz = at.split(":")
                tag, _, code = code.partition("=")
                if code: deck("lua", code)
                deck("tdp", tdp); deck("refresh", hz); time.sleep(5)
                if pl == "title":
                    deck("poke", "0x9e9f1fc", "s32", 0)      # the idle counter of the opening movie (66 s)
                avg = json.loads(deck("power", "--secs", a.secs, "-q").split("AVG ", 1)[1])
                t = json.loads(deck("ticks", "--secs", 10))
                try:
                    pace = json.loads(json.loads(deck("lua", PACE, ok=True)))
                except (ValueError, TypeError):
                    pace = {}
                cpu = {re.sub(r"^.*?/", "", x.split("% ")[1].split(" t")[0]).replace(" [game]", ""): float(x.split("%")[0])
                       for x in t["threads_cpu"] if "[game]" in x}
                r = {"tag": tag or a.tag, "place": pl, "map": t["map"], "tdp": float(tdp), "hz": int(hz), "ticks_s": t["ticks_s"], "gap": t["gap_ms"],
                     "main": cpu.get("chantelise.exe"), "game_cpu": avg["game_cpu"], "apu_w": avg["apu_w"], "gpu_mhz": avg["gpu_mhz"],
                     "gpu_busy": avg["gpu_busy"], "cpu_mhz": avg["cpu_mhz"], "pace": pace, "threads": cpu}
                open(a.out, "a").write(json.dumps(r) + "\n")
                print(f"{tag:7}{pl:6} {tdp:>2} W {hz} Hz | {r['ticks_s']:.1f} ticks/s, gap p50 {t['gap_ms']['p50']} max {t['gap_ms']['max']} | shown {pace.get('presents')}"
                      f" cap {pace.get('cap')} | main {r['main']}% game {r['game_cpu']}% | APU {r['apu_w']} W gpu {r['gpu_mhz']} MHz {r['gpu_busy']}% cpu {r['cpu_mhz']}", flush=True)
    finally:
        deck("tdp", "reset", ok=True); deck("refresh", "reset", ok=True)


if __name__ == "__main__":
    main()
