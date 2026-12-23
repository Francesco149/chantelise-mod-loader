#!/bin/sh
# tests/qol_pad.sh [RUN] — qol with a virtual Xbox pad (tools/pad/xpad.py; needs /dev/uinput): the Stone Order buttons beside
# modern-camera's zoom and the guide's hint button, and the pad's letters in a lesson's bubble.
cd "$(dirname "$0")/.." || exit 2
R=${1:-Qpad}; F=/tmp/$R.fifo; bad=0
L() { tools/cml lua "$R" "$1" | tr -d '"'; }
ok() { if [ "$2" = "$3" ]; then echo "ok   $1 ($2)"; else echo "FAIL $1: $2, not $3"; bad=1; fi; }
send() { echo "$1" > "$F"; }
row() { L 'return table.concat(mod.game.spells.row(), " ")'; }
fill() { L 'for i, k in ipairs{0,1,2} do mod.mem.write_i32(0x9c48dc4 + 4 * (i - 1), k) end for i = 3, 5 do mod.mem.write_i32(0x9c48dc4 + 4 * i, -1) end' >/dev/null; }
click() { fill; send "press $1 ${2:-150}"; sleep "${3:-1}"; row; }
rm -f "$F"; (setsid python3 tools/pad/xpad.py serve "$F" >/dev/null 2>&1 &); sleep 3
tools/cml up "$R" --mods qol,modern-camera,guide --save eda1a47743de6867 --cfg keepactive=1 width=854 height=480 >/dev/null || exit 2
sleep 6; send 'press A 90'; sleep 2; send 'press A 90'
tools/cml wait "$R" 'mod.game.scene.id() == 1 and not mod.game.scene.loading() and mod.game.map.free()' --timeout 90 >/dev/null
set_() { L "qol.cfg.set('stone_turn', '$1')" >/dev/null; }
set_ off; ok "off: left stick" "$(click L3)" "0 1 2"; ok "off: right stick" "$(click R3)" "0 1 2"
set_ ls;  ok "left stick" "$(click L3)" "1 2 0"; ok "left stick: the right one does nothing" "$(click R3)" "0 1 2"
ok "View is left to the guide" "$(click BACK)" "0 1 2"
set_ rs;  ok "right stick, a tap" "$(click R3)" "1 2 0"
ok "right stick, held" "$(click R3 700 1.5)" "0 1 2"
fill; send 'axis RY -30000'; send 'hold R3'; sleep 0.6; send 'release R3'; send 'axis RY 0'; sleep 0.7
ok "right stick held and pushed (the camera's zoom)" "$(row)" "0 1 2"
set_ off
ok "a lesson with the pad" "$(L "return qol.real_buttons('Now press Button 3<BR>(keyboard C)!')")" "Now press X!"
ok "the camera lesson with the pad" "$(L "return modern_camera.lesson('If you\\'re using a gamepad,') == nil and modern_camera.lesson('or with the right-hand<BR>joystick!')")" "or with the right stick!<BR>Push it up or down to<BR>tilt the view, sis!"
[ -n "$SHOT" ] && tools/cml shot "$R" "$SHOT" >/dev/null
send quit; tools/cml down "$R" >/dev/null
exit $bad
