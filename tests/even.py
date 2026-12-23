#!/usr/bin/env python3
"""even.py — how even is the motion on a display below 60 Hz?  The retail exe under lockstep, the ticks such a display would show
(core/interp.c, interp_sim=HZ), every shown picture written to a file: the same input before (even=0) and after (even=1).

  tests/even.py [--hz 30,40,45,50] [--keep DIR] [--run E]

Input: town (the save of the scenario pause-pages): the camera turns at 0.05 rad a tick, then Elise runs to the left past a woman
standing there.  Measured between shown pictures: the game time (the loader's own number), and in the pictures the turn of the
background, its shift while she runs, and the place of the woman (a sprite).  `uneven` = how far a step is from the mean of its two
neighbours, on average, as a part of the mean step: 0 = a constant speed; one and two ticks by turns = 0.67.
Exits 1 if a step of game time after differs from the refresh by over 0.03 ticks.
"""
import argparse, json, os, re, shutil, subprocess, sys, time
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
CML = os.path.join(HERE, "..", "tools", "cml")
HOME = os.environ.get("CML_HOME", "/mnt/ephemeral/chantelise-mod-loader")
FOSS = os.environ.get("CHF_ROOT", "/opt/src/chantelise-foss")
PAN, RUN = (432, 505), (608, 640)            # ticks
KEYS = [(0, 71), (0x200, 100), (0, 60), (0x2, 120), (0, 60)]     # from tick 350: turn the camera, run left


def movie(path):
    out = [l for l in open(f"{FOSS}/tests/scenarios/pause-pages/trace.jsonl") if not l.startswith('{"frame') or json.loads(l)["frame"] < 350]
    f = 350
    for mask, n in KEYS:
        out.append(json.dumps({"frame": f, "buttons": f"0x{mask:04x}"}) + "\n"); f += n
    open(path, "w").writelines(out)


def capture(run, mv, hz, even, keep=None):
    d = f"{HOME}/runs/{run}"
    subprocess.run([CML, "up", run, "--movie", mv, "--save", "f831ca37", "--end-at", "720", "--cfg", "width=854", "height=480",
                    "aspect=fill", f"interp_sim={hz}", f"even={even}", "interp_sim_shots=425:275"], check=True, stdout=subprocess.DEVNULL)
    try:
        for _ in range(110):
            if "RESULT" in open(f"{d}/cml.log", errors="replace").read(): break
            time.sleep(2)
    finally:
        subprocess.run([CML, "down", run], stdout=subprocess.DEVNULL)
    t = [(int(a), float(b)) for a, b in re.findall(r"\[sim\] tick (\d+) refresh \S+ shown (\S+)", open(f"{d}/cml.log", errors="replace").read())]
    pics = [(k, s, np.asarray(Image.open(f"{d}/sim_{k:06d}.bmp").convert("RGB")).astype(np.float32)) for k, s in t
            if os.path.exists(f"{d}/sim_{k:06d}.bmp")]
    if keep:
        o = os.path.join(keep, f"{hz}-{'after' if even else 'before'}"); os.makedirs(o, exist_ok=True)
        for k, _, _ in pics: shutil.move(f"{d}/sim_{k:06d}.bmp", o)
    shutil.rmtree(d, ignore_errors=True)
    return pics


def shift(a, b):
    """how far b's picture is moved to the right against a's (phase correlation, sub-pixel)"""
    w = np.hanning(a.shape[0])[:, None] * np.hanning(a.shape[1])[None]
    A, B = np.fft.rfft2((a - a.mean()) * w), np.fft.rfft2((b - b.mean()) * w)
    r = B * np.conj(A); r /= np.abs(r) + 1e-3 * np.abs(r).max() + 1e-9
    c = np.fft.irfft2(r, a.shape)
    y, x = np.unravel_index(np.argmax(c), c.shape)
    n = a.shape[1]
    l, m, h = c[y, (x - 1) % n], c[y, x], c[y, (x + 1) % n]
    x = x + (l - h) / (2 * (l - 2 * m + h) or 1)
    return x - n if x > n / 2 else x


def uneven(v):
    v = np.asarray(v)
    return float(np.mean(np.abs(v[1:-1] - (v[:-2] + v[2:]) / 2)) / abs(np.mean(v)))


def woman(p):
    """the middle of her blue dress"""
    r, g, b = p[150:330, :, 0], p[150:330, :, 1], p[150:330, :, 2]
    m = (b > r + 28) & (g > r + 12) & (b > 60)
    m[:, 600:] = False
    n = np.convolve(m.sum(0), np.ones(30), "same"); x = int(n.argmax())
    lo = max(0, x - 30); w = m[:, lo:x + 30].sum(0)
    return (lo + (w * np.arange(len(w))).sum() / w.sum()) if w.sum() > 60 else None


def measure(pics):
    g = lambda p: p[40:190, 300:560].mean(2)
    r = {}
    s = [x for _, x, _ in pics]
    r["ticks"] = np.diff(s)
    for name, (a, b) in (("turn", PAN), ("run", RUN)):
        q = [p for k, _, p in pics if a <= k <= b]
        r[name] = [shift(g(x), g(y)) for x, y in zip(q, q[1:])]
    w = [woman(p) for k, _, p in pics if 668 <= k <= 695]
    r["woman"] = np.diff([x for x in w if x is not None])
    return r


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hz", default="30,40,45,50"); ap.add_argument("--keep"); ap.add_argument("--run", default="Eeven")
    ap.add_argument("--steps", action="store_true", help="print the steps too")
    a = ap.parse_args()
    mv, bad = f"/tmp/{a.run}.jsonl", 0
    movie(mv)
    for hz in map(int, a.hz.split(",")):
        for even in (0, 1):
            m = measure(capture(a.run, mv, hz, even, a.keep))
            t = m["ticks"]; off = float(np.abs(t - 60 / hz).max())
            if even and off > 0.03: bad = 1
            print(f"{hz} Hz {'after ' if even else 'before'} | game time a picture {t.min():.2f} to {t.max():.2f} ticks (want {60 / hz:.2f}), uneven {uneven(t):.3f} | "
                  + ", ".join(f"{k} {abs(np.mean(m[k])):.1f} px uneven {uneven(m[k]):.3f}" for k in ("turn", "run", "woman")), flush=True)
            if a.steps:
                for k in ("turn", "run", "woman"): print("   ", k, " ".join(f"{x:.1f}" for x in m[k][:24]))
    os.unlink(mv)
    sys.exit(bad)


if __name__ == "__main__":
    main()
