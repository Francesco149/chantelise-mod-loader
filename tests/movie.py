#!/usr/bin/env python3
"""tests/movie.py RUN [OUTDIR] — the opening movie's pictures on the real exe, against ffmpeg's decode of the same file.

  tools/cml up R --cfg width=1280 height=800 aspect=fill display=borderless ; python3 tests/movie.py R /mnt/ephemeral/…/pics

Starts the movie, takes the output twice, and looks for the file's frame that fits each picture best among those around the
time the loader says it shows: the best one must be that very frame (+-1), and close.  The pictures are game data: never in git.
"""
import json
import os
import subprocess
import sys
import tempfile
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import cml  # noqa: E402

W, H, FPS = 640, 480, 30000 / 1001
movie = os.path.join(cml.STAGED, "chan_op.wmv")


def frames(at, n):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{max(0, at - 1):.3f}", "-copyts", "-i", movie, "-an", "-vf", "showinfo", "-fps_mode", "passthrough", "-frames:v",
                          str(n), "-pix_fmt", "rgb24", "-f", "rawvideo", "-loglevel", "info", "-"], capture_output=True)
    pts = [float(l.split("pts_time:")[1].split()[0]) for l in raw.stderr.decode(errors="replace").splitlines() if "pts_time:" in l]
    return pts, np.frombuffer(raw.stdout, np.uint8).reshape(-1, H, W, 3).astype(np.int16)


def main():
    run, out = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else tempfile.mkdtemp()
    m = cml.meta(run)

    def lua(code):
        ok, t = cml.lua(m, code)
        assert ok, t
        return json.loads(t)

    def state():
        return lua("return mod.game.opening.state()")

    g = lua("return mod.screen and mod.screen.info() or mod.gfx.info()")
    if state()["playing"] and state()["pic"] > 9:
        lua("return mod.game.opening.stop()")
        time.sleep(1)
    if not state()["playing"]:
        t0 = time.time()
        while not lua("return mod.mem.read_i32(0x9e9f20c) > 120 and mod.game.opening.play()"):
            assert time.time() - t0 < 60, "no title"
            time.sleep(0.2)
    t0 = time.time()
    while not state()["shown"]:
        assert time.time() - t0 < 20, "the movie does not start"
        time.sleep(0.1)
    bad = 0
    for i, at in enumerate((10.0, 21.0)):
        while state()["pic"] < at:
            time.sleep(0.1)
        a = state()["pic"]
        png = os.path.join(out, f"{run}_{i + 1}.png")
        subprocess.run([sys.executable, os.path.join(HERE, "..", "tools", "cml.py"), "shot", run, png], check=True, stdout=subprocess.DEVNULL)
        b = state()["pic"]
        gw, gh = g["out_w"], g["out_h"]
        w = min(gw, gh * 4 // 3)
        h = w * 3 // 4
        x, y = (gw - w) // 2, (gh - h) // 2
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", png, "-vf", f"crop={w}:{h}:{x}:{y},scale={W}:{H}:flags=area", "-pix_fmt", "rgb24", "-f",
                              "rawvideo", "-"], capture_output=True, check=True).stdout
        pic = np.frombuffer(raw, np.uint8).reshape(H, W, 3).astype(np.int16)
        full = np.frombuffer(subprocess.run(["ffmpeg", "-v", "error", "-i", png, "-pix_fmt", "rgb24", "-f", "rawvideo", "-"], capture_output=True).stdout,
                             np.uint8).reshape(gh, gw, 3)
        bars = max([int(full[:, :x].max()), int(full[:, x + w:].max())] if x else [0]) + max([int(full[:y].max()), int(full[y + h:].max())] if y else [0])
        pts, ref = frames(a, int((b - a + 2) * FPS) + 4)
        err = np.sqrt(((ref - pic).astype(np.float64) ** 2).mean(axis=(1, 2, 3)))
        k = int(err.argmin())
        ok = a - 0.05 <= pts[k] <= b + 0.05 and err[k] < 8 and bars == 0
        bad += not ok
        print(f"{'ok  ' if ok else 'FAIL'} picture {i + 1}: shown {a:.3f}..{b:.3f} s, best fit the file's {pts[k]:.3f} s, rms {err[k]:.2f} of 255 "
              f"(10 frames off: {err[min(k + 10, len(err) - 1)]:.2f}), bars {'black' if bars == 0 else bars}, at {w}x{h}+{x}+{y}  {png}")
        ref_png = os.path.join(out, f"{run}_{i + 1}_ffmpeg.png")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-i", "-", ref_png],
                       input=ref[k].astype(np.uint8).tobytes(), check=True)
    sys.exit(bad > 0)


main()
