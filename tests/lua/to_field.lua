-- tests/lua/to_field.lua — from the title into the save's field, for a test file that wants to start there where nothing can tap
-- (tools/win_run.py TAG --test tests/lua/to_field.lua tests/lua/interp.lua).
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function I(a) return mod.mem.read_i32(a) end
local function yield(n) for _ = 1, n or 1 do coroutine.yield() end end
local function press() for _ = 1, 3 do mod.input.inject(0x10); yield() end end
local co = coroutine.create(function()
  yield(150); press(); yield(90); press()
  local n = 0
  repeat yield(); n = n + 1 until (I(0x9b27284) == 1 and not mod.game.scene.loading()) or n > 3600
  yield(90)
  local ok = I(0x9b27284) == 1
  TEST.pass, TEST.fail = ok and 1 or 0, ok and 0 or 1
  TEST.log[1] = (ok and 'ok   ' or 'FAIL ') .. 'in the field'
  TEST.done = true
end)
mod.on_frame(function() if coroutine.status(co) == 'suspended' then coroutine.resume(co) end end)
return 'started'
