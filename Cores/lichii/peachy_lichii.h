/* The C entry points lichii must export for PeachyEmu.
 *
 * lichii is yuzu-derived: a C++ emulator with a Qt front end and no stable C
 * API. This header is that API. Implement it once, in one new file in lichii,
 * and the Swift side never learns about the C++ inside. The names match
 * Cores/MeloNX/melonx_peachy.cs, so PeachyCore's HostCore drives both cores the
 * same way.
 *
 * Status: header is final. The implementation is the work described in
 * Docs/CORES.md: lichii has no System wrapper to call yet.
 *
 * Rules for the implementer:
 *  - Every function is safe to call before lichii_start, and does nothing.
 *  - lichii_start blocks until the game stops, like the MeloNX bridge.
 *  - Errors go to lichii_last_error, never to stdout.
 *  - No NSLog, no Qt, no exceptions across this boundary.
 */

#ifndef PEACHY_LICHII_H
#define PEACHY_LICHII_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Creates the emulated system and the app data folders. */
void lichii_initialize(void);

/* Sets the CAMetalLayer the core draws into, and its pixels.
 * `layer` is a CAMetalLayer* from Swift, passed as a pointer value. */
void lichii_set_layer(uintptr_t layer, int width, int height);

/* Copies prod.keys where lichii reads it, then reloads it.
 * Pass NULL to reload the keys already in place.
 * Returns 0 on success, -1 on failure. */
int lichii_load_keys(const char *path);

/* Starts `game_path` and runs until it stops.
 * game_path    an .nsp, .xci or .nup the user opened.
 * data_dir     a writable folder for saves and cache.
 * docked       0 for handheld, 1 for television mode.
 * render_scale 1.0 for native, 2.0 for double.
 * Returns 0 when the game stops normally, non-zero on failure. */
int lichii_start(const char *game_path, const char *data_dir, int docked, float render_scale);

/* Stops the running game. Safe to call twice. */
void lichii_stop(void);

/* Pauses or resumes. `paused` is 0 or 1. */
void lichii_pause(int paused);

/* Sets one button. `button_id` follows yuzu's NpadButton order, which
 * HostCore.yuzuButtons mirrors. `pressed` is 0 or 1. */
void lichii_button(int button_id, int pressed);

/* Sets one stick. `stick_id` 0 is the left stick, 1 the right.
 * `x` and `y` are -1 to 1. */
void lichii_stick(int stick_id, float x, float y);

/* Returns 1 while a game runs. */
int lichii_is_running(void);

/* Writes the last error into `buffer` and returns its length, or 0. */
int lichii_last_error(char *buffer, int length);

#ifdef __cplusplus
}
#endif

#endif /* PEACHY_LICHII_H */
