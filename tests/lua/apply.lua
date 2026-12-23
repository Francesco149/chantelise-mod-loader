-- tests/lua/apply.lua — live settings (mod.gfx.apply) where the run stands now: aspect, scale, vsync, size there and back; each must land
-- without a Reset while the output is a window, and exclusive must still go through retail's.  tools/cml test R tests/lua/apply.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' — ' .. detail) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local co = coroutine.create(function()
  local g0 = mod.screen.info()
  local function try(name, t, want)
    local s0, r0, f0 = mod.screen.applied(), mod.screen.resets(), mod.frame()
    check(name .. ': accepted', mod.gfx.apply(t) == true)
    for _ = 1, 400 do coroutine.yield(); if mod.screen.applied() > s0 or mod.screen.resets() > r0 then break end end
    frames(4)
    local g = mod.screen.info()
    check(name .. ': applied without a Reset', mod.screen.applied() == s0 + 1 and mod.screen.resets() == r0,
          ('%d / %d, %d frames later'):format(mod.screen.applied() - s0, mod.screen.resets() - r0, mod.frame() - f0))
    check(name .. ': retail sees the new view', mod.mem.read_u32(0x52bda0) == g.view_w and mod.mem.read_u32(0x52bda4) == g.game_h, g.view_w .. 'x' .. g.game_h)
    check(name .. ': geometry', want(g), ('out %dx%d game %dx%d'):format(g.out_w, g.out_h, g.game_w, g.game_h))
  end
  try('scale 2', { scale = 2 }, function(g) return g.scale == 2 and g.game_h == g.base_h * 2 end)
  try('aspect 4:3', { aspect = '4:3' }, function(g) return g.game_w == g.view_w end)
  try('aspect 21:9', { aspect = '21:9' }, function(g) return g.game_w > g.game_h * 1.7 end)
  try('vsync on', { vsync = true }, function(g) return g.vsync == 1 end)
  try('size 1280x720', { width = 1280, height = 720, aspect = 'fill', scale = 1 }, function(g) return g.out_w == 1280 and g.game_h == 720 end)
  try('back', { width = g0.out_w, height = g0.out_h, aspect = 'fill', scale = g0.scale, vsync = false }, function(g) return g.out_w == g0.out_w end)
  TEST.done = true
end)
mod.on_frame(function()
  if coroutine.status(co) == 'suspended' then
    local ok, err = coroutine.resume(co)
    if not ok then TEST.fail = TEST.fail + 1; TEST.log[#TEST.log + 1] = 'ERROR ' .. tostring(err); TEST.done = true end
  end
end)
return 'started'
