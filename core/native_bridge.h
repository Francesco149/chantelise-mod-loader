// core/native_bridge.h — the native-mod C ABI bridge (P4).
//
// Fills one CmlApi vtable (cml_mod_api.h) from the loader's internal services (mem / executor
// / hooks) and hands it to each native mod's CmlModInit.  So a mods\<name>.dll registers into
// the SAME hook + executor registries as Lua mods and the two interleave safely.
#ifndef CML_NATIVE_BRIDGE_H
#define CML_NATIVE_BRIDGE_H

#include "cml_mod_api.h"

const CmlApi *cml_api(void);   // the shared ABI vtable (const singleton) passed to CmlModInit

#endif
