#pragma once

// Kid mode: a GBA-like experience for young children.
// Enabled when the flag file KID_MODE_FLAG exists. The result is read once and cached.
//
// Two checks, on purpose:
//   kid_mode_active()  kid mode installed (cached). Device-wide rules that stay even after the
//                      parent combo: in-game hotkeys off, X=A/Y=B, no save states, kid brightness
//                      ladder, power-loss box hidden, clock save, Wi-Fi/Bluetooth off.
//   kid_child_active() kid mode and the parent combo not used since boot (checked every call).
//                      Child-only rules: kid picker, kid sounds, kid error/low-battery messages,
//                      emergency combos off, 3-minute idle sleep.
//
// Kid screens are laid out for the RG34XX's 720x480 display; most sizes scale from the screen
// size, but a few fixed pixel sizes (buttons, panels, battery icon) assume that resolution.

#include <stdint.h>
#include <common/base/options.h>
#define KID_MODE_FLAG "/opt/muos/config/kidmode"

// Written by the parent combo in the kid picker; kid mode menus stay off until reboot.
#define KID_PARENT_FILE "/tmp/kid_parent"

// How often the in-game runner writes changed in-game saves to the card in kid mode.
#define KID_SRAM_FLUSH_SECONDS 10
#define KID_IDLE_SLEEP_SECONDS 180

// A game counts as being played for this long after a button changes. Pickles holds off dimming (and
// the slow idle CPU speed that comes with it) meanwhile; the normal dim timer starts afterwards.
#define KID_PLAY_ACTIVE_MS 10000

// Kid brightness levels (0-255): about 1, 4, 10, 25, 50, 75 and 90 percent. The bar shows them in even
// steps from empty to full. Never 0, which turns the picture off. Same list as KID_BRIGHT_LEVELS in
// kid/limits.sh, which bright.sh uses.
static const int kid_bright_levels[] = {3, 10, 26, 64, 128, 191, 230};
#define KID_BRIGHT_COUNT ((int) (sizeof(kid_bright_levels) / sizeof(kid_bright_levels[0])))

// Speaker limits in percent of full volume, one number per file: games and the home screen, and shows
// and movies. Headphones have no limit. The muOS scripts enforce them (kid/limits.sh); the code here
// only draws the bar.
#define KID_SPEAKER_MAX_FILE       "/opt/muos/share/kid/speaker_max"
#define KID_SPEAKER_MAX_SHOWS_FILE "/opt/muos/share/kid/speaker_max_shows"
#define KID_SPEAKER_MAX_DEFAULT    40
#define KID_SHOW_FILE              RUN_PATH "kid_show"

// Kid UI sounds (8-bit blips), used instead of the theme's sounds in kid mode.
#define KID_SOUND_DIR "/opt/muos/share/kid/sound"

// Left by the game runner when a game fails to start or crashes; the picker shows a kid
// message for it and removes it.
#define KID_ERROR_FILE "/tmp/kid_game_error"

// Last known good time (seconds since 1970), saved every few minutes in kid mode. At boot an
// init script puts the clock back to it if the clock reset (fully drained battery), so the
// clock never jumps backwards for Pokemon Emerald.
#define KID_CLOCK_FILE         "/opt/muos/config/kid_clock"
#define KID_CLOCK_SAVE_SECONDS 600

// Kid picker in charge (kid mode on and the parent combo not used since boot).
int kid_child_active(void);

// Kid screensaver badge: the stock muOS logo with the kid's initials (staged per device).
#define KID_SAVER_IMAGE "/opt/muos/share/kid/screensaver.png"

// Next kid brightness from `current` in direction dir (+1 brighter, -1 dimmer), or -1 when already at
// the end. Parent mode has no kid limits: even steps of 16 from 10 up to full.
#define KID_PARENT_MIN_BRIGHT  10
#define KID_PARENT_MAX_BRIGHT  255
#define KID_PARENT_BRIGHT_STEP 16
int kid_bright_next(int current, int dir);

// How full the kid brightness bar is (0-100) at `level`.
int kid_bright_percent(int level);

// The speaker limit in force, in percent of full volume, or 0 when there is none (parent mode,
// headphones or a USB output).
int kid_speaker_limit(void);

// Tells the volume script that a show starts (1) or ends (0), so the limit for shows applies. The
// volume keeps its place on the bar.
void kid_show_playing(int playing);

int kid_mode_active(void);

// One kid brightness press (dir +1 / -1): steps the ladder from the level last set (trusted for
// 2 s, because the device brightness reading catches up later) or from `current`, and runs
// bright.sh. Shared by the picker and the in-game runner so both behave the same.
void kid_bright_press(int dir, int current, uint32_t now_ms);

// Low-battery reminder pacing: warn once when the battery turns low, then every
// KID_LOW_REPEAT_MS while it stays low. Returns 1 when a warning should show now; `busy`
// (another box on screen) postpones it without using up the warning.
#define KID_LOW_REPEAT_MS (5 * 60 * 1000)

typedef struct {
    int warned;
    uint32_t warned_ms;
} kid_low_warn;

int kid_low_warn_due(kid_low_warn *w, int low, int busy, uint32_t now_ms);
