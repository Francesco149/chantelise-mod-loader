-- tests/mods/movie — the opening movie on a real GPU (tools/win_run.py TAG --mods movie --cfg display=… --secs 80): plays it, two
-- pictures of the output (opening1/2.bmp, the loader's time in cml.log "opening: shot": compare with ffmpeg's frame), how late the
-- pictures are, a lost device during it (d3d9), a skip, its natural end.  done.txt at the end.
local op, lines = mod.game.opening, 0
local function yield(n) for _ = 1, n or 1 do coroutine.yield() end end
local function say(s, ...) mod.log("opening: " .. s:format(...)) end
local function line(name)
  local s = op.state()
  say("%s: playing %s own %s %dx%d pos %.3f pic %.3f decoded %d shown %d (%s)", name, tostring(s.playing), tostring(s.own), s.w, s.h, s.pos, s.pic, s.frames, s.shown, s.last)
  return s
end
local function finish() local f = io.open(mod.dir .. "done.txt", "w"); f:write("done"); f:close() end
local co = coroutine.create(function()
  repeat yield() until mod.game.scene and mod.mem.read_i32(0x9b27284) == 0 and mod.mem.read_i32(0x9e9f20c) > 120
  repeat yield() until op.play()
  for _ = 1, 600 do yield(); if op.state().playing then break end end
  yield(60)
  local s = line("started")
  if not s.own then yield(60 * 12); line("stock window"); op.stop(); yield(60); line("skipped"); return finish() end
  local n, sum, worst = 0, 0, 0
  for i, at in ipairs{ 10, 21 } do
    repeat yield(); s = op.state(); n = n + 1; sum = sum + s.late_ms; worst = math.max(worst, s.late_ms) until s.pic >= at
    mod.screen.shot(mod.dir .. "opening" .. i .. ".bmp"); yield(1); line("shot " .. i); yield(5)
  end
  s = op.state()
  say("late: mean %.1f ms, worst %.1f ms, over %d ticks; %d of %d pictures shown", sum / n, worst, n, s.shown, s.frames)
  if mod.screen.info().backend == 9 then
    local r = mod.screen.resets()
    mod.screen.lose_device(); yield(120)
    line(("after %d reset"):format(mod.screen.resets() - r))
  end
  mod.input.inject(mod.input.PAD.JUMP); yield(60)
  line("skipped"); say("title idle %d", mod.mem.read_i32(0x9e9f1fc))
  repeat yield() until op.play()                          -- its natural end: the last seconds only
  for _ = 1, 600 do yield(); if op.state().playing then break end end
  yield(60); op.seek(222); yield(30)
  for i = 1, 1200 do yield(); if not op.state().playing then break end end
  yield(60); line("its end"); say("title idle %d", mod.mem.read_i32(0x9e9f1fc))
  finish()
end)
mod.on_frame(function()
  if coroutine.status(co) == "suspended" then
    local ok, e = coroutine.resume(co)
    if not ok then mod.log("opening: ERROR " .. tostring(e)); finish() end
  end
end)
