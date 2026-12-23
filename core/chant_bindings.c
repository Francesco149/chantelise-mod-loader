// core/chant_bindings.c — Chantelise's mod.game bindings, built from the embedded
// core/lua/game.lua.  Each is a togglable binding (game_bindings.h): mod.game.disable("save") hides it.
#include "interp.h"
#include "game_bindings.h"
#include "input.h"
#include "lua_host.h"
#include "assets.h"
#include "executor.h"
#include "loader_internal.h"
#include "mem.h"
#include "sym.h"
#include "hooks.h"
#include "config.h"

#include <string.h>

#include "lua.h"
#include "lauxlib.h"

extern const char cml_lua_game[];
extern const char cml_lua_world[];   // S11 breadth: merged into the same builder table
extern const char cml_lua_places[];  // mod.game.places; gets the table so far as its argument
static int g_builders = LUA_NOREF;

// builders get (mem, sym, hook, log, cfg_get, cfg_set): the camera binding installs call-site hooks and keeps
// loader state in cml_mods.cfg (cml.* keys)
static int l_log(lua_State *L) { ml_log("%s", luaL_checkstring(L, 1)); return 0; }
static int l_cfg_get(lua_State *L) {
    const char *v = config_mod_get(luaL_checkstring(L, 1));
    if (v) lua_pushstring(L, v); else lua_pushnil(L);
    return 1;
}
static int l_cfg_set(lua_State *L) { config_mod_set(luaL_checkstring(L, 1), luaL_optstring(L, 2, "")); return 0; }

static void build(lua_State *L, const char *id) {
    if (g_builders == LUA_NOREF) {
        if (luaL_loadbuffer(L, cml_lua_game, strlen(cml_lua_game), "=game.lua") != 0 || lua_pcall(L, 0, 1, 0) != 0) {
            ml_log("[game] game.lua failed: %s", lua_tostring(L, -1));
            lua_pop(L, 1); lua_newtable(L); return;
        }
        if (luaL_loadbuffer(L, cml_lua_world, strlen(cml_lua_world), "=world.lua") != 0 || lua_pcall(L, 0, 1, 0) != 0) {
            ml_log("[game] world.lua failed: %s", lua_tostring(L, -1));
            lua_pop(L, 1);
        } else {
            lua_pushnil(L);
            while (lua_next(L, -2)) { lua_pushvalue(L, -2); lua_insert(L, -2); lua_settable(L, -5); }
            lua_pop(L, 1);
        }
        if (luaL_loadbuffer(L, cml_lua_places, strlen(cml_lua_places), "=places.lua") != 0) {
            ml_log("[game] places.lua failed: %s", lua_tostring(L, -1));
            lua_pop(L, 1);
        } else {
            lua_pushvalue(L, -2);
            if (lua_pcall(L, 1, 1, 0) != 0) { ml_log("[game] places.lua failed: %s", lua_tostring(L, -1)); lua_pop(L, 1); }
            else lua_pop(L, 1);                        // it adds B.places to the table itself
        }
        g_builders = luaL_ref(L, LUA_REGISTRYINDEX);
    }
    lua_rawgeti(L, LUA_REGISTRYINDEX, g_builders);
    lua_getfield(L, -1, id);
    lua_remove(L, -2);
    mem_push_lua(L); sym_push_lua(L); hooks_push_table(L);
    lua_pushcfunction(L, l_log); lua_pushcfunction(L, l_cfg_get); lua_pushcfunction(L, l_cfg_set);
    lua_newtable(L); interp_push_lua(L);   // extras: the gfx interp functions (camera: interp_view)
    store_push_module(L); lua_setfield(L, -2, "store");
    assets_push_lua(L); lua_setfield(L, -2, "assets");    // sprites: sheet replacement + reload
    input_push_lua(L); lua_setfield(L, -2, "input");
    exec_push_on_ev(L, EXEC_EV_TICK); lua_setfield(L, -2, "on_tick");
    exec_push_on_ev(L, EXEC_EV_PRESENT); lua_setfield(L, -2, "on_present");
    exec_push_on_render(L); lua_setfield(L, -2, "on_render");
    if (lua_pcall(L, 7, 1, 0) != 0) { ml_log("[game] binding %s failed: %s", id, lua_tostring(L, -1)); lua_pop(L, 1); lua_newtable(L); }
}
static void inst_scene(lua_State *L) { build(L, "scene"); }
static void inst_camera(lua_State *L) { build(L, "camera"); }
static void inst_heroine(lua_State *L) { build(L, "heroine"); }
// core/lua/world.lua
static void inst_map(lua_State *L) { build(L, "map"); }
static void inst_hud(lua_State *L) { build(L, "hud"); }
static void inst_enemies(lua_State *L) { build(L, "enemies"); }
static void inst_spells(lua_State *L) { build(L, "spells"); }
static void inst_money(lua_State *L) { build(L, "money"); }
static void inst_items(lua_State *L) { build(L, "items"); }
static void inst_shop(lua_State *L) { build(L, "shop"); }
static void inst_defeat(lua_State *L) { build(L, "defeat"); }
static void inst_rules(lua_State *L) { build(L, "rules"); }
static void inst_save(lua_State *L) { build(L, "save"); }
static void inst_text(lua_State *L) { build(L, "text"); }
static void inst_places(lua_State *L) { build(L, "places"); }

void chant_bindings_register(void) {
    static const gb_def D[] = {
        { "scene", "scene id 0x9b27284, loader threads", inst_scene, 1 },
        { "camera", "heading, drawn view, field of view, lock-on, rays", inst_camera, 1 },
        { "heroine", "her record 0x9c48b88 (read)", inst_heroine, 1 },
        { "map", "the place, its chests and objects", inst_map, 1 },
        { "hud", "projection, the HUD map", inst_hud, 1 },
        { "enemies", "living actors, the lock-on target", inst_enemies, 1 },
        { "spells", "the row of stones, spell names", inst_spells, 1 },
        { "money", "purse, coin factor, pick-ups", inst_money, 1 },
        { "items", "item.txt records, the bag", inst_items, 1 },
        { "shop", "prices and counts", inst_shop, 1 },
        { "defeat", "Game Over: hold, restart, the Yes / No box", inst_defeat, 1 },
        { "rules", "damage factor, the low-health heart", inst_rules, 1 },
        { "save", "save_commit / save_load", inst_save, 1 },
        { "text", "speech bubbles, button names", inst_text, 1 },
        { "places", "places, hidden chests, their conditions live", inst_places, 1 },
    };
    for (unsigned i = 0; i < sizeof D / sizeof D[0]; i++) gb_register(&D[i]);
}
