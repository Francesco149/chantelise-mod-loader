// core/movie_d3d8.h — movie.c's calls on the game's D3D8 device (d3d8.h and d3d9.h don't share a translation unit).
// The wrapped device for Present / TestCooperativeLevel (shots, pace, tests' lost device); the real one for the quad that
// shows the picture when there is no D3D9 shim (backend=d3d8).
#ifndef CML_MOVIE_D3D8_H
#define CML_MOVIE_D3D8_H
#include <windows.h>
int   movie8_lost(void);                        // TestCooperativeLevel says no
void  movie8_present(void);
void *movie8_lock(int w, int h, int *pitch);    // the picture's texture (made on first use)
void  movie8_unlock(void);
void  movie8_target(int *w, int *h);            // the back buffer's size
void  movie8_draw(int picture, RECT to);        // black, then the picture at `to` (bilinear)
void  movie8_drop(void);                        // before Reset, and at the end
#endif
