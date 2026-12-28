#include <common/config/kidmode.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>
#include <common/base/options.h>
#include <common/runtime/exec.h>
#include <common/platform/audio.h>
#include <common/storage/fileio.h>

int kid_mode_active(void) {
    static int cached = -1;
    if (cached < 0) cached = file_exist(KID_MODE_FLAG) ? 1 : 0;
    return cached;
}

int kid_child_active(void) {
    return kid_mode_active() && !file_exist(KID_PARENT_FILE);
}

int kid_bright_next(const int current, const int dir) {
    if (!kid_child_active()) {
        if (dir > 0) {
            if (current >= KID_PARENT_MAX_BRIGHT) return -1;
            for (int v = KID_PARENT_MIN_BRIGHT; v < KID_PARENT_MAX_BRIGHT; v += KID_PARENT_BRIGHT_STEP)
                if (v > current) return v;
            return KID_PARENT_MAX_BRIGHT;
        }
        if (current <= KID_PARENT_MIN_BRIGHT) return -1;
        int best = KID_PARENT_MIN_BRIGHT;
        for (int v = KID_PARENT_MIN_BRIGHT; v < current && v < KID_PARENT_MAX_BRIGHT; v += KID_PARENT_BRIGHT_STEP)
            best = v;
        return best;
    }

    if (dir > 0) {
        for (int i = 0; i < KID_BRIGHT_COUNT; i++)
            if (kid_bright_levels[i] > current) return kid_bright_levels[i];
    } else {
        for (int i = KID_BRIGHT_COUNT - 1; i >= 0; i--)
            if (kid_bright_levels[i] < current) return kid_bright_levels[i];
    }
    return -1;
}

int kid_bright_percent(const int level) {
    int best = 0;
    for (int i = 1; i < KID_BRIGHT_COUNT; i++)
        if (abs(kid_bright_levels[i] - level) < abs(kid_bright_levels[best] - level)) best = i;
    return best * 100 / (KID_BRIGHT_COUNT - 1);
}

// Same rules as KID_SPEAKER_CAP in kid/limits.sh.
int kid_speaker_limit(void) {
    if (!kid_child_active() || audio_headphones_active()) return 0;

    char *sink = audio_sink_name(audio_sink_active_index());
    const int usb = sink && strcasestr(sink, "usb") != NULL;
    free(sink);
    if (usb) return 0;

    const int player = read_line_int_from(KID_SHOW_FILE, 1);
    const int show = player > 0 && kill(player, 0) == 0;
    const int limit = read_line_int_from(show ? KID_SPEAKER_MAX_SHOWS_FILE : KID_SPEAKER_MAX_FILE, 1);
    return limit >= 1 && limit <= 100 ? limit : KID_SPEAKER_MAX_DEFAULT;
}

void kid_show_playing(const int playing) {
    if (!kid_child_active()) return;

    char value[16];
    snprintf(value, sizeof(value), "%d", playing ? (int) getpid() : 0);
    const char *args[] = {DEV_SCRIPT "audio.sh", "KID_SHOW", value, NULL};
    run_exec(args, A_SIZE(args), 0, 0, NULL, NULL);
}

void kid_bright_press(const int dir, const int current, const uint32_t now_ms) {
    static int last = -1;
    static uint32_t last_ms;

    const int from = (last >= 0 && now_ms - last_ms < 2000) ? last : current;
    const int to = kid_bright_next(from, dir);
    if (to < 0) return;

    char value[8];
    snprintf(value, sizeof(value), "%d", to);
    const char *args[] = {DEV_SCRIPT "bright.sh", value, NULL};
    run_exec(args, A_SIZE(args), 1, 0, NULL, NULL);
    last = to;
    last_ms = now_ms;
}

int kid_low_warn_due(kid_low_warn *w, const int low, const int busy, const uint32_t now_ms) {
    if (!low) {
        w->warned = 0;
        return 0;
    }
    if (busy) return 0;
    if (w->warned && now_ms - w->warned_ms < KID_LOW_REPEAT_MS) return 0;

    w->warned = 1;
    w->warned_ms = now_ms;
    return 1;
}
