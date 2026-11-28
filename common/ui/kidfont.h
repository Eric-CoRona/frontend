#pragma once

#include <lvgl/lvgl.h>

// Kid mode theme: the blocky pixel lettering and colours of the kid boot logo.
//
// Colours come from a palette picked per device: the file KID_PALETTE_FILE holds a palette
// name ("theo" navy/green/blue, the default; "lucy" violet/pink/lavender). The names below
// are roles: GREEN = accent (selected things), BLUE = secondary text, SEA = unselected
// outlines, LOW = battery warnings.
#define KID_PALETTE_FILE "/opt/muos/config/kid_palette"

typedef enum {
    KID_C_BG,
    KID_C_BG_LOW,
    KID_C_PANEL,
    KID_C_GREEN,
    KID_C_BLUE,
    KID_C_SEA,
    KID_C_SHADOW,
    KID_C_WHITE,
    KID_C_LOW,
    KID_C_COUNT
} kid_colour;

uint32_t kid_col(kid_colour c);

#define KID_COL_BG     kid_col(KID_C_BG)
#define KID_COL_BG_LOW kid_col(KID_C_BG_LOW)
#define KID_COL_PANEL  kid_col(KID_C_PANEL)
#define KID_COL_GREEN  kid_col(KID_C_GREEN)
#define KID_COL_BLUE   kid_col(KID_C_BLUE)
#define KID_COL_SEA    kid_col(KID_C_SEA)
#define KID_COL_SHADOW kid_col(KID_C_SHADOW)
#define KID_COL_WHITE  kid_col(KID_C_WHITE)
#define KID_COL_LOW    kid_col(KID_C_LOW)

#define KID_LOW_BATTERY_PCT 10

// A 5x7 pixel font drawn at a whole-number scale (1 to 8), so letters stay crisp.
// Lowercase letters have their own shapes (with descenders), so game names read easily.
const lv_font_t *kid_font(int scale);

// Sets a recolor label's text. Write the accent colour in the text as #78E650 (Theo's green);
// it is swapped for this device's accent, so one hint string serves every palette.
void kid_label_set_hint(lv_obj_t *label, const char *text);

// Paints the boot-screen background (palette gradient with a faint pixel dot grid) on obj.
void kid_style_background(lv_obj_t *obj);

// Restyles the brightness and volume pop-up bars (square panel, palette colours).
void kid_style_progress_bars(void);

// Pixel battery: a panel with four bars and a nub, plus a lightning bolt while charging.
// Scale 1 is 60x32 px (bolt adds 27 px to the right). Call kid_battery_set to update it.
lv_obj_t *kid_battery_create(lv_obj_t *parent, int scale);
void kid_battery_set(lv_obj_t *battery, int percent, int charging);

// Battery level from the muOS battery daemon, and whether it counts as low (and not charging).
int kid_battery_percent(void);
int kid_battery_charging(void);
int kid_battery_low(void);
