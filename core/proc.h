// core/proc.h — mod.proc: helper programs run by mods (see proc.c).
#ifndef CML_PROC_H
#define CML_PROC_H
struct lua_State;
void proc_push_lua(struct lua_State *L);   // pushes the mod.proc table
#endif
