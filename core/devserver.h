// core/devserver.h — opt-in localhost control server for agents / tests (devserver=PORT in
// cml_loader.cfg, or env CML_DEVSERVER=PORT).  Line protocol; Lua runs on the engine thread only.
#ifndef CML_DEVSERVER_H
#define CML_DEVSERVER_H
void devserver_start(void);
#endif
