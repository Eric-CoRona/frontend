#include <math.h>
#include <stdlib.h>
#include <stdint.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_image.h>
#include <common/runtime/log.h>
#include <common/saver/saver.h>
#include <common/saver/dvd.h>
#include <common/ui/kidfont.h>

typedef struct {
    saver_state_t base;

    SDL_Texture *tex;
    SDL_Rect rect;

    int32_t fx, fy;
    int32_t vx, vy;
    int32_t speed_fp_per_ms;

    int32_t max_fx;
    int32_t max_fy;
    int kid;  // kid octagon: keep its colours fixed (no bounce colour change or glow)
} dvd_module_t;

static dvd_module_t mod = {0};

static void dvd_bounce_colour(void) {
    static int index = 0;
    static int last_index = -1;

    if (index == last_index) index = (index + 1) % SAVER_PASTEL_COUNT;

    uint8_t r, g, b;
    saver_pastel_pick(index, &r, &g, &b);

    if (mod.tex) SDL_SetTextureColorMod(mod.tex, r, g, b);
    LOG_DEBUG("saver", "DVD Colour Change: #%02X%02X%02X", r, g, b);

    last_index = index;
    index = (index + 1) % SAVER_PASTEL_COUNT;
}

static void dvd_recompute_layout(void) {
    int mx = mod.base.screen_w - mod.rect.w;
    int my = mod.base.screen_h - mod.rect.h;

    if (mx < 0) mx = 0;
    if (my < 0) my = 0;

    mod.max_fx = (int32_t) mx << SAVER_FRAME_SHF;
    mod.max_fy = (int32_t) my << SAVER_FRAME_SHF;
}

static void dvd_launch(void) {
    int sx = (random() & 1) ? 1 : -1;
    int sy = (random() & 1) ? 1 : -1;

    mod.vx = sx;
    mod.vy = sy;
}

static int dvd_advance_axis(int32_t *position, int32_t *velocity, const int32_t limit, const int64_t step) {
    if (limit <= 0) {
        *position = 0;
        return 0;
    }

    int bounced = 0;
    int64_t next = (int64_t) *position + (int64_t) *velocity * step;

    while ((next <= 0 && *velocity < 0) || (next >= limit && *velocity > 0)) {
        if (next <= 0) {
            next = -next;
        } else {
            next = (int64_t) limit * 2 - next;
        }

        *velocity = -*velocity;
        bounced = 1;
    }

    *position = (int32_t) next;
    return bounced;
}

static void dvd_on_speed_changed(void *user) {
    (void) user;

    int speed = mod.base.speed;
    if (speed < 1) speed = 1;

    mod.speed_fp_per_ms = (int32_t) ((speed * SAVER_FRAME_ONE) / 1000);
}

static void dvd_on_idle_enter(void *user) {
    (void) user;

    int max_x = mod.base.screen_w - mod.rect.w;
    int max_y = mod.base.screen_h - mod.rect.h;

    if (max_x < 1) max_x = 1;
    if (max_y < 1) max_y = 1;

    mod.fx = ((int32_t) saver_rand_range(max_x)) << SAVER_FRAME_SHF;
    mod.fy = ((int32_t) saver_rand_range(max_y)) << SAVER_FRAME_SHF;
    dvd_launch();

    if (mod.tex) SDL_SetTextureColorMod(mod.tex, 255, 255, 255);
}

static int dvd_init_surface(SDL_Renderer *renderer, SDL_Surface *surf, int screen_w, int screen_h);

int dvd_init(SDL_Renderer *renderer, const char *png_path, int screen_w, int screen_h) {
    SDL_Surface *surf = IMG_Load(png_path);
    if (!surf) {
        LOG_ERROR("saver", "DVD Bounce PNG load failed: %s", IMG_GetError());
        return 0;
    }

    mod.kid = 0;
    return dvd_init_surface(renderer, surf, screen_w, screen_h);
}

// Regular octagon with flat top, bottom and sides: inside when |x|, |y| <= a and |x| + |y| <= a * sqrt(2).
static int octagon_inside(const float x, const float y, const float a) {
    const float ax = fabsf(x), ay = fabsf(y);
    return ax <= a && ay <= a && ax + ay <= a * 1.41421356f;
}

int dvd_init_kid_octagon(SDL_Renderer *renderer, int screen_w, int screen_h) {
    int size = screen_h / 3;
    if (size < 32) size = 32;
    const float a = (float) size / 2.0f - 0.5f;
    const float edge = (float) size / 20.0f;

    SDL_Surface *surf = SDL_CreateRGBSurfaceWithFormat(0, size, size, 32, SDL_PIXELFORMAT_ARGB8888);
    if (!surf) {
        LOG_ERROR("saver", "Kid octagon surface failed: %s", SDL_GetError());
        return 0;
    }

    const uint32_t fill = KID_COL_GREEN, rim = KID_COL_BLUE;
    uint32_t *px = (uint32_t *) surf->pixels;
    const int pitch = surf->pitch / 4;
    const float c = (float) size / 2.0f;

    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            int in = 0, core = 0;
            // 4x4 samples per pixel for soft edges
            for (int sy = 0; sy < 4; sy++) {
                for (int sx = 0; sx < 4; sx++) {
                    const float fx = (float) x + ((float) sx + 0.5f) / 4.0f - c;
                    const float fy = (float) y + ((float) sy + 0.5f) / 4.0f - c;
                    if (octagon_inside(fx, fy, a)) {
                        in++;
                        if (octagon_inside(fx, fy, a - edge)) core++;
                    }
                }
            }
            if (!in) {
                px[y * pitch + x] = 0;
                continue;
            }
            const uint32_t alpha = (uint32_t) (in * 255 / 16);
            uint32_t rgb = rim;
            if (core) {
                const int t = core * 256 / in;  // blend rim -> fill across the inner edge
                const uint32_t r = (((rim >> 16) & 255) * (256 - t) + ((fill >> 16) & 255) * t) >> 8;
                const uint32_t g = (((rim >> 8) & 255) * (256 - t) + ((fill >> 8) & 255) * t) >> 8;
                const uint32_t b = ((rim & 255) * (256 - t) + (fill & 255) * t) >> 8;
                rgb = r << 16 | g << 8 | b;
            }
            px[y * pitch + x] = alpha << 24 | (rgb & 0xFFFFFF);
        }
    }

    mod.kid = 1;
    return dvd_init_surface(renderer, surf, screen_w, screen_h);
}

static int dvd_init_surface(SDL_Renderer *renderer, SDL_Surface *surf, int screen_w, int screen_h) {
    mod.tex = SDL_CreateTextureFromSurface(renderer, surf);
    SDL_FreeSurface(surf);
    if (!mod.tex) return 0;

    SDL_SetTextureBlendMode(mod.tex, SDL_BLENDMODE_BLEND);
    SDL_SetTextureAlphaMod(mod.tex, 255);

    SDL_QueryTexture(mod.tex, NULL, NULL, &mod.rect.w, &mod.rect.h);

    saver_init_base(
        &mod.base, screen_w, screen_h, "DVD Bounce", 255, 255, 255, dvd_on_speed_changed, dvd_on_idle_enter, &mod
    );

    dvd_on_speed_changed(NULL);
    dvd_recompute_layout();

    int max_x = screen_w - mod.rect.w;
    int max_y = screen_h - mod.rect.h;

    if (max_x < 1) max_x = 1;
    if (max_y < 1) max_y = 1;

    mod.fx = ((int32_t) saver_rand_range(max_x)) << SAVER_FRAME_SHF;
    mod.fy = ((int32_t) saver_rand_range(max_y)) << SAVER_FRAME_SHF;
    dvd_launch();

    mod.rect.x = mod.fx >> SAVER_FRAME_SHF;
    mod.rect.y = mod.fy >> SAVER_FRAME_SHF;

    SDL_SetTextureColorMod(mod.tex, 255, 255, 255);

    LOG_INFO("saver", "DVD Bounce Initialised (%dx%d), speed=%d", mod.rect.w, mod.rect.h, mod.base.speed);

    return 1;
}

void dvd_update(void) {
    uint32_t now = SDL_GetTicks();
    if (!saver_poll_idle(&mod.base, now)) return;

    uint32_t elapsed = now - mod.base.last_tick;
    if (!elapsed) return;
    mod.base.last_tick = now;

    if (mod.speed_fp_per_ms == 0) return;
    const int64_t step = (int64_t) mod.speed_fp_per_ms * elapsed;
    const int bounced_x = dvd_advance_axis(&mod.fx, &mod.vx, mod.max_fx, step);
    const int bounced_y = dvd_advance_axis(&mod.fy, &mod.vy, mod.max_fy, step);
    const int bounced = bounced_x || bounced_y;

    if (bounced && !mod.kid && mod.base.speed >= SAVER_SPEED_COLOUR_THRESHOLD) dvd_bounce_colour();

    int x = mod.fx >> SAVER_FRAME_SHF;
    int y = mod.fy >> SAVER_FRAME_SHF;
    if (x != mod.rect.x) mod.rect.x = x;
    if (y != mod.rect.y) mod.rect.y = y;
}

void dvd_render(SDL_Renderer *renderer) {
    if (!mod.base.enabled || !mod.base.idle_active || !mod.tex) return;

    SDL_RenderCopy(renderer, mod.tex, NULL, &mod.rect);

    if (!mod.kid && mod.base.speed >= SAVER_SPEED_COLOUR_THRESHOLD) {
        int range = mod.base.speed - SAVER_SPEED_COLOUR_THRESHOLD;
        if (range > 120) range = 120;

        const int min_boost = 32;
        const int max_boost = 96;
        int boost = min_boost + (range * (max_boost - min_boost) / 120);

        SDL_SetTextureBlendMode(mod.tex, SDL_BLENDMODE_ADD);
        SDL_SetTextureAlphaMod(mod.tex, (uint8_t) boost);
        SDL_RenderCopy(renderer, mod.tex, NULL, &mod.rect);

        SDL_SetTextureBlendMode(mod.tex, SDL_BLENDMODE_BLEND);
        SDL_SetTextureAlphaMod(mod.tex, 255);
    }
    saver_perf_note_draw_calls(!mod.kid && mod.base.speed >= SAVER_SPEED_COLOUR_THRESHOLD ? 2u : 1u);
}

int dvd_active(void) {
    return saver_active_base(&mod.base);
}

void dvd_stop(void) {
    saver_stop_base(&mod.base);
}

void dvd_shutdown(void) {
    if (mod.tex) {
        SDL_DestroyTexture(mod.tex);
        mod.tex = NULL;
    }

    saver_shutdown_base(&mod.base);
}
