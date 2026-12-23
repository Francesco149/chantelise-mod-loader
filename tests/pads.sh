#!/bin/sh
# tests/pads.sh [RUN] — core/pads.c with a virtual DualShock 4 (tools/pad/xpad.py --ds4; needs /dev/uinput): nothing held at
# rest, the right stick turns, the triggers do not, hot-plug.  The same with padfix = 0 first must show retail's spin.
cd "$(dirname "$0")/.." || exit 2
R=${1:-Cpads}; F=/tmp/$R.fifo; bad=0
serve() { (setsid python3 tools/pad/xpad.py serve "$F" "$@" >/dev/null 2>&1 &); sleep 3; }
held() { tools/cml lua "$R" 'return ("%x"):format(mod.mem.read_u16(0x9e6d7f8))' | tr -d '"'; }
want() { h=$(held); if [ "$h" = "$2" ]; then echo "ok   $1 ($h)"; else echo "FAIL $1: $h, not $2"; bad=1; fi; }
send() { echo "$1" > "$F"; sleep 0.7; }
rm -f "$F"
for fix in 0 1; do
    serve --ds4
    tools/cml up "$R" --cfg keepactive=1 padfix=$fix >/dev/null || exit 2
    send 'axis RX 255'; send 'axis RX 128'
    if [ $fix = 0 ]; then want "retail's own reading: the camera button is stuck" 200
    else
        want "at rest" 0
        send 'axis RX 255'; want "stick right" 400
        send 'axis RX 0';   want "stick left" 200
        send 'axis RX 128'; send 'axis RY 255'; want "stick down" 0
        send 'axis RY 128'; send 'axis LT 255'; want "L2" 0
        send 'axis LT 0'; echo quit > "$F"; sleep 3; want "unplugged" 0
        serve --ds4; send 'axis RX 255'; want "plugged in again, stick right" 400
    fi
    tools/cml down "$R" >/dev/null; echo quit > "$F"; sleep 1
done
exit $bad
