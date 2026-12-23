// core/pads.h — retail's DirectInput pads behind a proxy: the right stick and the triggers told apart per device, hot-plug.
//
// Retail (0x465850) takes Rx and Rz past ±900 as the two camera buttons, whatever is bound, and Z as two bindable
// switches: right for an Xbox pad's DirectInput face (Rx / Ry = right stick, Z = both triggers) only.  A DualShock /
// DualSense and many others have their right stick on Z / Rz and their triggers on Rx / Ry, which REST at -1000: the
// camera turns for ever.  Under wine a pad may have the triggers on Z / Rz: the same through Rz.
// The proxies in retail's pad slots (EN_PADS) hand it every pad in the Xbox layout.  cfg `padfix = 0`: as retail reads it.
#ifndef CML_PADS_H
#define CML_PADS_H
#include <stdint.h>
typedef struct { double lx, ly, rx, ry, lt, rt; uint16_t buttons; int slot; } pad_state;   // sticks -1..1 (up = +), triggers 0..1, XInput bits
void pads_before_poll(void);            // the poll's call site, pre: wrap what retail opened, open what was plugged in
void pads_device_change(void);          // WM_DEVICECHANGE
void pads_right_stick(int on);          // 0: retail never sees the right stick (a mod reads it)
int  pads_right_stick_on(void);
int  pads_get(pad_state *out);          // the DirectInput pad used last; 0 = none
const char *pads_describe(int slot);    // NULL = no pad there
#endif
