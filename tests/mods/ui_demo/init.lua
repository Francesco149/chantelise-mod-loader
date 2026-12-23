-- ui_demo — a test page of mod.ui.native (tests/lua/ui.lua): every kind of row, more rows than fit, a second page, a page of the
-- pause menu's own entry.
local ui = mod.ui.native
local v = { size = 2, flag = true, n = 3, pressed = 0, opened = 0, closed = 0, changed = 0, colour = 1 }
_G.ui_demo = v
local COL = { 0xffe04040, 0xff40c060, 0xff4080ff }
local p = ui.page("options", "Demo Page", {
  ui.choice{ label = "Size", values = { 1, 2, 3, 4 }, labels = { "Small", "Medium", "Large", "Huge" }, default = 2,
             get = function() return v.size end, set = function(x) v.size = x end, help = "Left / Right: change.  Button 3: back to Medium." },
  ui.toggle{ label = "Flag", get = function() return v.flag end, set = function(x) v.flag = x end, help = "On or off." },
  ui.number{ label = "Number", min = 0, max = 10, step = 0.5, format = "%.1f", get = function() return v.n end, set = function(x) v.n = x end },
  { label = "Greyed", value = function() return "n/a" end, enabled = function() return false end, help = "Not available here." },
  { label = "Colour", value = function() return ({ "Red", "Green", "Blue" })[v.colour] end, step = function(d) v.colour = (v.colour - 1 + d) % 3 + 1 end,
    swatch = function() return COL[v.colour] end, help = "A row with a sample of its colour." },
  { label = "A label that is much longer", value = function() return "a value that is long too" end, step = function() return false end,
    help = "This help text is so long that the pause menu's window needs its second line, and the title has to make it smaller." },
  ui.choice{ label = "Row 7", values = { "a", "b" }, get = function() return "a" end, set = function() end },
  ui.button{ label = "Press Me", center = true, activate = function() v.pressed = v.pressed + 1; ui.toast("Pressed " .. v.pressed .. " times", { id = "press" }) end, help = "Button 1." },
})
p.on_open = function() v.opened = v.opened + 1 end
p.on_close = function() v.closed = v.closed + 1 end
p.on_change = function() v.changed = v.changed + 1 end
ui.page("pause.options", "Pause Only", { ui.button{ label = "Nothing", activate = function() end } })
ui.page("pause", "Demo Entry", {
  ui.toggle{ label = "Flag", get = function() return v.flag end, set = function(x) v.flag = x end, help = "The same switch as on the Demo Page." },
  ui.button{ label = "Say hello", activate = function() ui.toast("Hello from a mod!") end, help = "Shows a toast." },
})
