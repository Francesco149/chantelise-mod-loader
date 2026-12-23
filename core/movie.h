// core/movie.h — the opening movie (chan_op.wmv), shown by the loader's own device.
//
// Stock: movie_begin() 0x40b3b0 renders the file with DirectShow into a child window of the game's.  On the Deck (Proton 11.0,
// measured) quartz draws that window with a Direct3D surface of its own, and winex11 parks it in a hidden 1x1 parent while the
// game's own surface stays on top of the game's window: sound, but the last title frame stays (docs/STEAMDECK-baseline.md),
// and elsewhere the window stretches the 4:3 picture over a wide one.  So the loader builds the same graph (same sound,
// same globals: retail's poll 0x40b5f0 and release 0x40b550 go on working, with the MUSIC loudness), but takes the decoded
// pictures out of it (sample grabber → null renderer) and presents them: 4:3 kept, black around, bilinear, through the
// game's own Present (vsync, pace, overlay, shots).
//
// When: title_menu_tick()'s idle counter 0x9e9f1fc reaches 3960 (66 s); no other caller, a new game never plays it.
// Skip: any button of player 1 or any key (stock: button 1).  A lost device is reset during it, by the game's own path.
// Not installed in lockstep.  Whatever fails before the first picture falls back to the stock window.
// Proton's placeholder (a 4 s test pattern for a video it can't decode) is recognised by its length and size: no movie.
//
// cml_loader.cfg:  opening = auto | stock | off      auto (default) = as above; stock = untouched; off = never plays
// Lua (mod.game.opening):  state() -> { playing, own, w, h, frames, shown, pos, pic, dur, late_ms, skips, last, mode }   (s)
//                          play()  the title's idle counter to its end (title's first page only)   stop()   as a skip   seek(s)  tests
#ifndef CML_MOVIE_H
#define CML_MOVIE_H
void movie_bringup(void);   // bring-up, after sym_verify and ls_bringup
#endif
