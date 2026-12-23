#!/usr/bin/env python3
"""serve_mods.py — the mods repo's committed state over HTTP for an install test on the LAN (nothing is pushed).

  tools/deck/serve_mods.py [--port 8778] [--default display,qol,...] [--dir DIR]

Clones ../chantelise-mods (HEAD: the hashes hold while others edit the checkout) into DIR (a new temp dir, removed at
the end), writes registry.json for this machine's address and serves both until it is stopped.  No tools/registry/notes.json
there yet: one is made up in the clone.  On the Deck: `ChanteliseModLauncher --setup --registry http://IP:PORT/registry.json`.
"""
import argparse, functools, http.server, json, os, shutil, signal, socket, subprocess, sys, tempfile, tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MODS = os.environ.get("CML_MODS_REPO", "/opt/src/chantelise-mods")
HOST = os.environ.get("DECK_HOST", "steamdeck")


def my_ip():   # the address the Deck reaches us at
    cfg = subprocess.run(["ssh", "-G", HOST], capture_output=True, text=True).stdout
    name = next(l.split()[1] for l in cfg.splitlines() if l.startswith("hostname "))
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect((socket.gethostbyname(name), 9))
        return s.getsockname()[0]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=8778)
    ap.add_argument("--default", default="display,qol,modern-camera,wardrobe,guide")
    ap.add_argument("--dir")
    a = ap.parse_args()
    signal.signal(signal.SIGTERM, lambda *x: sys.exit(0))
    web = a.dir or tempfile.mkdtemp(prefix="cml-web-")
    try:
        repo = os.path.join(web, "repo")
        subprocess.run(["git", "clone", "-q", "--depth", "1", "file://" + MODS, repo], check=True)
        notes = os.path.join(repo, "tools", "registry", "notes.json")
        ids = sorted(d for d in os.listdir(os.path.join(repo, "mods")) if os.path.isfile(os.path.join(repo, "mods", d, "mod.toml")))
        if not os.path.isfile(notes):
            n = {"_default": [i for i in a.default.split(",") if i in ids]}
            for i in ids:
                v = tomllib.load(open(os.path.join(repo, "mods", i, "mod.toml"), "rb"))["mod"]["version"]
                n[i] = {v: {"released": "2026-12-23", "notes": "Test build."}}
            json.dump(n, open(notes, "w"))
        base = f"http://{my_ip()}:{a.port}"
        subprocess.run([sys.executable, "-B", os.path.join(repo, "tools", "registry", "registry.py"), "--base", base], check=True)
        print(f"{base}/registry.json  mods: {', '.join(ids)}", flush=True)
        h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=repo)
        http.server.ThreadingHTTPServer(("0.0.0.0", a.port), h).serve_forever()
    finally:
        shutil.rmtree(web, ignore_errors=True)


if __name__ == "__main__":
    main()
