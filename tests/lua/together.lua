-- tests/lua/together.lua — the five mods of ../chantelise-mods beside each other, from the title: order of the pages, turning them with the camera's
-- buttons, one button never for two mods, "Default settings" only for its own page, our texts name the real key.
--   tools/cml up R --mods display,guide,modern-camera,qol,wardrobe --save eda1a47743de6867 ; tools/cml test R tests/lua/together.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (' - ' .. tostring(detail)) or '')
end
local G, m, P, ui = mod.game, mod.mem, mod.input.PAD, mod.ui.native
local T = G.text
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 12) end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(120)
  tap(P.D); tap(P.D); tap(P.A, 40)
  local seen = {}
  for i = 1, 8 do tap(P.S2, 14); seen[i] = ui.state().title or 'the game' end
  local order = table.concat(seen, ', ')
  check('the camera button turns the pages, in their order', order == 'Display Settings, Camera, Quality of Life, Assist, Treasure Guide, Wardrobe, the game, Display Settings', order)
  check('the cursor stays in the rows', ui.state().header == false and ui.state().row == 0)
  tap(P.S1, 14); check('and the other one back', ui.state().title == nil and ui.state().page == 0)
  tap(P.B, 60)

  T.claim('Treasure Guide', nil); T.claim('Quality of Life', nil)
  guide.config.set('button', 'ls'); qol.cfg.set('stone_turn', 'ls')
  local ok, who = T.claim('a third', 'L3')
  check('one button, one mod', not ok and who == 'Treasure Guide', who)
  local help
  for _, r in ipairs(qol.page.rows) do if r.label == 'Stone Order' then help = r.help() end end
  check('the page says who has it', help and help:find('Treasure Guide') ~= nil, help)
  qol.cfg.set('stone_turn', 'rs'); ok, who = T.claim('a third', 'R3')
  check('another button is free for it', not ok and who == 'Quality of Life', who)
  guide.config.set('button', 'view'); qol.cfg.set('stone_turn', 'off')
  check('given back', T.claim('a third', 'L3')); T.claim('a third', nil)

  qol.cfg.set('coins', '2'); qol.cfg.set('money', false)
  local rows = qol.page.rows
  for _, r in ipairs(rows) do if r.label == 'Default settings' then r.activate() end end
  check('Default settings: this page', qol.cfg.get('money') == true)
  check('and no other', qol.cfg.get('coins') == '2'); qol.cfg.set('coins', '1')

  check('a key by its name', T.named('Button 1: yes') == T.button(1) .. ': yes', T.named('Button 1: yes'))
  check('nothing the game binds is a mod key', not T.bound('H') and not T.bound('R'))
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
