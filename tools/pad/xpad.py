#!/usr/bin/env python3
"""xpad.py — a virtual Xbox 360 pad (uinput, evdev) for tests under wine / Proton.

Wine's winebus (SDL) maps it as XInput pad 0 and as a DirectInput joystick with buttons
A B X Y LB RB Back Start L3 R3 = 0..9 — the same order Steam Input's virtual pad gets on the Deck.

  tools/pad/xpad.py serve FIFO        # creates the pad, then reads commands from FIFO (one per line) until `quit`
  … serve FIFO --ds4                  # a DualShock 4's DirectInput layout instead; its sticks and triggers are 0..255
  echo 'press START 300' > FIFO       # hold a button N ms
  echo 'hold LB' > FIFO / 'release LB'       # buttons A B X Y LB RB BACK START GUIDE L3 R3, the d-pad UP DOWN LEFT RIGHT
  echo 'axis RX 32767' > FIFO         # LX LY RX RY: -32768..32767 (evdev Y = down +); LT RT: 0..255; HX HY (d-pad) -1..1
  echo 'wait 500' > FIFO ; echo 'done PATH' > FIFO   # pause; create PATH once everything before it is through
  echo 'quit' > FIFO

Needs write access to /dev/uinput (group `input` on maximus).  Create the pad BEFORE the game starts: retail
enumerates DirectInput joysticks once, at init.  Not for the Deck's Game Mode session: a fake pad there is an
external controller to Steam (docs/STEAMDECK.md traps) — use it for a one-off test and quit it.
"""
import os
import sys
import time

from evdev import AbsInfo, UInput, ecodes as e

BTN = {"A": e.BTN_SOUTH, "B": e.BTN_EAST, "X": e.BTN_NORTH, "Y": e.BTN_WEST, "LB": e.BTN_TL, "RB": e.BTN_TR,
       "BACK": e.BTN_SELECT, "START": e.BTN_START, "GUIDE": e.BTN_MODE, "L3": e.BTN_THUMBL, "R3": e.BTN_THUMBR}
AXIS = {"LX": e.ABS_X, "LY": e.ABS_Y, "RX": e.ABS_RX, "RY": e.ABS_RY, "LT": e.ABS_Z, "RT": e.ABS_RZ,
        "HX": e.ABS_HAT0X, "HY": e.ABS_HAT0Y}
DPAD = {"UP": ("HY", -1), "DOWN": ("HY", 1), "LEFT": ("HX", -1), "RIGHT": ("HX", 1)}   # press / hold / release as buttons


def make_ds4():
    """The axes as Windows' DirectInput shows a DualShock 4: right stick on Z / RZ, triggers on RX / RY (resting at the
    lower end).  Joystick-class buttons and an unknown id, so that neither SDL nor wine turns it into an Xbox pad."""
    stick = AbsInfo(128, 0, 255, 0, 4, 0)
    trig = AbsInfo(0, 0, 255, 0, 0, 0)
    hat = AbsInfo(0, -1, 1, 0, 0, 0)
    caps = {e.EV_KEY: list(range(e.BTN_TRIGGER, e.BTN_TRIGGER + 12)),
            e.EV_ABS: [(e.ABS_X, stick), (e.ABS_Y, stick), (e.ABS_Z, stick), (e.ABS_RX, trig), (e.ABS_RY, trig),
                       (e.ABS_RZ, stick), (e.ABS_HAT0X, hat), (e.ABS_HAT0Y, hat)]}
    BTN.clear()
    BTN.update({n: e.BTN_TRIGGER + i for i, n in enumerate(["X", "A", "B", "Y", "LB", "RB", "L2", "R2", "BACK", "START", "L3", "R3"])})
    AXIS.update(RX=e.ABS_Z, RY=e.ABS_RZ, LT=e.ABS_RX, RT=e.ABS_RY)
    return UInput(caps, name="Wireless Controller (test)", vendor=0x1209, product=0x0D54, version=0x111, bustype=e.BUS_USB)


def make():
    stick = AbsInfo(0, -32768, 32767, 16, 128, 0)
    trig = AbsInfo(0, 0, 255, 0, 0, 0)
    hat = AbsInfo(0, -1, 1, 0, 0, 0)
    caps = {e.EV_KEY: sorted(BTN.values()),
            e.EV_ABS: [(e.ABS_X, stick), (e.ABS_Y, stick), (e.ABS_RX, stick), (e.ABS_RY, stick),
                       (e.ABS_Z, trig), (e.ABS_RZ, trig), (e.ABS_HAT0X, hat), (e.ABS_HAT0Y, hat)]}
    return UInput(caps, name="Microsoft X-Box 360 pad", vendor=0x045E, product=0x028E, version=0x110, bustype=e.BUS_USB)


def run(pad, line):
    w = line.split()
    if not w:
        return True
    cmd = w[0].lower()
    if cmd == "quit":
        return False
    if cmd in ("press", "hold", "release"):
        name = w[1].upper()
        if name in DPAD:
            axis, down = DPAD[name]
            ev = (e.EV_ABS, AXIS[axis])
        elif name in BTN:
            ev, down = (e.EV_KEY, BTN[name]), 1
        else:
            print(f"xpad: unknown button in {line.strip()!r} (skipped)", file=sys.stderr, flush=True)
            return True
        if cmd != "release":
            pad.write(*ev, down); pad.syn()
        if cmd == "press":
            time.sleep(int(w[2]) / 1000 if len(w) > 2 else 0.2)
        if cmd != "hold":
            pad.write(*ev, 0); pad.syn()
    elif cmd == "wait":
        time.sleep(int(w[1]) / 1000)
    elif cmd == "done":     # everything before it is through: `deck pad` waits for this file
        open(w[1], "w").close()
    elif cmd == "axis":
        pad.write(e.EV_ABS, AXIS[w[1].upper()], int(w[2])); pad.syn()
    else:
        print(f"xpad: unknown command {line!r}", file=sys.stderr)
    return True


def main():
    ds4 = "--ds4" in sys.argv
    argv = [a for a in sys.argv if a != "--ds4"]
    if len(argv) != 3 or argv[1] != "serve":
        sys.exit(__doc__)
    fifo = argv[2]
    if not os.path.exists(fifo):
        os.mkfifo(fifo)
    with (make_ds4() if ds4 else make()) as pad:
        print(f"xpad: {pad.device.path} up, reading {fifo}", flush=True)
        alive = True
        while alive:
            with open(fifo) as f:   # reopens after each writer closes
                for line in f:
                    if not run(pad, line):
                        alive = False
                        break
    os.unlink(fifo)


if __name__ == "__main__":
    main()
