#!/usr/bin/env python3
"""lockdiff — the first tick where two traces part: a loader run's trace.txt (`--cfg trace=1 watch=VA,..`) and chantelise-foss's
rhost.log (`rhost.py run S --target wine --headless --extra "--log-every 1 --watch VA,.."`), in either order.
  tools/lockdiff.py A B [-n lines around it]"""
import sys

def read(p):
    out = {}
    for l in open(p, errors="replace"):
        if l.startswith("frame "):
            t = l.split()
            out[int(t[1])] = {k: v for k, v in (x.split("=", 1) for x in t[2:] if "=" in x) if k != "thr"}
    return out

args = [x for x in sys.argv[1:] if not x.startswith("-")]
a, b = read(args[0]), read(args[1])
first = {}
for f in sorted(set(a) & set(b)):
    for k in a[f]:
        if k in b[f] and a[f][k] != b[f][k] and k not in first:
            first[k] = (f, a[f][k], b[f][k])
print(f"{len(set(a) & set(b))} ticks in both; {'the same throughout' if not first else 'first difference per word:'}")
for k, (f, x, y) in sorted(first.items(), key=lambda t: t[1][0]):
    print(f"  tick {f:6} {k:9} {x} | {y}")
