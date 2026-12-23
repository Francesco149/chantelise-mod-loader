#!/usr/bin/env python3
"""look — pictures of every screen with all mods on.   tests/look.py R 1280x800 OUTDIR [--only title,town,field,pause,talk,shop,church,fall,map] [--mods a,b|none]
      [--save SHA] [--modcfg m.k=v ..] [--cfg k=v ..] [--sheet FILE]"""
import argparse, glob, json, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CML = os.path.join(ROOT, "tools", "cml")
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("run"); ap.add_argument("size"); ap.add_argument("out"); ap.add_argument("--only"); ap.add_argument("--save", default="eda1a47743de6867")
ap.add_argument("--mods", default="display,guide,modern-camera,qol,wardrobe"); ap.add_argument("--modcfg", nargs="*", default=[])
ap.add_argument("--cfg", nargs="*", default=[]); ap.add_argument("--keep", action="store_true", help="leave the run up")
a = ap.parse_args()
w, h = a.size.split("x")
out = os.path.realpath(a.out); os.makedirs(out, exist_ok=True)
up = [CML, "up", a.run, "--save", a.save, "--cfg", f"width={w}", f"height={h}", "aspect=fill", "mute=1", "keepactive=1", *a.cfg]
if a.mods != "none": up += ["--mods", a.mods]
if a.modcfg: up += ["--modcfg", *a.modcfg]
subprocess.run(up, check=True)
pre = "SHOTS = [[Z:" + out.replace("/", "\\") + "\\]]"
if a.only: pre += " ONLY = {" + ",".join(f"{k} = true" for k in a.only.split(",")) + "}"
subprocess.run([CML, "lua", a.run, pre], check=True)
rc = subprocess.run([CML, "test", a.run, os.path.join(ROOT, "tests", "lua", "look.lua"), "--timeout", "900"]).returncode
if not a.keep: subprocess.run([CML, "down", a.run])
for b in sorted(glob.glob(os.path.join(out, "*.bmp"))):
    subprocess.run(["magick", b, b[:-4] + ".png"], check=True); os.unlink(b)
sys.exit(rc)
