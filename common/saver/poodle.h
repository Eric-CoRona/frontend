#pragma once

#include <SDL2/SDL.h>

// Kid mode screensaver: a black-and-white poodle asleep on a round bed, in pixel art. She
// breathes slowly, a drop of drool grows and shrinks, and Zs float up. Colours follow the
// kid palette (bed, sky, Zs).

int poodle_init(SDL_Renderer *renderer, int screen_w, int screen_h);

void poodle_update(void);

void poodle_render(SDL_Renderer *renderer);

int poodle_active(void);

void poodle_stop(void);

void poodle_shutdown(void);
