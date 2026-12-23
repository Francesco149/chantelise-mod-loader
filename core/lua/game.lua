-- core/lua/game.lua — mod.game.* builders: each gets (mem, sym, hook, log, cfg_get, cfg_set, extras) and returns its table.
-- Engine facts: ../chantelise-foss/docs/engine/*.md.  All addresses are the exe's fixed VAs (core/engine.h).
local B = {}

function B.scene(mem)
  local I = mem.i32 and mem or mem
  local M = {}
  local NAME = { [0] = "title", [1] = "field", [3] = "staff_roll", [6] = "shop", [8] = "world_map", [9] = "pause", [10] = "crawl", [11] = "church" }
  function M.id() return mem.read_i32(0x9b27284) end
  function M.name() return NAME[M.id()] or "other" end
  function M.loading() return mem.read_i32(0x9dc0fdc) ~= 0 or mem.read_i32(0x9dc0fe8) ~= 0 end
  return M
end

function B.camera() return {} end
function B.heroine() return {} end

return B
