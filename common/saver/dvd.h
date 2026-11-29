#pragma once

#include <SDL2/SDL.h>

int dvd_init(SDL_Renderer *renderer, const char *png_path, int screen_w, int screen_h);

// Kid mode: the same bounce with a plain octagon in the device's kid colours instead of a logo.
int dvd_init_kid_octagon(SDL_Renderer *renderer, int screen_w, int screen_h);

void dvd_update(void);

void dvd_render(SDL_Renderer *renderer);

int dvd_active(void);

void dvd_stop(void);

void dvd_shutdown(void);
