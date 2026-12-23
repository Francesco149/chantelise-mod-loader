/* core/embed.S — Lua sources embedded into d3d8.dll (NUL-terminated). */
    .section .rdata,"dr"
    .globl _cml_lua_dev
_cml_lua_dev:
    .incbin "lua/dev.lua"
    .byte 0
    .globl _cml_lua_game
_cml_lua_game:
    .incbin "lua/game.lua"
    .byte 0
    .globl _cml_lua_world
_cml_lua_world:
    .incbin "lua/world.lua"
    .byte 0
    .globl _cml_lua_places
_cml_lua_places:
    .incbin "lua/places.lua"
    .byte 0
    .globl _cml_lua_ui
_cml_lua_ui:
    .incbin "lua/ui.lua"
    .byte 0
    .globl _cml_lua_store
_cml_lua_store:
    .incbin "lua/store.lua"
    .byte 0
    .globl _cml_lua_config
_cml_lua_config:
    .incbin "lua/config.lua"
    .byte 0
    .globl _cml_lua_fs
_cml_lua_fs:
    .incbin "lua/fs.lua"
    .byte 0
    .globl _cml_lua_image
_cml_lua_image:
    .incbin "lua/image.lua"
    .byte 0
    .globl _cml_hud_default
_cml_hud_default:
    .incbin "../profiles/en-1.16/hud.txt"
    .byte 0
/* Comic Relief (OFL 1.1, fonts/ComicRelief-OFL.txt): metric-compatible Comic Sans MS stand-in for painted labels
   where the system has no Comic Sans (Wine / Proton / Steam Deck) — core/label.c. */
    .globl _cml_font_comicrelief
_cml_font_comicrelief:
    .incbin "fonts/ComicRelief.ttf"
    .globl _cml_font_comicrelief_end
_cml_font_comicrelief_end:
    .globl _cml_font_comicrelief_bold
_cml_font_comicrelief_bold:
    .incbin "fonts/ComicRelief-Bold.ttf"
    .globl _cml_font_comicrelief_bold_end
_cml_font_comicrelief_bold_end:
