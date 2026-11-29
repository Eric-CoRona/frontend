#include <math.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <SDL2/SDL.h>
#include <common/runtime/log.h>
#include <common/saver/saver.h>
#include <common/saver/poodle.h>
#include <common/ui/kidfont.h>

// The picture is drawn on a 120x80 pixel grid and scaled up with hard edges.
#define PD_W        120
#define PD_H        80
#define PD_FRAME_MS 80    // redraw rate (12.5 fps is plenty for a slow breath)
#define PD_BREATH_S 3.2f  // one breath, in seconds
#define PD_ZZZ_S    3.0f  // one Z floating up, in seconds

typedef struct {
    uint8_t r, g, b;
} pd_rgb;

typedef struct {
    saver_state_t base;
    SDL_Texture *texture;
    uint8_t pixels[PD_H][PD_W][3];
    uint32_t start;
    uint32_t last_frame;
    int dirty;
    pd_rgb bg, bg2, bed, bed2, bedin, accent;
} poodle_module_t;

static poodle_module_t mod = {0};

static const pd_rgb WHITE = {0xF4, 0xF2, 0xEE};
static const pd_rgb SHADE = {0xC8, 0xC4, 0xCC};
static const pd_rgb BLACK = {0x1A, 0x16, 0x1C};
static const pd_rgb GREY = {0x44, 0x3E, 0x48};
static const pd_rgb NOSE = {0x10, 0x0C, 0x10};
static const pd_rgb DROOL = {0xBE, 0xE6, 0xFF};
static const pd_rgb SHINE = {0xFF, 0xFF, 0xFF};
static const pd_rgb STAR = {0xFF, 0xFF, 0xE6};

static pd_rgb hex(const uint32_t c) {
    return (pd_rgb) {(uint8_t) (c >> 16), (uint8_t) (c >> 8), (uint8_t) c};
}

static pd_rgb mix(const pd_rgb a, const pd_rgb b, const float t) {
    return (pd_rgb) {
        (uint8_t) (a.r + (b.r - a.r) * t), (uint8_t) (a.g + (b.g - a.g) * t), (uint8_t) (a.b + (b.b - a.b) * t)
    };
}

static void put(const int x, const int y, const pd_rgb c) {
    if (x < 0 || y < 0 || x >= PD_W || y >= PD_H) return;
    mod.pixels[y][x][0] = c.r;
    mod.pixels[y][x][1] = c.g;
    mod.pixels[y][x][2] = c.b;
}

static int is(const int x, const int y, const pd_rgb c) {
    if (x < 0 || y < 0 || x >= PD_W || y >= PD_H) return 0;
    return mod.pixels[y][x][0] == c.r && mod.pixels[y][x][1] == c.g && mod.pixels[y][x][2] == c.b;
}

static void rect(const int x0, const int y0, const int x1, const int y1, const pd_rgb c) {
    for (int y = y0; y <= y1; y++)
        for (int x = x0; x <= x1; x++)
            put(x, y, c);
}

static void blob(const float cx, const float cy, const float rx, const float ry, const pd_rgb c) {
    if (rx <= 0 || ry <= 0) return;
    for (int y = (int) floorf(cy - ry); y <= (int) ceilf(cy + ry); y++) {
        const float dy = ((float) y + 0.5f - cy) / ry;
        if (dy < -1.0f || dy > 1.0f) continue;
        const float dx = rx * sqrtf(1.0f - dy * dy);
        for (int x = (int) floorf(cx - dx + 0.5f); x <= (int) floorf(cx + dx - 0.5f); x++)
            put(x, y, c);
    }
}

// An oval with round puffs around its edge: poodle curls.
static void fluff(const float cx, const float cy, const float rx, const float ry, const pd_rgb c, const int n,
                  const float r) {
    blob(cx, cy, rx, ry, c);
    for (int i = 0; i < n; i++) {
        const float a = 2.0f * (float) M_PI * (float) i / (float) n;
        blob(cx + cosf(a) * rx, cy + sinf(a) * ry, r, r, c);
    }
}

// Light grey flecks on the white coat, the same every frame (fixed seed).
static void curls(const int x0, const int y0, const int x1, const int y1, uint32_t seed) {
    const int n = (x1 - x0) * (y1 - y0) / 9;
    for (int i = 0; i < n; i++) {
        seed = seed * 1103515245u + 12345u;
        const int x = x0 + (int) ((seed >> 16) % (uint32_t) (x1 - x0 + 1));
        seed = seed * 1103515245u + 12345u;
        const int y = y0 + (int) ((seed >> 16) % (uint32_t) (y1 - y0 + 1));
        if (is(x, y, WHITE)) put(x, y, SHADE);
    }
}

static void line(int x0, int y0, const int x1, const int y1, const pd_rgb c) {
    const int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
    const int dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        put(x0, y0, c);
        if (x0 == x1 && y0 == y1) break;
        const int e2 = 2 * err;
        if (e2 >= dy) err += dy, x0 += sx;
        if (e2 <= dx) err += dx, y0 += sy;
    }
}

static void draw(const float t) {
    // Sky: palette gradient, a few twinkling stars.
    for (int y = 0; y < PD_H; y++) {
        const pd_rgb c = mix(mod.bg, mod.bg2, (float) y / PD_H);
        for (int x = 0; x < PD_W; x++)
            put(x, y, c);
    }
    static const int stars[][3] = {{10, 8, 0}, {30, 14, 30}, {95, 6, 60}, {108, 18, 20}, {70, 10, 80}, {50, 4, 50}};
    for (size_t i = 0; i < sizeof(stars) / sizeof(stars[0]); i++)
        if (fmodf(t * 0.5f + stars[i][2] / 100.0f, 1.0f) < 0.7f) put(stars[i][0], stars[i][1], STAR);

    // Round bed.
    blob(60, 61, 44, 14, mod.bed2);
    blob(60, 58, 44, 13, mod.bed);
    blob(60, 57, 36, 9, mod.bedin);

    // Breath: 0 (out) .. 1 (in).
    const float b = (sinf(t * 2.0f * (float) M_PI / PD_BREATH_S) + 1.0f) / 2.0f;
    const float sw = 1.0f + 0.05f * b;

    // Body: curled-up oval with a black saddle.
    const float cx = 52, cy = 49 - b * 0.8f;
    fluff(cx, cy + 1, floorf(21 * sw), floorf(8 * sw), SHADE, 14, 3);
    fluff(cx, cy, floorf(20 * sw), floorf(7 * sw), WHITE, 14, 3);
    blob(cx - 4, cy - 4, floorf(9 * sw), 3, BLACK);
    blob(cx - 6, cy - 5, 3, 1, GREY);
    curls((int) cx - 22, (int) (cy - 9), (int) cx + 20, (int) (cy + 8), 7);

    // Pompom tail, tucked back leg, front legs stretched under the head.
    fluff(cx - 24, cy - 6, 3, 3, WHITE, 6, 2);
    put((int) cx - 24, (int) (cy - 6), SHADE);
    rect((int) cx - 12, (int) (cy + 6), (int) cx + 2, (int) (cy + 7), WHITE);
    fluff(cx + 4, cy + 7, 2, 1, WHITE, 5, 2);
    rect((int) cx + 14, (int) (cy + 5), (int) cx + 36, (int) (cy + 6), WHITE);
    rect((int) cx + 14, (int) (cy + 7), (int) cx + 34, (int) (cy + 7), SHADE);
    fluff(cx + 37, cy + 5, 2, 1, WHITE, 5, 2);

    // Head resting on the paws: round skull, topknot, long snout, black nose.
    const float hx = cx + 26, hy = cy - 3 + b * 0.5f;
    const int ix = (int) hx, iy = (int) hy;
    fluff(hx, hy, 6, 5, WHITE, 9, 2);
    fluff(hx - 1, hy - 7, 4, 3, WHITE, 7, 2);
    curls(ix - 7, iy - 10, ix + 6, iy + 5, 11);
    rect(ix + 4, iy + 1, ix + 14, iy + 4, WHITE);
    rect(ix + 5, iy, ix + 13, iy + 5, WHITE);
    line(ix + 5, iy + 5, ix + 13, iy + 5, SHADE);
    rect(ix + 13, iy + 1, ix + 15, iy + 2, NOSE);

    // Long curly black ear.
    blob(hx - 4, hy + 4, 3, 7, BLACK);
    static const int ear[][2] = {{-6, 0}, {-2, 3}, {-6, 6}, {-2, 9}, {-5, 11}};
    for (size_t i = 0; i < sizeof(ear) / sizeof(ear[0]); i++) put(ix + ear[i][0], iy + ear[i][1], GREY);

    // Closed eye.
    put(ix + 1, iy, BLACK);
    put(ix + 2, iy + 1, BLACK);
    put(ix + 3, iy + 1, BLACK);
    put(ix + 4, iy, BLACK);

    // Drool: grows with each breath in.
    const int dl = 1 + (int) (b * 3);
    line(ix + 11, iy + 6, ix + 11, iy + 5 + dl, DROOL);
    put(ix + 11, iy + 6 + dl, SHINE);

    // Three Zs floating up and fading.
    for (int k = 0; k < 3; k++) {
        const float ph = fmodf(t / PD_ZZZ_S + (float) k / 3.0f, 1.0f);
        const int zx = ix + 8 + (int) (ph * 10) + (int) (sinf(ph * 6) * 2);
        const int zy = (int) (hy - 12 - ph * 24);
        const int s = 3 + (int) (ph * 3);
        const pd_rgb c = mix(mod.accent, mod.bg, ph * 0.7f);
        line(zx, zy, zx + s, zy, c);
        line(zx + s, zy, zx, zy + s, c);
        line(zx, zy + s, zx + s, zy + s, c);
    }
}

static void on_idle_enter(void *user) {
    (void) user;
    mod.start = SDL_GetTicks();
    mod.last_frame = 0;
    mod.dirty = 1;
}

int poodle_init(SDL_Renderer *renderer, const int screen_w, const int screen_h) {
    saver_init_base(&mod.base, screen_w, screen_h, "Sleeping Poodle", 0xFF, 0x8F, 0xCB, NULL, on_idle_enter, &mod);

    mod.bg = hex(KID_COL_BG);
    mod.bg2 = hex(KID_COL_BG_LOW);
    mod.bed = hex(KID_COL_BLUE);
    mod.bed2 = hex(KID_COL_SEA);
    mod.bedin = mix(hex(KID_COL_SEA), hex(KID_COL_PANEL), 0.35f);
    mod.accent = hex(KID_COL_GREEN);

    if (mod.texture) SDL_DestroyTexture(mod.texture);
    SDL_SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "nearest");
    mod.texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGB24, SDL_TEXTUREACCESS_STREAMING, PD_W, PD_H);
    if (!mod.texture) {
        LOG_ERROR("saver", "Sleeping Poodle: no texture: %s", SDL_GetError());
        return 0;
    }

    mod.start = SDL_GetTicks();
    mod.dirty = 1;
    LOG_INFO("saver", "Sleeping Poodle Initialised (%dx%d)", screen_w, screen_h);
    return 1;
}

void poodle_update(void) {
    const uint32_t now = SDL_GetTicks();
    if (!saver_poll_idle(&mod.base, now)) return;
    if (mod.last_frame && now - mod.last_frame < PD_FRAME_MS) return;
    mod.last_frame = now;
    draw((float) (now - mod.start) / 1000.0f);
    mod.dirty = 1;
}

void poodle_render(SDL_Renderer *renderer) {
    if (!mod.base.enabled || !mod.base.idle_active || !mod.texture) return;

    if (mod.dirty) {
        SDL_UpdateTexture(mod.texture, NULL, mod.pixels, PD_W * 3);
        mod.dirty = 0;
    }

    // Fill the screen keeping the 3:2 grid square: letterbox in the sky colour if needed.
    SDL_SetRenderDrawColor(renderer, mod.bg2.r, mod.bg2.g, mod.bg2.b, 255);
    SDL_RenderClear(renderer);
    int scale = mod.base.screen_w / PD_W;
    if (mod.base.screen_h / PD_H < scale) scale = mod.base.screen_h / PD_H;
    if (scale < 1) scale = 1;
    const SDL_Rect dst = {
        (mod.base.screen_w - PD_W * scale) / 2, (mod.base.screen_h - PD_H * scale) / 2, PD_W * scale, PD_H * scale
    };
    SDL_RenderCopy(renderer, mod.texture, NULL, &dst);
    saver_perf_note_draw_calls(2);
}

int poodle_active(void) {
    return saver_active_base(&mod.base);
}

void poodle_stop(void) {
    saver_stop_base(&mod.base);
}

void poodle_shutdown(void) {
    if (mod.texture) {
        SDL_DestroyTexture(mod.texture);
        mod.texture = NULL;
    }
    saver_shutdown_base(&mod.base);
}
