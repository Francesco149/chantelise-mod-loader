#!/usr/bin/env python3
"""music.py — what the game plays on the Deck, recorded without a sound from the speakers, named by its own bgm/*.wav.

  tools/deck/music.py record SECS OUT.wav     # a null sink becomes the default output for SECS, its monitor is recorded; put back after
  tools/deck/music.py name REC.wav [--bgm DIR] [--step 1.0]   # per step: track, place in the track, correlation; then the runs

The speaker sink stays muted all the time.  DIR: the game's bgm folder (default $CHF_EPHE/game/bgm).  Needs numpy + scipy for `name`.
"""
import argparse, glob, os, subprocess

HOST = os.environ.get("DECK_HOST", "steamdeck")

RECORD = r'''
export XDG_RUNTIME_DIR=/run/user/1000
old=$(pw-metadata -n default 0 default.configured.audio.sink 2>/dev/null | grep -o '"name":"[^"]*"' | cut -d'"' -f4)
spk=$(pactl get-default-sink); mute=$(pactl get-sink-mute "$spk" | grep -o 'yes\|no')
pactl set-sink-mute "$spk" 1
m=$(pactl load-module module-null-sink sink_name=cml_test rate=48000 channels=2 sink_properties=device.description=cml_test)
back() {
  if [ -n "$old" ]; then pactl set-default-sink "$old"; else pw-metadata -n default -d 0 default.configured.audio.sink >/dev/null; fi
  pactl unload-module $m; sleep 0.5; pactl set-sink-mute "$spk" $mute
}
trap back EXIT
pactl set-default-sink cml_test; sleep 1
echo "game streams on cml_test: $(pactl list sink-inputs | grep -c 'application.name = "chantelise')  default: $(pactl get-default-sink)"
timeout SECS pw-record -P '{ stream.capture.sink=true }' --target cml_test --rate 48000 --channels 2 /tmp/cml_rec.wav
true
'''


def record(secs, out):
    r = subprocess.run(["ssh", f"deck@{HOST}", "bash -s"], input=RECORD.replace("SECS", str(secs)), text=True, capture_output=True, timeout=secs + 40)
    print(r.stdout.strip(), r.stderr.strip()[-300:])
    subprocess.run(["scp", "-q", f"deck@{HOST}:/tmp/cml_rec.wav", out], check=True)
    subprocess.run(["ssh", f"deck@{HOST}", "rm /tmp/cml_rec.wav"])


RATE = 8000


def load(path):
    import numpy as np
    from scipy.signal import resample_poly
    b = open(path, "rb").read()
    i = b.find(b"fmt "); j = b.find(b"data", i)
    ch = int.from_bytes(b[i + 10:i + 12], "little"); rate = int.from_bytes(b[i + 12:i + 16], "little")
    n = min(int.from_bytes(b[j + 4:j + 8], "little"), len(b) - j - 8)      # a cut recording says 0 or too much
    n = n or len(b) - j - 8
    x = np.frombuffer(b[j + 8:j + 8 + n // (2 * ch) * 2 * ch], "<i2").reshape(-1, ch).astype("f4").mean(1)
    from math import gcd
    g = gcd(rate, RATE)
    return resample_poly(x, RATE // g, rate // g)


def name(rec, bgm, step):
    import numpy as np
    from scipy.signal import fftconvolve
    x = load(rec); W = int(1.0 * RATE)
    tracks = {os.path.basename(p)[:-4]: load(p) for p in sorted(glob.glob(bgm + "/*.wav"))}
    energy = {k: np.sqrt(np.maximum(np.cumsum(np.concatenate([[0], t ** 2]))[W:] - np.cumsum(np.concatenate([[0], t ** 2]))[:-W], 1)) for k, t in tracks.items() if len(t) > W}
    runs, last = [], None
    for s in np.arange(0, len(x) / RATE - 1, step):
        w = x[int(s * RATE):int(s * RATE) + W]; rms = float(np.sqrt((w ** 2).mean()))
        if rms < 1:
            hit = ("SILENCE", 0.0, 0.0)
        else:
            hit = ("?", 0.0, 0.0)
            for k in sorted(energy, key=lambda k: k != last):              # the last track first: usually still it
                c = fftconvolve(tracks[k], w[::-1], "valid") / (energy[k] * np.sqrt((w ** 2).sum())); i = int(c.argmax())
                if c[i] > hit[2]:
                    hit = (k, i / RATE, float(c[i]))
                if c[i] > 0.93:
                    break
            if hit[2] < 0.5:
                hit = ("?", *hit[1:])
        last = hit[0]
        lag = s - hit[1]
        if runs and runs[-1][0] == hit[0] and (hit[0] in ("SILENCE", "?") or abs(runs[-1][3] - lag) < 0.05):
            runs[-1][2] = s + step; runs[-1][4] = min(runs[-1][4], hit[2])
        else:
            runs.append([hit[0], s, s + step, lag, hit[2], hit[1]])
    for k, a, b, lag, c, at in runs:
        print(f"{a:7.2f} - {b:7.2f} s  {k:12} " + (f"from {at:6.2f} s  corr >= {c:.2f}  (track start at {lag:.3f}, length {len(tracks[k]) / RATE:.2f})" if k in tracks else ""))
    return x


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    s = ap.add_subparsers(dest="cmd", required=True)
    r = s.add_parser("record"); r.add_argument("secs", type=int); r.add_argument("out")
    n = s.add_parser("name"); n.add_argument("rec"); n.add_argument("--step", type=float, default=1.0)
    n.add_argument("--bgm", default=os.path.join(os.environ.get("CHF_EPHE", "/mnt/ephemeral/chantelise-foss"), "game", "bgm"))
    a = ap.parse_args()
    record(a.secs, a.out) if a.cmd == "record" else name(a.rec, a.bgm, a.step)


if __name__ == "__main__":
    main()
