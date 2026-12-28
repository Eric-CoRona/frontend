#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <common/config/config.h>
#include <common/config/kidmode.h>
#include <common/platform/device.h>
#include <common/runtime/exec.h>
#include <common/storage/fileio.h>
#include <common/runtime/init.h>
#include <common/runtime/log.h>
#include "governor_boost.h"

#define GOVERNOR_NAME_MAX 64

#define GAMEPLAY_BOOST_RATIO   0.99
#define GAMEPLAY_ENTER_WINDOWS 2
#define GAMEPLAY_EXIT_WINDOWS  8

#define GAMEPLAY_GUARD_INTERVAL_MS 250

#define GAMEPLAY_CORE_PRESSURE_RATIO  0.75
#define GAMEPLAY_CORE_PRESSURE_FRAMES 4

static unsigned boost_depth = 0;
static int governor_changed = 0;
static int cleanup_registered = 0;
static char saved_governor[GOVERNOR_NAME_MAX] = "";
static char session_governor[GOVERNOR_NAME_MAX] = "";
static int gameplay_boost_active = 0;
static unsigned gameplay_miss_windows = 0;
static unsigned gameplay_stable_windows = 0;
static unsigned gameplay_pressure_frames = 0;
static int idle_overridden = 0; // a running game replaced the idle governor

static int read_governor(char out[GOVERNOR_NAME_MAX]) {
    out[0] = '\0';
    if (!*device.cpu.governor) return -1;

    char *raw = read_all_char_from(device.cpu.governor);
    if (!raw || !*raw) {
        free(raw);
        return -1;
    }

    char *begin = raw;
    while (*begin && isspace((unsigned char) *begin))
        begin++;

    char *end = begin + strlen(begin);
    while (end > begin && isspace((unsigned char) end[-1]))
        end--;
    *end = '\0';

    if (!*begin) {
        free(raw);
        return -1;
    }

    snprintf(out, GOVERNOR_NAME_MAX, "%s", begin);
    free(raw);
    return 0;
}

// Kid mode: the idle governor (powersave) is never what a game should go back to after a boost. If
// it was left behind by sleep or dimming, use the one the game started with, or the device default.
static void replace_idle_governor(void) {
    if (!kid_mode_active()) return;

    const char *idle = config.settings.power.gov.idle;
    if (strcmp(saved_governor, idle) != 0) {
        if (!*session_governor) snprintf(session_governor, sizeof(session_governor), "%s", saved_governor);
        return;
    }

    const char *wanted = *session_governor ? session_governor : device.cpu.dflt;
    if (!*wanted || strcmp(wanted, idle) == 0) return;

    LOG_WARN(mux_module, "Governor boost: found idle governor %s during a game; using %s", idle, wanted);
    idle_overridden = 1;
    snprintf(saved_governor, sizeof(saved_governor), "%s", wanted);
}

void governor_boost_begin(const char *reason) {
    if (!cleanup_registered) {
        if (atexit(governor_boost_shutdown) == 0) cleanup_registered = 1;
    }
    if (boost_depth++ > 0) return;

    governor_changed = 0;
    saved_governor[0] = '\0';
    if (read_governor(saved_governor) != 0) {
        LOG_WARN(mux_module, "Governor boost unavailable: could not read current governor");
        return;
    }

    replace_idle_governor();

    char current[GOVERNOR_NAME_MAX];
    if (read_governor(current) == 0 && strcmp(current, "performance") == 0) {
        LOG_DEBUG(mux_module, "Governor boost already satisfied%s%s", reason ? " for " : "", reason ? reason : "");
        return;
    }

    if (set_scaling_governor("performance", 0) == 0) {
        governor_changed = 1;
        LOG_INFO(
            mux_module, "Governor boost: %s -> performance%s%s", saved_governor, reason ? " for " : "",
            reason ? reason : ""
        );
    }
}

void governor_boost_end(void) {
    if (boost_depth == 0) {
        LOG_WARN(mux_module, "Unbalanced governor boost end ignored");
        return;
    }
    if (--boost_depth > 0) return;

    if (governor_changed) {
        char current[GOVERNOR_NAME_MAX];
        if (read_governor(current) == 0 && strcmp(current, "performance") == 0) {
            if (set_scaling_governor(saved_governor, 0) == 0)
                LOG_INFO(mux_module, "Governor boost: restored %s", saved_governor);
        } else {
            LOG_INFO(mux_module, "Governor boost: governor changed externally; leaving it untouched");
        }
    }

    governor_changed = 0;
    saved_governor[0] = '\0';
}

void governor_boost_gameplay_update(const double observed_fps, const double target_fps, const int force) {
    if (target_fps <= 0.0 || observed_fps < 0.0) return;

    const int missed = observed_fps < target_fps * GAMEPLAY_BOOST_RATIO;
    const int stable = !missed;

    if (!gameplay_boost_active) {
        gameplay_stable_windows = 0;
        gameplay_miss_windows = missed ? gameplay_miss_windows + 1 : 0;

        if (!force && gameplay_miss_windows < GAMEPLAY_ENTER_WINDOWS) return;

        gameplay_miss_windows = 0;
        gameplay_boost_active = 1;
        governor_boost_begin(force ? "fast forward" : "sustained frame misses");
        return;
    }

    gameplay_miss_windows = 0;

    // Kid mode: the boost can be undone from outside (waking from dim or sleep). If frames are still being
    // missed, put it back instead of waiting for a stable spell that never comes.
    if (missed && kid_mode_active()) {
        char current[GOVERNOR_NAME_MAX];
        if (read_governor(current) == 0 && strcmp(current, "performance") != 0
            && set_scaling_governor("performance", 0) == 0) {
            governor_changed = 1;
            LOG_INFO(mux_module, "Governor boost: %s -> performance again", current);
        }
    }

    if (force) {
        gameplay_stable_windows = 0;
        return;
    }

    gameplay_stable_windows = stable ? gameplay_stable_windows + 1 : 0;
    if (gameplay_stable_windows < GAMEPLAY_EXIT_WINDOWS) return;

    LOG_INFO(mux_module, "Governor boost: gameplay stable; restoring the session governor");
    gameplay_boost_active = 0;
    gameplay_stable_windows = 0;
    governor_boost_end();
}

void governor_boost_gameplay_pressure(const double core_ms, const double frame_budget_ms) {
    if (core_ms <= 0.0 || frame_budget_ms <= 0.0) {
        gameplay_pressure_frames = 0;
        return;
    }

    if (core_ms < frame_budget_ms * GAMEPLAY_CORE_PRESSURE_RATIO) {
        gameplay_pressure_frames = 0;
        return;
    }

    if (gameplay_boost_active) {
        gameplay_pressure_frames = 0;
        gameplay_stable_windows = 0;
        return;
    }

    if (++gameplay_pressure_frames < GAMEPLAY_CORE_PRESSURE_FRAMES) return;

    gameplay_pressure_frames = 0;
    gameplay_miss_windows = 0;
    gameplay_stable_windows = 0;
    gameplay_boost_active = 1;
    governor_boost_begin("sustained core pressure");
}

void governor_boost_gameplay_idle(void) {
    gameplay_miss_windows = 0;
    gameplay_stable_windows = 0;
    gameplay_pressure_frames = 0;

    if (gameplay_boost_active) {
        gameplay_boost_active = 0;
        governor_boost_end();
    }

    // Dimming slows the CPU a moment before it pauses the game, and the game may have undone that in between. Now
    // that it is paused, go back to the idle governor to save battery. Waking restores the normal one.
    if (idle_overridden) {
        idle_overridden = 0;
        // The file stays behind holding 0 after waking, so its content matters and not just that it exists.
        if (kid_mode_active() && file_exist(IDLE_STATE) && read_line_int_from(IDLE_STATE, 1) == 1)
            set_scaling_governor(config.settings.power.gov.idle, 0);
    }
}

// Kid mode: a running game never stays on the idle governor, whoever set it. Two checks in a row must see it, so
// that suspend, which sets it just before it freezes the game, is normally left alone.
void governor_boost_gameplay_guard(const uint32_t now) {
    static uint32_t next_check = 0;
    static int seen = 0;

    if (!kid_mode_active() || (int32_t) (now - next_check) < 0) return;
    next_check = now + GAMEPLAY_GUARD_INTERVAL_MS;

    const char *idle = config.settings.power.gov.idle;
    char current[GOVERNOR_NAME_MAX];
    if (read_governor(current) != 0 || strcmp(current, idle) != 0) {
        seen = 0;
        return;
    }
    if (++seen < 2) return;
    seen = 0;

    const char *wanted = gameplay_boost_active ? "performance" : *session_governor ? session_governor : device.cpu.dflt;
    if (!*wanted || strcmp(wanted, idle) == 0) return;

    if (set_scaling_governor(wanted, 0) != 0) return;
    idle_overridden = 1;
    LOG_WARN(mux_module, "Governor boost: idle governor %s during play; back to %s", idle, wanted);
}

void governor_boost_shutdown(void) {
    governor_boost_gameplay_idle();
    if (boost_depth == 0) return;

    boost_depth = 1;
    governor_boost_end();
}
