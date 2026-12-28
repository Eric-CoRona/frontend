// Kid mode game picker: a single-row carousel of the games on the SD card.
//
// Left/Right picks a game, A plays it, L2/R2 change brightness. Holding
// Select+Start+L1+R1 for 3 seconds leaves kid mode until the next reboot.
//
// When ROMS/Shows holds videos, a Shows tile ends the game list. It opens a second
// carousel of shows (folders of episodes) and movies (videos straight in Shows), and a
// show opens a third carousel of its episodes. B goes back one level.

#include "muxshare.h"
#include <ctype.h>
#include <common/config/kidmode.h>
#include <common/ui/kidfont.h>

#define KID_MAX_GAMES  512
#define KID_SCAN_DEPTH 3
#define KID_IDX_FILE   "/tmp/kid_idx"
#define KID_PARENT_MS  3000
#define KID_READY_MS   2500 // longest wait for the covers before the carousel shows
#define KID_GBA_CAT    "Nintendo Game Boy Advance"
#define KID_BAT_POLL_MS   5000
#define KID_VIEW_FILE     "/tmp/kid_view" // level, shows index, episode index, open show folder
#define KID_SHOWS_DIR     "Shows"
#define KID_SHOWS_CAT     "Shows"
#define KID_SHOWS_TILE    "/opt/muos/share/kid/shows.png"

enum kid_kind { KID_ITEM_GAME, KID_ITEM_SHOWS, KID_ITEM_SHOW, KID_ITEM_VIDEO };
enum kid_level { KID_LEVEL_HOME, KID_LEVEL_SHOWS, KID_LEVEL_EPISODES };


typedef struct {
    char path[PATH_MAX];
    char name[256];
    int kind;      // kid_kind
    int art_known; // cover looked up yet?
    char *art;     // cover file (NULL = no cover)
    int art_w;     // cover size at the middle tile's scale (0 = no cover)
    int art_h;
} kid_game;

static kid_game *games;
static int game_count;
static int current_game;
static int exit_status;

static int level;                  // kid_level on screen
static int shows_idx;              // where the Shows carousel was left
static int episode_idx;            // where the episode carousel was left
static char shows_dir[PATH_MAX];   // ROMS/Shows, if it holds any videos
static char show_open[PATH_MAX];   // show folder whose episodes are on screen

static uint32_t parent_hold_start;
static int parent_fired;

// Five covers: the middle one, a smaller one each side, and a smaller, dimmed one past those
// (cut off by the screen edge). The outer two only show with 5 or more games.
enum { slot_far_prev, slot_prev, slot_cur, slot_next, slot_far_next, slot_count };

static lv_obj_t *tile[slot_count];
static lv_obj_t *tile_img[slot_count];
static lv_obj_t *tile_lbl[slot_count];
static int tile_game[slot_count]; // game loaded into each tile object (-1 = none), so a slide reuses it

#define KID_SLIDE_MS 170
#define KID_HOLD_MS       300 // Left/Right held this long scrolls continuously
#define KID_CHAIN_MS      130 // slide time while scrolling continuously...
#define KID_CHAIN_FAST_MS 110 // ...and after KID_CHAIN_SPEEDUP slides in a row
#define KID_CHAIN_SPEEDUP 5
static int tile_y;
static int tile_x[slot_count];
static int slide_from_x[slot_count], slide_from_w[slot_count], slide_from_h[slot_count];
static int slide_from_opa[slot_count];
static int slide_running;
static int slide_var; // animation handle (address only)
static lv_obj_t *lbl_hint;
static lv_obj_t *btn_back;   // "B BACK", top right, in place of Shut Down inside Shows
static lv_obj_t *lbl_title;  // show or "SHOWS" name, top middle, inside Shows
static lv_obj_t *ico_title;  // little TV beside it

// Episode list: a plain vertical list, small screen grab, number and name per row.
#define EP_ROWS 5
static lv_obj_t *pnl_eps;
static lv_obj_t *ep_row[EP_ROWS];
static lv_obj_t *ep_img[EP_ROWS];
static lv_obj_t *ep_num[EP_ROWS];
static lv_obj_t *ep_name[EP_ROWS];
static lv_obj_t *ep_more; // down arrow under the list while more rows follow
static char ep_img_src[EP_ROWS][PATH_MAX];
static int ep_top;
static uint32_t ep_move_ms;
static int thumb_w, thumb_h;

static void update_hint(void);
static const char *hint_shown; // hint text on screen (reset when the screen is built)
static void slide_finish(void);
static int move_dir;      // direction of the last move
static int pending_dir;   // tapped during a slide: run next
static int chain_count;   // slides in a row while held
static lv_obj_t *lbl_count;
static lv_obj_t *lbl_empty;
static lv_obj_t *btn_power;
static lv_obj_t *lbl_power;
static lv_obj_t *pnl_confirm;
static lv_obj_t *btn_no;
static lv_obj_t *btn_yes;
static lv_obj_t *lbl_no;
static lv_obj_t *lbl_yes;
static lv_obj_t *arr_power;
static lv_obj_t *bat_icon;
static lv_obj_t *pnl_low;
static lv_obj_t *msg_panel;
static int confirm_yes;
static kid_low_warn low_warn;

static lv_obj_t *pnl_msg;
static lv_obj_t *lbl_msg;

static int power_focus;
static int confirm_open;
static int msg_open;
static uint32_t last_bright_ms;

static int has_ext(const char *name, const char *ext) {
    const char *dot = strrchr(name, '.');
    return dot && strcasecmp(dot + 1, ext) == 0;
}

static int is_gba_dir(const char *name) {
    return strcasestr(name, "gba") || strcasestr(name, "advance");
}

static int is_game_file(const char *name, const int in_gba_dir) {
    if (name[0] == '.') return 0;
    if (has_ext(name, "gba")) return 1;
    return in_gba_dir && (has_ext(name, "zip") || has_ext(name, "7z"));
}

// "Pokemon - Emerald Version (USA, Europe) [!].gba" -> "Pokemon - Emerald Version"
static void make_display_name(const char *file, char *out, const size_t out_size) {
    snprintf(out, out_size, "%s", file);

    char *dot = strrchr(out, '.');
    if (dot) *dot = '\0';

    char *cut = out;
    while ((cut = strpbrk(cut, "([")) != NULL) {
        if (cut > out) {
            *cut = '\0';
            break;
        }
        cut++;
    }

    size_t len = strlen(out);
    while (len > 0 && (out[len - 1] == ' ' || out[len - 1] == '_' || out[len - 1] == '-'))
        out[--len] = '\0';

    for (char *p = out; *p; p++)
        if (*p == '_') *p = ' ';

    if (!out[0]) snprintf(out, out_size, "%s", file);
}

static int game_known(const char *real) {
    for (int i = 0; i < game_count; i++)
        if (strcmp(games[i].path, real) == 0) return 1;
    return 0;
}

static int is_video_file(const char *name) {
    if (name[0] == '.') return 0;
    static const char *exts[] = {"mp4", "m4v", "mkv", "webm", "avi", "mov"};
    for (size_t i = 0; i < A_SIZE(exts); i++)
        if (has_ext(name, exts[i])) return 1;
    return 0;
}

// Any video in dir, or in folders up to depth levels below it?
static int has_videos(const char *dir, const int depth) {
    DIR *d = opendir(dir);
    if (!d) return 0;

    int found = 0;
    const struct dirent *ent;
    while (!found && (ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        char full[PATH_MAX];
        snprintf(full, sizeof(full), "%s/%s", dir, ent->d_name);
        if (dir_exist(full)) {
            if (depth > 0) found = has_videos(full, depth - 1);
        } else {
            found = is_video_file(ent->d_name);
        }
    }

    closedir(d);
    return found;
}

static kid_game *kid_add_item(const char *path, const char *name, const int kind) {
    if (game_count >= KID_MAX_GAMES) return NULL;
    kid_game *g = &games[game_count++];
    snprintf(g->path, sizeof(g->path), "%s", path);
    snprintf(g->name, sizeof(g->name), "%s", name);
    g->kind = kind;
    g->art_known = 0;
    free(g->art); // left from an earlier scan of another list
    g->art = NULL;
    g->art_w = g->art_h = 0;
    return g;
}

// Episodes of a show: its videos, and those in season folders one level down.
static void add_videos_from(const char *dir, const int depth) {
    DIR *d = opendir(dir);
    if (!d) return;

    const struct dirent *ent;
    while ((ent = readdir(d)) != NULL && game_count < KID_MAX_GAMES) {
        if (ent->d_name[0] == '.') continue;
        char full[PATH_MAX];
        snprintf(full, sizeof(full), "%s/%s", dir, ent->d_name);
        remove_double_slashes(full);

        if (dir_exist(full)) {
            if (depth > 0) add_videos_from(full, depth - 1);
            continue;
        }
        if (!is_video_file(ent->d_name)) continue;

        char name[256];
        make_display_name(ent->d_name, name, sizeof(name));
        kid_add_item(full, name, KID_ITEM_VIDEO);
    }

    closedir(d);
}

// Walks a folder (and up to KID_SCAN_DEPTH levels below it) for GBA games.
static void add_games_from(const char *dir, const int in_gba_dir, const int depth) {
    DIR *d = opendir(dir);
    if (!d) return;

    const struct dirent *ent;
    while ((ent = readdir(d)) != NULL && game_count < KID_MAX_GAMES) {
        if (ent->d_name[0] == '.') continue;

        char full[PATH_MAX];
        snprintf(full, sizeof(full), "%s/%s", dir, ent->d_name);
        remove_double_slashes(full);

        if (dir_exist(full)) {
            if (depth < KID_SCAN_DEPTH) add_games_from(full, in_gba_dir || is_gba_dir(ent->d_name), depth + 1);
            continue;
        }

        if (!is_game_file(ent->d_name, in_gba_dir)) continue;
        if (game_known(full)) continue;

        char name[256];
        make_display_name(ent->d_name, name, sizeof(name));
        kid_add_item(full, name, KID_ITEM_GAME);
    }

    closedir(d);
}

static int game_cmp(const void *a, const void *b) {
    return strcasecmp(((const kid_game *) a)->name, ((const kid_game *) b)->name);
}

// Episodes play in file name order ("S01E02" before "S01E10" needs zero-padded numbers).
static int path_cmp(const void *a, const void *b) {
    return strcasecmp(((const kid_game *) a)->path, ((const kid_game *) b)->path);
}

static void roms_roots(char roots[5][PATH_MAX]) {
    union_get_roms_root(roots[0], PATH_MAX);
    snprintf(roots[1], PATH_MAX, "/mnt/union/" MAIN_ROM_DIR);
    snprintf(roots[2], PATH_MAX, "/mnt/mmc/" MAIN_ROM_DIR);
    snprintf(roots[3], PATH_MAX, "/mnt/sdcard/" MAIN_ROM_DIR);
    snprintf(roots[4], PATH_MAX, "/mnt/usb/" MAIN_ROM_DIR);
}

// The first ROMS/Shows folder that holds a video (shows two levels deep at most).
static void find_shows_dir(void) {
    shows_dir[0] = '\0';
    char roots[5][PATH_MAX];
    roms_roots(roots);

    for (size_t i = 0; i < A_SIZE(roots); i++) {
        char dir[PATH_MAX];
        snprintf(dir, sizeof(dir), "%s/%s", roots[i], KID_SHOWS_DIR);
        remove_double_slashes(dir);
        if (!dir_exist(dir) || !has_videos(dir, 2)) continue;
        snprintf(shows_dir, sizeof(shows_dir), "%s", dir);
        LOG_INFO(mux_module, "Kid picker found shows in %s", shows_dir);
        return;
    }
}

// Shows carousel: one tile per show folder that holds videos, one per movie.
static void scan_shows(void) {
    game_count = 0;
    if (!games || !shows_dir[0]) return;

    DIR *d = opendir(shows_dir);
    if (!d) return;

    const struct dirent *ent;
    while ((ent = readdir(d)) != NULL && game_count < KID_MAX_GAMES) {
        if (ent->d_name[0] == '.') continue;
        char full[PATH_MAX];
        snprintf(full, sizeof(full), "%s/%s", shows_dir, ent->d_name);
        remove_double_slashes(full);

        if (dir_exist(full)) {
            if (has_videos(full, 1)) kid_add_item(full, ent->d_name, KID_ITEM_SHOW);
        } else if (is_video_file(ent->d_name)) {
            char name[256];
            make_display_name(ent->d_name, name, sizeof(name));
            kid_add_item(full, name, KID_ITEM_VIDEO);
        }
    }

    closedir(d);
    qsort(games, (size_t) game_count, sizeof(kid_game), game_cmp);
}

static void scan_episodes(void) {
    game_count = 0;
    if (!games || !show_open[0]) return;
    add_videos_from(show_open, 1);
    qsort(games, (size_t) game_count, sizeof(kid_game), path_cmp);
}

// Games come from the folder named on the first line of the kid mode flag file,
// or else from GBA games anywhere under the ROMS folder. Only the first ROMS
// folder that exists is used, so union mounts don't list a game twice.
static void scan_games(void) {
    if (!games) games = calloc(KID_MAX_GAMES, sizeof(kid_game));
    game_count = 0;
    if (!games) return;

    char *custom = read_line_char_from(KID_MODE_FLAG, 1);
    if (custom && custom[0] && dir_exist(custom)) {
        add_games_from(custom, 1, 0);
    } else {
        char roots[5][PATH_MAX];
        roms_roots(roots);

        for (size_t i = 0; i < A_SIZE(roots); i++) {
            if (!dir_exist(roots[i])) continue;
            add_games_from(roots[i], 0, 0);
            LOG_INFO(mux_module, "Kid picker scanned %s: %d games", roots[i], game_count);
            if (game_count > 0) break;
        }

        // Nothing in GBA-named folders: accept zipped games in any folder too.
        for (size_t i = 0; i < A_SIZE(roots) && game_count == 0; i++) {
            if (dir_exist(roots[i])) add_games_from(roots[i], 1, 0);
        }
    }
    free(custom);

    qsort(games, (size_t) game_count, sizeof(kid_game), game_cmp);

    // Shows come last, so the tile sits between the last game and the first.
    find_shows_dir();
    if (shows_dir[0]) kid_add_item(shows_dir, "SHOWS", KID_ITEM_SHOWS);
}

static int box_art_path(const kid_game *g, char *out, const size_t out_size) {
    if (g->kind == KID_ITEM_SHOWS) {
        snprintf(out, out_size, "%s", KID_SHOWS_TILE);
        return file_exist(out);
    }
    if (g->kind == KID_ITEM_SHOW || g->kind == KID_ITEM_VIDEO) {
        // Show folders and videos: catalogue/Shows/box/<folder or file name>.png
        char *base = g->kind == KID_ITEM_SHOW ? strdup(get_file_name(g->path)) : strip_ext(get_file_name(g->path));
        snprintf(out, out_size, "%s/%s/box/%s.png", INFO_CAT_PATH, KID_SHOWS_CAT, base ? base : "");
        free(base);
        return file_exist(out);
    }

    char catalogue[MAX_BUFFER_SIZE] = {0};
    get_catalogue_name_for_content(g->path, catalogue, sizeof(catalogue));

    char *base = strip_ext(get_file_name(g->path));
    const char *cats[] = {catalogue, KID_GBA_CAT};

    int found = 0;
    for (size_t i = 0; i < A_SIZE(cats) && !found; i++) {
        if (!cats[i][0]) continue;
        snprintf(out, out_size, "%s/%s/box/%s.png", INFO_CAT_PATH, cats[i], base);
        found = file_exist(out);
    }

    free(base);
    return found;
}

static int wrap_index(const int i) {
    if (game_count <= 0) return 0;
    return ((i % game_count) + game_count) % game_count;
}

static void stack_tiles(void);
static int tile_w[slot_count];
static int tile_h[slot_count];

// Covers are always loaded at the middle tile's size; side tiles show them zoomed down,
// so a tile can slide between positions without reloading its picture.
#define KID_BORDER_CUR  5
#define KID_BORDER_SIDE 3

static int tgt_w[slot_count]; // where each tile is heading: its own cover's shape
static int tgt_h[slot_count];

// Width and height of a PNG, from its header (box art is PNG).
static int png_size(const char *path, int *w, int *h) {
    unsigned char hdr[24];
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    const size_t n = fread(hdr, 1, sizeof(hdr), f);
    fclose(f);
    if (n != sizeof(hdr) || memcmp(hdr + 1, "PNG", 3) != 0 || memcmp(hdr + 12, "IHDR", 4) != 0) return 0;
    *w = (int) ((uint32_t) hdr[16] << 24 | (uint32_t) hdr[17] << 16 | (uint32_t) hdr[18] << 8 | hdr[19]);
    *h = (int) ((uint32_t) hdr[20] << 24 | (uint32_t) hdr[21] << 16 | (uint32_t) hdr[22] << 8 | hdr[23]);
    return *w > 0 && *h > 0 && *w <= 8192 && *h <= 8192;
}

// Largest cover size inside the middle tile, keeping its shape (same maths as update_image).
static void cover_fit(const int iw, const int ih, int *aw, int *ah) {
    const float wr = (float) (tile_w[slot_cur] - 2 * KID_BORDER_CUR) / (float) iw;
    const float hr = (float) (tile_h[slot_cur] - 2 * KID_BORDER_CUR) / (float) ih;
    const float zr = wr < hr ? wr : hr;
    *aw = (int) ((float) iw * zr);
    *ah = (int) ((float) ih * zr);
}

// Other tiles are the middle tile shrunk by this factor (x1000).
static int slot_k(const int slot) {
    const int kw = tile_w[slot] * 1000 / tile_w[slot_cur];
    const int kh = tile_h[slot] * 1000 / tile_h[slot_cur];
    return kw < kh ? kw : kh;
}

// Distance from the middle: 0, 1 (beside it) or 2 (outer, dimmed).
static int slot_dist(const int slot) {
    return slot > slot_cur ? slot - slot_cur : slot_cur - slot;
}

// Outer covers are dimmed with plain opacity on the dark background: cheap to draw,
// and no edge fade over moving covers.
static int slot_opa(const int slot) {
    static const int opa[] = {LV_OPA_COVER, LV_OPA_COVER, LV_OPA_50};
    return opa[slot_dist(slot)];
}

// The middle-tile width for whatever game a tile shows (cover + outline, or the plain box).
static int cur_width_for(const int game) {
    if (game >= 0 && game < game_count && games[game].art_w > 0) return games[game].art_w + 2 * KID_BORDER_CUR;
    return tile_w[slot_cur];
}

static int tile_zoom(const int slot, const int w) {
    const int zoom = LV_IMG_ZOOM_NONE * w / cur_width_for(tile_game[slot]);
    return zoom > 0 ? zoom : 1;
}

static void place_tile(const int slot, const int x, const int w, const int h) {
    lv_obj_set_size(tile[slot], w, h);
    lv_obj_align(tile[slot], LV_ALIGN_CENTER, x, tile_y);
    lv_img_set_zoom(tile_img[slot], (uint16_t) tile_zoom(slot, w));
}

// Loading a cover resets its zoom to 100%; put the side tiles' zoom back once it lands.
// The timer only runs for about a second after a cover change, then pauses (saves battery).
#define ZOOM_FIX_MS    30
#define ZOOM_FIX_TICKS 34

static lv_timer_t *zoom_timer = NULL;
static int zoom_fix_left = 0;

static void zoom_fix_arm(void) {
    zoom_fix_left = ZOOM_FIX_TICKS;
    if (zoom_timer) lv_timer_resume(zoom_timer);
}

static void zoom_fix_now(void) {
    for (int i = 0; i < slot_count; i++) {
        const int zoom = tile_zoom(i, lv_obj_get_width(tile[i]));
        if (lv_img_get_zoom(tile_img[i]) != zoom) lv_img_set_zoom(tile_img[i], (uint16_t) zoom);
    }
}

static void zoom_fix_task(lv_timer_t *timer) {
    if (slide_running) return;
    zoom_fix_now();
    if (--zoom_fix_left <= 0) lv_timer_pause(timer);
}

// Frame size for a slot: snug around the cover (outline included), or the standard box.
static void slot_target(const int slot, const int game) {
    const kid_game *g = &games[game];
    if (g->art_w <= 0) {
        tgt_w[slot] = tile_w[slot];
        tgt_h[slot] = tile_h[slot];
    } else if (slot == slot_cur) {
        tgt_w[slot] = g->art_w + 2 * KID_BORDER_CUR;
        tgt_h[slot] = g->art_h + 2 * KID_BORDER_CUR;
    } else {
        const int k = slot_k(slot);
        tgt_w[slot] = g->art_w * k / 1000 + 2 * KID_BORDER_SIDE;
        tgt_h[slot] = g->art_h * k / 1000 + 2 * KID_BORDER_SIDE;
    }
}

// Finds a game's cover and its size, once: the card can be slow, and every move asks again.
static void find_art(kid_game *g) {
    if (g->art_known) return;
    g->art_known = 1;

    char art[PATH_MAX];
    if (!box_art_path(g, art, sizeof(art))) return;
    g->art = strdup(art);

    int iw = 0, ih = 0;
    if (g->art && png_size(art, &iw, &ih)) cover_fit(iw, ih, &g->art_w, &g->art_h);
}

// Looks up the covers a few moves either way of the current game before they are needed.
#define KID_ART_AHEAD 6
static void find_art_nearby(void) {
    for (int i = -KID_ART_AHEAD; i <= KID_ART_AHEAD && game_count > 0; i++)
        find_art(&games[wrap_index(current_game + i)]);
}

static void fill_tile(const int slot, const int index) {
    const int dist = slot_dist(slot);
    const int visible = game_count > 0 &&
                        (dist == 0 || (dist == 1 && (game_count > 2 || (game_count == 2 && slot == slot_next))) ||
                         (dist == 2 && game_count >= 5));
    if (!visible) {
        lv_obj_add_flag(tile[slot], LV_OBJ_FLAG_HIDDEN);
        return;
    }
    lv_obj_clear_flag(tile[slot], LV_OBJ_FLAG_HIDDEN);

    // Name tile text: same size everywhere, green in the middle.
    const int cur = slot == slot_cur;
    lv_obj_set_style_text_font(tile_lbl[slot], kid_font(2), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_line_space(tile_lbl[slot], 4, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_color(tile_lbl[slot], lv_color_hex(cur ? KID_COL_GREEN : KID_COL_BLUE), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_width(tile_lbl[slot], tile_w[slot] - 24);

    kid_game *g = &games[index];
    find_art(g);
    slot_target(slot, index);

    if (tile_game[slot] == index) return;
    tile_game[slot] = index;

    if (g->art) {
        lv_obj_add_flag(tile_lbl[slot], LV_OBJ_FLAG_HIDDEN);
        lv_obj_clear_flag(tile_img[slot], LV_OBJ_FLAG_HIDDEN);

        const struct image_settings settings = {
            g->art, LV_ALIGN_CENTER, (int16_t) (tile_w[slot_cur] - 2 * KID_BORDER_CUR),
            (int16_t) (tile_h[slot_cur] - 2 * KID_BORDER_CUR), 0, 0, 0, 0
        };
        update_image(tile_img[slot], settings);
        zoom_fix_arm();
    } else {
        clear_image(tile_img[slot]);
        lv_obj_add_flag(tile_img[slot], LV_OBJ_FLAG_HIDDEN);
        lv_obj_clear_flag(tile_lbl[slot], LV_OBJ_FLAG_HIDDEN);
        lv_label_set_text(tile_lbl[slot], g->name);
    }
}


static void refresh_episodes(void);

static void refresh_carousel(void) {
    update_hint();
    if (level == KID_LEVEL_EPISODES) {
        for (int s = 0; s < slot_count; s++)
            lv_obj_add_flag(tile[s], LV_OBJ_FLAG_HIDDEN);
        refresh_episodes();
        return;
    }

    if (game_count <= 0) {
        for (int s = 0; s < slot_count; s++)
            lv_obj_add_flag(tile[s], LV_OBJ_FLAG_HIDDEN);
        lv_obj_add_flag(lbl_count, LV_OBJ_FLAG_HIDDEN);
        lv_obj_clear_flag(lbl_empty, LV_OBJ_FLAG_HIDDEN);
        return;
    }

    // Middle first, so its cover is also the first to load.
    static const int fill_order[] = {slot_cur, slot_prev, slot_next, slot_far_prev, slot_far_next};
    for (size_t i = 0; i < A_SIZE(fill_order); i++)
        fill_tile(fill_order[i], wrap_index(current_game + fill_order[i] - slot_cur));

    // Outside a slide, put each frame straight at its cover's shape.
    if (!slide_running) {
        for (int i = 0; i < slot_count; i++) {
            place_tile(i, tile_x[i], tgt_w[i], tgt_h[i]);
            lv_obj_set_style_opa(tile[i], (lv_opa_t) slot_opa(i), MU_OBJ_MAIN_DEFAULT);
        }
    }

    char count[32];
    snprintf(count, sizeof(count), "%d / %d", current_game + 1, game_count);
    lv_label_set_text(lbl_count, count);
}

static lv_obj_t *make_label(lv_obj_t *parent, const int scale, const uint32_t colour) {
    lv_obj_t *l = lv_label_create(parent);
    lv_obj_set_style_text_font(l, kid_font(scale), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_color(l, lv_color_hex(colour), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_align(l, LV_TEXT_ALIGN_CENTER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_line_space(l, scale * 2, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_width(l, 0, MU_OBJ_MAIN_DEFAULT);
    return l;
}

// Square panel with a pixel outline, like the box around the boot logo.
static lv_obj_t *make_panel(lv_obj_t *parent, const int w, const int h) {
    lv_obj_t *t = lv_obj_create(parent);
    lv_obj_remove_style_all(t);
    lv_obj_set_size(t, w, h);
    lv_obj_clear_flag(t, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_style_radius(t, 0, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_color(t, lv_color_hex(KID_COL_PANEL), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_opa(t, LV_OPA_80, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_color(t, lv_color_hex(KID_COL_SEA), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_width(t, 3, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_color(t, lv_color_hex(KID_COL_SHADOW), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_ofs_x(t, 4, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_ofs_y(t, 4, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_spread(t, 0, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_width(t, 0, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_shadow_opa(t, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    return t;
}

static void set_panel_focus(lv_obj_t *panel, const int focus) {
    lv_obj_set_style_border_color(panel, lv_color_hex(focus ? KID_COL_GREEN : KID_COL_SEA), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_width(panel, focus ? 5 : 3, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_opa(panel, focus ? LV_OPA_COVER : LV_OPA_70, MU_OBJ_MAIN_DEFAULT);
}

static void build_ui(void) {
    kid_style_background(ui_screen);
    if (ui_img_wall) lv_obj_add_flag(ui_img_wall, LV_OBJ_FLAG_HIDDEN);
    if (ui_pnl_content) lv_obj_add_flag(ui_pnl_content, LV_OBJ_FLAG_HIDDEN);
    if (ui_pnl_header) lv_obj_add_flag(ui_pnl_header, LV_OBJ_FLAG_HIDDEN);
    if (ui_pnl_footer) lv_obj_add_flag(ui_pnl_footer, LV_OBJ_FLAG_HIDDEN);

    const int sw = device.mux.width;
    const int sh = device.mux.height;

    // Shut Down button, top right. Up selects it, A asks to confirm.
    // A small pixel up-arrow shows it is reached with Up.
    btn_power = make_panel(ui_screen, 9 * 6 * 2 + 28 + 22, 7 * 2 + 22);
    lv_obj_align(btn_power, LV_ALIGN_TOP_RIGHT, -sw * 4 / 100, sh * 4 / 100);
    arr_power = lv_obj_create(btn_power);
    lv_obj_remove_style_all(arr_power);
    lv_obj_clear_flag(arr_power, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_size(arr_power, 8, 8);
    lv_obj_align(arr_power, LV_ALIGN_LEFT_MID, 8, 0);
    for (int r = 0; r < 4; r++) {
        lv_obj_t *row = lv_obj_create(arr_power);
        lv_obj_remove_style_all(row);
        lv_obj_set_pos(row, 3 - r, r * 2);
        lv_obj_set_size(row, 2 + r * 2, 2);
        lv_obj_set_style_bg_opa(row, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    }
    lbl_power = make_label(btn_power, 2, KID_COL_BLUE);
    lv_label_set_text(lbl_power, "SHUT DOWN");
    lv_obj_align(lbl_power, LV_ALIGN_LEFT_MID, 24, 0);

    // Battery level, top left, level with the Shut Down button.
    bat_icon = kid_battery_create(ui_screen, 1);
    lv_obj_align(bat_icon, LV_ALIGN_TOP_LEFT, sw * 4 / 100, sh * 4 / 100 + 2);
    kid_battery_set(bat_icon, kid_battery_percent(), kid_battery_charging());

    // Inside Shows: "B BACK" where Shut Down was, and the TV and the title top middle.
    btn_back = make_panel(ui_screen, 4 * 6 * 2 + 46, 7 * 2 + 22);
    lv_obj_align(btn_back, LV_ALIGN_TOP_RIGHT, -sw * 4 / 100, sh * 4 / 100);
    lv_obj_t *lbl_back = make_label(btn_back, 2, KID_COL_BLUE);
    lv_label_set_recolor(lbl_back, true);
    kid_label_set_hint(lbl_back, "#78E650 B# BACK");
    lv_obj_center(lbl_back);
    lv_obj_add_flag(btn_back, LV_OBJ_FLAG_HIDDEN);

    ico_title = lv_obj_create(ui_screen);
    lv_obj_remove_style_all(ico_title);
    lv_obj_clear_flag(ico_title, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_size(ico_title, 32, 22);
    lv_obj_set_style_bg_color(ico_title, lv_color_hex(KID_COL_WHITE), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_opa(ico_title, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_t *tv_screen = lv_obj_create(ico_title);
    lv_obj_remove_style_all(tv_screen);
    lv_obj_set_pos(tv_screen, 2, 2);
    lv_obj_set_size(tv_screen, 28, 18);
    lv_obj_set_style_bg_color(tv_screen, lv_color_hex(KID_COL_PANEL), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_opa(tv_screen, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    for (int r = 0; r < 5; r++) { // play triangle, pointing right
        lv_obj_t *row = lv_obj_create(tv_screen);
        lv_obj_remove_style_all(row);
        lv_obj_set_pos(row, 10, 4 + r * 2);
        lv_obj_set_size(row, 2 + (r < 3 ? r : 4 - r) * 3, 2);
        lv_obj_set_style_bg_color(row, lv_color_hex(KID_COL_GREEN), MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_bg_opa(row, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    }
    lbl_title = make_label(ui_screen, 2, KID_COL_WHITE);
    lv_label_set_long_mode(lbl_title, LV_LABEL_LONG_DOT);
    lv_obj_set_style_max_width(lbl_title, sw * 50 / 100, MU_OBJ_MAIN_DEFAULT);
    lv_obj_add_flag(ico_title, LV_OBJ_FLAG_HIDDEN);
    lv_obj_add_flag(lbl_title, LV_OBJ_FLAG_HIDDEN);

    // No game name under the covers (the box art says it), so the middle cover fills the
    // space between the top buttons and the button hint. Games without a cover still show
    // their name inside the tile.
    tile_w[slot_cur] = sw * 486 / 1000;
    tile_h[slot_cur] = sh * 729 / 1000;
    tile_w[slot_prev] = tile_w[slot_next] = sw * 217 / 1000;
    tile_h[slot_prev] = tile_h[slot_next] = sh * 325 / 1000;
    tile_w[slot_far_prev] = tile_w[slot_far_next] = tile_w[slot_prev] * 2 / 3;
    tile_h[slot_far_prev] = tile_h[slot_far_next] = tile_h[slot_prev] * 2 / 3;

    const int y = sh * 25 / 1000;
    tile_y = y;
    // Side covers tuck slightly behind the middle one, outer ones behind those.
    tile_x[slot_far_prev] = -sw * 489 / 1000;
    tile_x[slot_prev] = -sw * 35 / 100;
    tile_x[slot_cur] = 0;
    tile_x[slot_next] = sw * 35 / 100;
    tile_x[slot_far_next] = sw * 489 / 1000;

    for (int s = 0; s < slot_count; s++) {
        tile_game[s] = -1;
        tile[s] = make_panel(ui_screen, tile_w[s], tile_h[s]);
        lv_obj_align(tile[s], LV_ALIGN_CENTER, tile_x[s], y);
        lv_obj_set_style_clip_corner(tile[s], true, MU_OBJ_MAIN_DEFAULT);

        // Sized to the picture itself: a larger image object makes LVGL tile (repeat) the cover.
        tile_img[s] = lv_img_create(tile[s]);
        lv_img_set_src(tile_img[s], &ui_img_blank);
        lv_obj_set_size(tile_img[s], LV_SIZE_CONTENT, LV_SIZE_CONTENT);
        lv_obj_center(tile_img[s]);

        tile_lbl[s] = make_label(tile[s], s == slot_cur ? 3 : 2, s == slot_cur ? KID_COL_GREEN : KID_COL_BLUE);
        lv_obj_set_width(tile_lbl[s], tile_w[s] - 24);
        lv_label_set_long_mode(tile_lbl[s], LV_LABEL_LONG_WRAP);
        lv_obj_center(tile_lbl[s]);

        tgt_w[s] = tile_w[s];
        tgt_h[s] = tile_h[s];
        place_tile(s, tile_x[s], tile_w[s], tile_h[s]);
    }
    stack_tiles();

    // The "2 / 5" counter is kept for the empty-state logic but not shown.
    lbl_count = make_label(ui_screen, 2, KID_COL_SEA);
    lv_obj_add_flag(lbl_count, LV_OBJ_FLAG_HIDDEN);

    // Button hint along the bottom.
    lbl_hint = make_label(ui_screen, 2, KID_COL_BLUE);
    lv_label_set_recolor(lbl_hint, true);
    kid_label_set_hint(lbl_hint, "#78E650 < >#  PICK      #78E650 A#  PLAY");
    hint_shown = NULL;
    lv_obj_align(lbl_hint, LV_ALIGN_BOTTOM_MID, 0, -sh * 4 / 100);

    lbl_empty = make_label(ui_screen, 4, KID_COL_GREEN);
    lv_obj_set_width(lbl_empty, sw - 60);
    lv_label_set_long_mode(lbl_empty, LV_LABEL_LONG_WRAP);
    lv_label_set_text(lbl_empty, "NO GAMES YET!\n\nASK DAD TO\nADD SOME");
    lv_obj_center(lbl_empty);
    lv_obj_add_flag(lbl_empty, LV_OBJ_FLAG_HIDDEN);

    pnl_confirm = make_panel(ui_screen, sw * 66 / 100, sh * 46 / 100);
    lv_obj_set_style_bg_opa(pnl_confirm, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_color(pnl_confirm, lv_color_hex(KID_COL_GREEN), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_width(pnl_confirm, 5, MU_OBJ_MAIN_DEFAULT);
    lv_obj_center(pnl_confirm);

    lv_obj_t *lbl_confirm = make_label(pnl_confirm, 4, KID_COL_GREEN);
    lv_label_set_text(lbl_confirm, "SHUT DOWN?");
    lv_obj_align(lbl_confirm, LV_ALIGN_TOP_MID, 0, sh * 5 / 100);

    // NO is on the left and selected first, so a quick A A does not turn it off.
    btn_no = make_panel(pnl_confirm, 130, 52);
    lv_obj_set_style_shadow_opa(btn_no, LV_OPA_TRANSP, MU_OBJ_MAIN_DEFAULT);
    lv_obj_align(btn_no, LV_ALIGN_CENTER, -90, sh * 2 / 100);
    lbl_no = make_label(btn_no, 3, KID_COL_BLUE);
    lv_label_set_text(lbl_no, "NO");
    lv_obj_center(lbl_no);

    btn_yes = make_panel(pnl_confirm, 130, 52);
    lv_obj_set_style_shadow_opa(btn_yes, LV_OPA_TRANSP, MU_OBJ_MAIN_DEFAULT);
    lv_obj_align(btn_yes, LV_ALIGN_CENTER, 90, sh * 2 / 100);
    lbl_yes = make_label(btn_yes, 3, KID_COL_BLUE);
    lv_label_set_text(lbl_yes, "YES");
    lv_obj_center(lbl_yes);

    lv_obj_t *lbl_choice = make_label(pnl_confirm, 2, KID_COL_BLUE);
    lv_label_set_recolor(lbl_choice, true);
    kid_label_set_hint(lbl_choice, "#78E650 < ># PICK    #78E650 A# OK");
    lv_obj_align(lbl_choice, LV_ALIGN_BOTTOM_MID, 0, -sh * 4 / 100);
    lv_obj_add_flag(pnl_confirm, LV_OBJ_FLAG_HIDDEN);

    // Message box in the same style, for "this game isn't set up" (any button closes it).
    pnl_msg = make_panel(ui_screen, sw * 76 / 100, sh * 42 / 100);
    lv_obj_set_style_bg_opa(pnl_msg, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_color(pnl_msg, lv_color_hex(KID_COL_GREEN), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_width(pnl_msg, 5, MU_OBJ_MAIN_DEFAULT);
    lv_obj_center(pnl_msg);

    lbl_msg = make_label(pnl_msg, 3, KID_COL_GREEN);
    lv_obj_set_width(lbl_msg, sw * 68 / 100);
    lv_label_set_long_mode(lbl_msg, LV_LABEL_LONG_WRAP);
    lv_obj_align(lbl_msg, LV_ALIGN_CENTER, 0, -sh * 4 / 100);

    lv_obj_t *lbl_ok = make_label(pnl_msg, 3, KID_COL_BLUE);
    lv_label_set_recolor(lbl_ok, true);
    kid_label_set_hint(lbl_ok, "#78E650 A#  OK");
    lv_obj_align(lbl_ok, LV_ALIGN_BOTTOM_MID, 0, -sh * 4 / 100);
    lv_obj_add_flag(pnl_msg, LV_OBJ_FLAG_HIDDEN);

    // Low battery box: orange edge, battery picture, A closes it.
    pnl_low = make_panel(ui_screen, sw * 66 / 100, sh * 46 / 100);
    lv_obj_set_style_bg_opa(pnl_low, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_color(pnl_low, lv_color_hex(KID_COL_LOW), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_border_width(pnl_low, 5, MU_OBJ_MAIN_DEFAULT);
    lv_obj_center(pnl_low);

    lv_obj_t *low_bat = kid_battery_create(pnl_low, 1);
    lv_obj_align(low_bat, LV_ALIGN_TOP_MID, 14, sh * 4 / 100);
    kid_battery_set(low_bat, 5, 0);

    lv_obj_t *lbl_low = make_label(pnl_low, 4, KID_COL_LOW);
    lv_label_set_text(lbl_low, "BATTERY LOW!");
    lv_obj_align(lbl_low, LV_ALIGN_CENTER, 0, -sh * 2 / 100);

    lv_obj_t *lbl_charge = make_label(pnl_low, 3, KID_COL_BLUE);
    lv_label_set_text(lbl_charge, "PLEASE CHARGE");
    lv_obj_align(lbl_charge, LV_ALIGN_CENTER, 0, sh * 7 / 100);

    lv_obj_t *lbl_low_ok = make_label(pnl_low, 2, KID_COL_BLUE);
    lv_label_set_recolor(lbl_low_ok, true);
    kid_label_set_hint(lbl_low_ok, "#78E650 A# OK");
    lv_obj_align(lbl_low_ok, LV_ALIGN_BOTTOM_MID, 0, -sh * 4 / 100);
    lv_obj_add_flag(pnl_low, LV_OBJ_FLAG_HIDDEN);

    // Episode list, between the top buttons and the button hint.
    const int ex = sw * 8 / 100, ew = sw - 2 * ex, rh = sh * 125 / 1000, gap = sh * 12 / 1000;
    thumb_h = rh - 12;
    thumb_w = thumb_h * 16 / 9;
    pnl_eps = lv_obj_create(ui_screen);
    lv_obj_remove_style_all(pnl_eps);
    lv_obj_clear_flag(pnl_eps, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_size(pnl_eps, sw, sh);
    lv_obj_center(pnl_eps);
    for (int r = 0; r < EP_ROWS; r++) {
        ep_row[r] = make_panel(pnl_eps, ew, rh);
        lv_obj_set_style_bg_opa(ep_row[r], LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_border_width(ep_row[r], 2, MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_clip_corner(ep_row[r], true, MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_pos(ep_row[r], ex, sh * 167 / 1000 + r * (rh + gap));

        ep_img[r] = lv_img_create(ep_row[r]);
        lv_img_set_src(ep_img[r], &ui_img_blank);
        lv_obj_set_size(ep_img[r], LV_SIZE_CONTENT, LV_SIZE_CONTENT);
        lv_obj_align(ep_img[r], LV_ALIGN_LEFT_MID, 8, 0);
        lv_obj_set_style_translate_x(ep_img[r], 0, MU_OBJ_MAIN_DEFAULT);

        ep_num[r] = make_label(ep_row[r], 3, KID_COL_BLUE);
        lv_obj_set_width(ep_num[r], 3 * 6 * 3);
        lv_obj_align(ep_num[r], LV_ALIGN_LEFT_MID, 8 + thumb_w + 12, 0);

        ep_name[r] = make_label(ep_row[r], 2, KID_COL_BLUE);
        lv_obj_set_style_text_align(ep_name[r], LV_TEXT_ALIGN_LEFT, MU_OBJ_MAIN_DEFAULT);
        lv_label_set_long_mode(ep_name[r], LV_LABEL_LONG_DOT);
        lv_obj_set_width(ep_name[r], ew - (8 + thumb_w + 12 + 3 * 6 * 3 + 16) - 12);
        lv_obj_align(ep_name[r], LV_ALIGN_LEFT_MID, 8 + thumb_w + 12 + 3 * 6 * 3 + 16, 0);
    }
    ep_more = lv_obj_create(pnl_eps);
    lv_obj_remove_style_all(ep_more);
    lv_obj_clear_flag(ep_more, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_size(ep_more, 16, 8);
    lv_obj_set_pos(ep_more, sw / 2 - 8, sh * 167 / 1000 + EP_ROWS * (rh + gap) + 2);
    for (int r = 0; r < 4; r++) { // pointing down
        lv_obj_t *row = lv_obj_create(ep_more);
        lv_obj_remove_style_all(row);
        lv_obj_set_pos(row, 2 * r, 2 * r);
        lv_obj_set_size(row, 16 - 4 * r, 2);
        lv_obj_set_style_bg_color(row, lv_color_hex(KID_COL_SEA), MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_bg_opa(row, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    }
    lv_obj_add_flag(pnl_eps, LV_OBJ_FLAG_HIDDEN);
    ep_top = 0;
    for (int r = 0; r < EP_ROWS; r++) ep_img_src[r][0] = '\0';

    kid_style_progress_bars();
}

static void open_panel(lv_obj_t *panel) {
    if (msg_open && msg_panel && msg_panel != panel) lv_obj_add_flag(msg_panel, LV_OBJ_FLAG_HIDDEN);
    msg_open = 1;
    msg_panel = panel;
    lv_obj_clear_flag(panel, LV_OBJ_FLAG_HIDDEN);
    lv_obj_move_foreground(panel);
}

static void show_msg(const char *text) {
    lv_label_set_text(lbl_msg, text);
    open_panel(pnl_msg);
}

static int close_msg(void) {
    if (!msg_open) return 0;
    msg_open = 0;
    if (msg_panel) lv_obj_add_flag(msg_panel, LV_OBJ_FLAG_HIDDEN);
    msg_panel = NULL;
    play_sound(snd_back);
    return 1;
}

static void refresh_focus(void) {
    set_panel_focus(btn_power, power_focus);
    lv_obj_set_style_text_color(lbl_power, lv_color_hex(power_focus ? KID_COL_GREEN : KID_COL_BLUE), MU_OBJ_MAIN_DEFAULT);
    for (uint32_t i = 0; i < lv_obj_get_child_cnt(arr_power); i++) {
        lv_obj_set_style_bg_color(
            lv_obj_get_child(arr_power, (int32_t) i), lv_color_hex(power_focus ? KID_COL_GREEN : KID_COL_BLUE),
            MU_OBJ_MAIN_DEFAULT
        );
    }

    for (int s = 0; s < slot_count; s++)
        if (s != slot_cur) set_panel_focus(tile[s], 0);
    if (game_count > 0) set_panel_focus(tile[slot_cur], !power_focus);
}

static void refresh_confirm(void) {
    set_panel_focus(btn_no, !confirm_yes);
    set_panel_focus(btn_yes, confirm_yes);
    lv_obj_set_style_bg_opa(btn_no, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_bg_opa(btn_yes, LV_OPA_COVER, MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_color(lbl_no, lv_color_hex(confirm_yes ? KID_COL_BLUE : KID_COL_GREEN), MU_OBJ_MAIN_DEFAULT);
    lv_obj_set_style_text_color(lbl_yes, lv_color_hex(confirm_yes ? KID_COL_GREEN : KID_COL_BLUE), MU_OBJ_MAIN_DEFAULT);
}

static void show_confirm(const int show) {
    confirm_open = show;
    if (show) {
        confirm_yes = 0;
        refresh_confirm();
        lv_obj_clear_flag(pnl_confirm, LV_OBJ_FLAG_HIDDEN);
        lv_obj_move_foreground(pnl_confirm);
    } else {
        lv_obj_add_flag(pnl_confirm, LV_OBJ_FLAG_HIDDEN);
    }
}

// ---- Shows: levels, episode list --------------------------------------------------------

static const char *skip_seps(const char *p) {
    while (*p == ' ' || *p == '-' || *p == '_' || *p == '.')
        p++;
    return p;
}

// The list shows its own number, so the name drops the show name and the episode code:
// "Bluey - S01E03 - Hotel" in the Bluey folder reads "Hotel". With no title left, the
// code stays ("S01E03").
static const char *episode_label(const kid_game *g) {
    const char *show = get_file_name(show_open);
    const size_t n = strlen(show);
    const char *name = g->name;
    if (n && strncasecmp(name, show, n) == 0 && name[n]) name = skip_seps(name + n);

    const char *p = name;
    if ((p[0] == 'S' || p[0] == 's') && isdigit((unsigned char) p[1])) {
        p++;
        while (isdigit((unsigned char) *p))
            p++;
        if (*p == 'E' || *p == 'e') {
            p++;
            if (isdigit((unsigned char) *p)) {
                while (isdigit((unsigned char) *p))
                    p++;
                const char *title = skip_seps(p);
                if (*title) return title;
            }
        }
    }
    return *name ? name : g->name;
}

static void refresh_episodes(void) {
    if (current_game < ep_top) ep_top = current_game;
    if (current_game >= ep_top + EP_ROWS) ep_top = current_game - EP_ROWS + 1;
    if (ep_top < 0) ep_top = 0;

    for (int r = 0; r < EP_ROWS; r++) {
        const int i = ep_top + r;
        if (i >= game_count) {
            lv_obj_add_flag(ep_row[r], LV_OBJ_FLAG_HIDDEN);
            continue;
        }
        lv_obj_clear_flag(ep_row[r], LV_OBJ_FLAG_HIDDEN);

        const int on = i == current_game;
        set_panel_focus(ep_row[r], on);
        lv_obj_set_style_border_width(ep_row[r], on ? 4 : 2, MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_shadow_opa(ep_row[r], on ? LV_OPA_COVER : LV_OPA_TRANSP, MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_text_color(ep_num[r], lv_color_hex(on ? KID_COL_GREEN : KID_COL_BLUE), MU_OBJ_MAIN_DEFAULT);
        lv_obj_set_style_text_color(ep_name[r], lv_color_hex(on ? KID_COL_WHITE : KID_COL_BLUE), MU_OBJ_MAIN_DEFAULT);

        char num[8];
        snprintf(num, sizeof(num), "%d", i + 1);
        lv_label_set_text(ep_num[r], num);
        lv_label_set_text(ep_name[r], episode_label(&games[i]));

        // Small ready-made thumbnail (catalogue/Shows/preview), else the full-size cover.
        char art[PATH_MAX];
        char *base = strip_ext(get_file_name(games[i].path));
        snprintf(art, sizeof(art), "%s/%s/preview/%s.png", INFO_CAT_PATH, KID_SHOWS_CAT, base ? base : "");
        free(base);
        if (!file_exist(art) && !box_art_path(&games[i], art, sizeof(art))) art[0] = '\0';
        if (strcmp(art, ep_img_src[r]) == 0) continue;
        snprintf(ep_img_src[r], sizeof(ep_img_src[r]), "%s", art);
        if (art[0]) {
            const struct image_settings settings = {
                art, LV_ALIGN_LEFT_MID, (int16_t) thumb_w, (int16_t) thumb_h, 0, 0, 0, 0
            };
            update_image(ep_img[r], settings);
            lv_obj_clear_flag(ep_img[r], LV_OBJ_FLAG_HIDDEN);
        } else {
            clear_image(ep_img[r]);
            lv_obj_add_flag(ep_img[r], LV_OBJ_FLAG_HIDDEN);
        }
    }

    if (ep_top + EP_ROWS < game_count)
        lv_obj_clear_flag(ep_more, LV_OBJ_FLAG_HIDDEN);
    else
        lv_obj_add_flag(ep_more, LV_OBJ_FLAG_HIDDEN);
}

static void update_hint(void) {
    const char *shown = hint_shown;
    const kid_game *g = game_count > 0 ? &games[current_game] : NULL;
    const char *hint;

    // Inside Shows the top-right "B BACK" button already says how to go back.
    if (level == KID_LEVEL_EPISODES) {
        hint = "#78E650 ^ v#  PICK      #78E650 A#  WATCH";
    } else if (level == KID_LEVEL_SHOWS) {
        hint = g && g->kind == KID_ITEM_SHOW ? "#78E650 < >#  PICK      #78E650 A#  OPEN"
                                             : "#78E650 < >#  PICK      #78E650 A#  WATCH";
    } else {
        hint = g && g->kind == KID_ITEM_SHOWS ? "#78E650 < >#  PICK      #78E650 A#  OPEN"
                                              : "#78E650 < >#  PICK      #78E650 A#  PLAY";
    }

    if (hint == shown) return;
    hint_shown = hint;
    kid_label_set_hint(lbl_hint, hint);
}

static void write_view(void) {
    FILE *f = fopen(KID_VIEW_FILE, "w");
    if (!f) return;
    fprintf(f, "%d\n%d\n%d\n%s\n", level, shows_idx, episode_idx, show_open);
    fclose(f);
}

static void read_view(void) {
    level = KID_LEVEL_HOME;
    shows_idx = episode_idx = 0;
    show_open[0] = '\0';

    FILE *f = fopen(KID_VIEW_FILE, "r");
    if (!f) return;
    char line[PATH_MAX];
    int v[3] = {0};
    for (int i = 0; i < 3 && fgets(line, sizeof(line), f); i++)
        v[i] = atoi(line);
    if (fgets(line, sizeof(line), f)) {
        line[strcspn(line, "\r\n")] = '\0';
        snprintf(show_open, sizeof(show_open), "%s", line);
    }
    fclose(f);

    if (v[0] > KID_LEVEL_HOME && v[0] <= KID_LEVEL_EPISODES) level = v[0];
    shows_idx = v[1];
    episode_idx = v[2];
    if (level == KID_LEVEL_EPISODES && !dir_exist(show_open)) level = KID_LEVEL_SHOWS;
}

static void show_level_ui(void) {
    const int home = level == KID_LEVEL_HOME;

    if (home) {
        lv_obj_clear_flag(btn_power, LV_OBJ_FLAG_HIDDEN);
        lv_obj_add_flag(btn_back, LV_OBJ_FLAG_HIDDEN);
        lv_obj_add_flag(lbl_title, LV_OBJ_FLAG_HIDDEN);
        lv_obj_add_flag(ico_title, LV_OBJ_FLAG_HIDDEN);
    } else {
        lv_obj_add_flag(btn_power, LV_OBJ_FLAG_HIDDEN);
        lv_obj_clear_flag(btn_back, LV_OBJ_FLAG_HIDDEN);
        lv_label_set_text(lbl_title, level == KID_LEVEL_SHOWS ? "SHOWS" : get_file_name(show_open));
        lv_obj_clear_flag(lbl_title, LV_OBJ_FLAG_HIDDEN);
        lv_obj_clear_flag(ico_title, LV_OBJ_FLAG_HIDDEN);
        lv_obj_update_layout(lbl_title);
        const int sh = device.mux.height;
        lv_obj_align(lbl_title, LV_ALIGN_TOP_MID, 22, sh * 4 / 100 + 11);
        lv_obj_align_to(ico_title, lbl_title, LV_ALIGN_OUT_LEFT_MID, -12, 0);
    }

    if (level == KID_LEVEL_EPISODES) {
        lv_obj_clear_flag(pnl_eps, LV_OBJ_FLAG_HIDDEN);
        lv_obj_move_foreground(pnl_eps);
    } else {
        lv_obj_add_flag(pnl_eps, LV_OBJ_FLAG_HIDDEN);
    }
    lv_obj_add_flag(lbl_empty, LV_OBJ_FLAG_HIDDEN);
}

static void scan_games(void);

// Switch carousel level and land on item idx (-1 = the last item).
static void enter_level(const int to, int idx) {
    slide_finish();
    pending_dir = move_dir = chain_count = 0;
    power_focus = 0;

    level = to;
    if (level == KID_LEVEL_SHOWS)
        scan_shows();
    else if (level == KID_LEVEL_EPISODES)
        scan_episodes();
    else
        scan_games();

    // The videos went away (card changed): back to the games.
    if (level != KID_LEVEL_HOME && game_count == 0) {
        level = KID_LEVEL_HOME;
        scan_games();
        idx = -1;
    }

    if (idx < 0) idx = game_count - 1;
    current_game = (idx >= 0 && idx < game_count) ? idx : 0;
    for (int s = 0; s < slot_count; s++) tile_game[s] = -1;
    ep_top = 0;
    for (int r = 0; r < EP_ROWS; r++) ep_img_src[r][0] = '\0';

    show_level_ui();
    refresh_carousel();
    refresh_focus();
    zoom_fix_arm();
    if (level == KID_LEVEL_HOME && game_count == 0) lv_obj_clear_flag(lbl_empty, LV_OBJ_FLAG_HIDDEN);
    write_view();
}

static void ep_move(const int dir) {
    const int to = current_game + dir;
    if (to < 0 || to >= game_count) return;
    play_sound(snd_navigate);
    current_game = to;
    ep_move_ms = SDL_GetTicks();
    refresh_episodes();
}

static uint32_t ep_press_ms;

static void handle_up_hold(void) {
    if (level != KID_LEVEL_EPISODES || msg_open) return;
    const uint32_t now = SDL_GetTicks();
    if (now - ep_press_ms < KID_HOLD_MS || now - ep_move_ms < KID_CHAIN_MS) return;
    ep_move(-1);
}

static void handle_down_hold(void) {
    if (level != KID_LEVEL_EPISODES || msg_open) return;
    const uint32_t now = SDL_GetTicks();
    if (now - ep_press_ms < KID_HOLD_MS || now - ep_move_ms < KID_CHAIN_MS) return;
    ep_move(+1);
}

static void handle_up(void) {
    if (level == KID_LEVEL_EPISODES) {
        if (msg_open) return;
        ep_press_ms = SDL_GetTicks();
        ep_move(-1);
        return;
    }
    if (level != KID_LEVEL_HOME) return;
    if (msg_open || confirm_open || power_focus) return;
    play_sound(snd_navigate);
    power_focus = 1;
    refresh_focus();
}

static void handle_down(void) {
    if (level == KID_LEVEL_EPISODES) {
        if (msg_open) return;
        ep_press_ms = SDL_GetTicks();
        ep_move(+1);
        return;
    }
    if (msg_open || confirm_open || !power_focus) return;
    play_sound(snd_navigate);
    power_focus = 0;
    refresh_focus();
}

static void handle_b(void) {
    if (close_msg()) return;

    if (confirm_open) {
        play_sound(snd_back);
        show_confirm(0);
        return;
    }

    // B on the Shut Down button goes back to the games.
    if (power_focus) {
        play_sound(snd_back);
        power_focus = 0;
        refresh_focus();
        return;
    }

    // Inside Shows, B goes back one level.
    if (level == KID_LEVEL_EPISODES) {
        play_sound(snd_back);
        episode_idx = current_game;
        enter_level(KID_LEVEL_SHOWS, shows_idx);
    } else if (level == KID_LEVEL_SHOWS) {
        play_sound(snd_back);
        shows_idx = current_game;
        enter_level(KID_LEVEL_HOME, -1);
    }
}

// The SD card can still be mounting at boot: look again while the list is empty.
static void rescan_task(lv_timer_t *timer) {
    if (game_count > 0 || level != KID_LEVEL_HOME) {
        lv_timer_del(timer);
        return;
    }

    scan_games();
    if (game_count > 0) {
        lv_obj_add_flag(lbl_empty, LV_OBJ_FLAG_HIDDEN);
        refresh_carousel();
        refresh_focus();
        lv_timer_del(timer);
    }
}

// Keep the battery picture current, and say so (once, then every few minutes) when it runs low.
static void kid_battery_task(lv_timer_t *timer) {
    LV_UNUSED(timer);
    kid_battery_set(bat_icon, kid_battery_percent(), kid_battery_charging());

    if (!kid_low_warn_due(&low_warn, kid_battery_low(), confirm_open || msg_open, SDL_GetTicks())) return;
    play_sound(snd_error);
    open_panel(pnl_low);
}

static void kid_bright(const int dir) {
    kid_bright_press(dir, current_brightness, SDL_GetTicks());
}

// Holding L2/R2 repeats quickly; space the brightness steps out so each one lands.
static int bright_ready(void) {
    const uint32_t now = SDL_GetTicks();
    if (now - last_bright_ms < 150) return 0;
    last_bright_ms = now;
    return 1;
}

static void handle_l2(void) {
    if (!bright_ready()) return;
    kid_bright(-1);
    ui_common_handle_bright_down();
}

static void handle_r2(void) {
    if (!bright_ready()) return;
    kid_bright(+1);
    ui_common_handle_bright_up();
}

// Slide timing, for checking smoothness on the device: the first KID_PERF_SLIDES slides after
// boot are measured (time between animation frames) and summed up once in KID_PERF_FILE.
#define KID_PERF_FILE   "/opt/muos/config/kid_slide_perf"
#define KID_PERF_SLIDES 30

typedef struct {
    int frames, slow, worst;
    uint32_t total_ms;
} perf_sum;

static struct {
    int slides;
    perf_sum all, cur; // finished slides, and the slide running now
    uint32_t last_ms;
    int written;
} perf;

static void perf_frame(void) {
    if (perf.written) return;
    const uint32_t now = SDL_GetTicks();
    if (perf.last_ms) {
        const int gap = (int) (now - perf.last_ms);
        perf.cur.frames++;
        perf.cur.total_ms += (uint32_t) gap;
        if (gap > perf.cur.worst) perf.cur.worst = gap;
        if (gap > 20) perf.cur.slow++;
    }
    perf.last_ms = now;
}

static void perf_write(void) {
    if (perf.written || perf.all.frames == 0) return;
    perf.written = 1;
    FILE *f = fopen(KID_PERF_FILE, "w");
    if (!f) return;
    fprintf(
        f, "slides=%d frames=%d avg_ms=%.1f worst_ms=%d frames_over_20ms=%d\n", perf.slides, perf.all.frames,
        (double) perf.all.total_ms / perf.all.frames, perf.all.worst, perf.all.slow
    );
    fclose(f);
}

// Only slides that ran to the end count; one cut short by a new press is dropped.
static void perf_slide_end(const int completed) {
    const perf_sum c = perf.cur;
    perf.cur = (perf_sum) {0};
    perf.last_ms = 0;
    if (perf.written || !completed) return;
    perf.all.frames += c.frames;
    perf.all.total_ms += c.total_ms;
    perf.all.slow += c.slow;
    if (c.worst > perf.all.worst) perf.all.worst = c.worst;
    if (++perf.slides >= KID_PERF_SLIDES) perf_write();
}

static void slide_step(void *var, const int32_t v) {
    LV_UNUSED(var);
    perf_frame();
    for (int i = 0; i < slot_count; i++) {
        const int x = slide_from_x[i] + (tile_x[i] - slide_from_x[i]) * v / 256;
        const int w = slide_from_w[i] + (tgt_w[i] - slide_from_w[i]) * v / 256;
        const int h = slide_from_h[i] + (tgt_h[i] - slide_from_h[i]) * v / 256;
        place_tile(i, x, w, h);
        const int opa = slide_from_opa[i] + (slot_opa(i) - slide_from_opa[i]) * v / 256;
        if (lv_obj_get_style_opa(tile[i], LV_PART_MAIN) != opa) lv_obj_set_style_opa(tile[i], (lv_opa_t) opa, MU_OBJ_MAIN_DEFAULT);
    }
}

// Scrolling: a tap glides one cover (KID_SLIDE_MS, easing out). Holding Left/Right chains
// shorter, even-speed slides back to back, so the covers never stop between steps and
// never get ahead of the slide. A tap during a slide is queued and runs right after it.
static uint32_t press_ms;   // when Left/Right went down

static void do_move(int dir, int chained);

// Middle on top, then the ones beside it, then the outer ones.
static void stack_tiles(void) {
    static const int order[] = {slot_far_prev, slot_far_next, slot_prev, slot_next, slot_cur};
    for (size_t i = 0; i < A_SIZE(order); i++) lv_obj_move_foreground(tile[order[i]]);
}

static int dir_held(const int dir) {
    return mux_input_pressed(dir > 0 ? mux_input_dpad_right : mux_input_dpad_left) &&
           SDL_GetTicks() - press_ms >= KID_HOLD_MS;
}

static void slide_done(lv_anim_t *a) {
    LV_UNUSED(a);
    slide_running = 0;
    perf_slide_end(1);

    if (pending_dir) {
        const int dir = pending_dir;
        pending_dir = 0;
        do_move(dir, 0);
        return;
    }
    if (move_dir && dir_held(move_dir) && !power_focus && !confirm_open && !msg_open) {
        do_move(move_dir, 1);
        return;
    }
    chain_count = 0;
    zoom_fix_arm();
}

static void slide_start(const int chained) {
    lv_anim_t a;
    lv_anim_init(&a);
    lv_anim_set_var(&a, &slide_var);
    lv_anim_set_exec_cb(&a, slide_step);
    lv_anim_set_values(&a, 0, 256);
    if (chained) {
        chain_count++;
        lv_anim_set_time(&a, chain_count > KID_CHAIN_SPEEDUP ? KID_CHAIN_FAST_MS : KID_CHAIN_MS);
        lv_anim_set_path_cb(&a, lv_anim_path_linear);
    } else {
        chain_count = 0;
        lv_anim_set_time(&a, KID_SLIDE_MS);
        lv_anim_set_path_cb(&a, lv_anim_path_ease_out);
    }
    lv_anim_set_ready_cb(&a, slide_done);
    slide_running = 1;
    slide_step(NULL, 0);
    lv_anim_start(&a);
}

// A new press while still sliding: jump the last slide to its end first.
static void slide_finish(void) {
    if (!slide_running) return;
    lv_anim_del(&slide_var, NULL);
    slide_step(NULL, 256);
    slide_running = 0;
    perf_slide_end(0);
    zoom_fix_arm();
}

static void move(const int dir) {
    do_move(dir, 0);
}

static void do_move(const int dir, const int chained) {
    if (msg_open || level == KID_LEVEL_EPISODES) return;
    if (confirm_open) {
        if ((dir > 0) != confirm_yes) {
            play_sound(snd_navigate);
            confirm_yes = dir > 0;
            refresh_confirm();
        }
        return;
    }
    if (power_focus || game_count <= 1) return;

    move_dir = dir;
    play_sound(snd_navigate);

    if (game_count < 3) {
        current_game = wrap_index(current_game + dir);
        for (int i = 0; i < slot_count; i++) tile_game[i] = -1;
        refresh_carousel();
        refresh_focus();
        return;
    }

    slide_finish();

    // Rotate the tile objects one place so the pictures already loaded slide along;
    // only the tile coming in at the edge loads a new game.
    const int last = slot_count - 1;
    const int in = dir > 0 ? last : 0; // slot the recycled tile comes in at
    lv_obj_t *t = tile[dir > 0 ? 0 : last], *ti = tile_img[dir > 0 ? 0 : last], *tl = tile_lbl[dir > 0 ? 0 : last];
    const int tg = tile_game[dir > 0 ? 0 : last];
    int from[slot_count];
    if (dir > 0) {
        for (int i = 0; i < last; i++) {
            tile[i] = tile[i + 1], tile_img[i] = tile_img[i + 1], tile_lbl[i] = tile_lbl[i + 1];
            tile_game[i] = tile_game[i + 1];
            from[i] = i + 1;
        }
    } else {
        for (int i = last; i > 0; i--) {
            tile[i] = tile[i - 1], tile_img[i] = tile_img[i - 1], tile_lbl[i] = tile_lbl[i - 1];
            tile_game[i] = tile_game[i - 1];
            from[i] = i - 1;
        }
    }
    tile[in] = t, tile_img[in] = ti, tile_lbl[in] = tl, tile_game[in] = tg;
    from[in] = -1;

    // Tiles that were already on screen start from their current frame.
    for (int i = 0; i < slot_count; i++) {
        if (from[i] < 0) continue;
        slide_from_x[i] = tile_x[from[i]];
        slide_from_w[i] = lv_obj_get_width(tile[i]);
        slide_from_h[i] = lv_obj_get_height(tile[i]);
        slide_from_opa[i] = slot_opa(from[i]);
    }

    current_game = wrap_index(current_game + dir);
    refresh_carousel();

    // The new tile comes in from just past its edge, already at its own shape.
    for (int i = 0; i < slot_count; i++) {
        if (from[i] >= 0) continue;
        slide_from_x[i] = tile_x[i] + (tile_x[i] - tile_x[i + (i < slot_cur ? 1 : -1)]);
        slide_from_w[i] = tgt_w[i];
        slide_from_h[i] = tgt_h[i];
        slide_from_opa[i] = LV_OPA_TRANSP;
    }
    refresh_focus();

    stack_tiles();
    slide_start(chained);
}

// A press: start a slide now, or queue it right after the one running.
static void press_dir(const int dir) {
    press_ms = SDL_GetTicks();
    if (slide_running && !confirm_open && !msg_open && !power_focus) {
        pending_dir = dir;
        return;
    }
    move(dir);
}

// Key repeat while held: only needed to start scrolling again after a pause; while a slide
// runs, slide_done keeps the chain going as long as the button is down.
static void hold_dir(const int dir) {
    if (slide_running) return;
    if (confirm_open || msg_open || power_focus) return;
    if (SDL_GetTicks() - press_ms < KID_HOLD_MS) return;
    do_move(dir, 1);
}

static void handle_left(void) {
    press_dir(-1);
}

static void handle_right(void) {
    press_dir(+1);
}

static void handle_left_hold(void) {
    hold_dir(-1);
}

static void handle_right_hold(void) {
    hold_dir(+1);
}

static void handle_a(void) {
    if (close_msg()) return;

    if (confirm_open) {
        if (!confirm_yes) {
            play_sound(snd_back);
            show_confirm(0);
            return;
        }
        play_sound(snd_confirm);
        exit_status = 0;
        load_mux("shutdown");
        mux_input_stop();
        return;
    }

    if (power_focus) {
        play_sound(snd_confirm);
        show_confirm(1);
        return;
    }

    if (game_count <= 0) return;

    const kid_game *g = &games[current_game];

    if (g->kind == KID_ITEM_SHOWS) {
        play_sound(snd_confirm);
        write_text_to_file(KID_IDX_FILE, "w", INT, current_game);
        enter_level(KID_LEVEL_SHOWS, shows_idx);
        return;
    }
    if (g->kind == KID_ITEM_SHOW) {
        play_sound(snd_confirm);
        shows_idx = current_game;
        if (strcmp(show_open, g->path) != 0) episode_idx = 0;
        snprintf(show_open, sizeof(show_open), "%s", g->path);
        enter_level(KID_LEVEL_EPISODES, episode_idx);
        return;
    }

    if (level == KID_LEVEL_HOME) write_text_to_file(KID_IDX_FILE, "w", INT, current_game);
    if (level == KID_LEVEL_SHOWS) shows_idx = current_game;
    if (level == KID_LEVEL_EPISODES) episode_idx = current_game;
    write_view();

    char launch_path[PATH_MAX];
    snprintf(launch_path, sizeof(launch_path), "%s", g->path);

    if (!load_content(0, launch_path)) {
        play_sound(snd_error);
        show_msg(g->kind == KID_ITEM_VIDEO ? "THIS SHOW ISN'T READY YET.\nASK DAD!"
                                           : "THIS GAME ISN'T READY YET.\nASK DAD!");
        return;
    }

    play_sound(snd_confirm);
    write_text_to_file(MUOS_HST_LOAD, "w", CHAR, get_file_name(g->path));
    if (!content_launch_is_integrated()) fade_out_screen();

    exit_status = 1;
    load_mux("kid");
    mux_input_stop();
}

static void parent_press(void) {
    parent_hold_start = SDL_GetTicks();
    parent_fired = 0;
}

static void parent_hold(void) {
    if (parent_fired || !parent_hold_start) return;
    if (SDL_GetTicks() - parent_hold_start < KID_PARENT_MS) return;

    parent_fired = 1;
    LOG_INFO(mux_module, "Parent combo held: leaving kid picker until reboot");

    write_text_to_file(KID_PARENT_FILE, "w", CHAR, "");
    play_sound(snd_confirm);

    exit_status = 0;
    load_mux("launcher");
    mux_input_stop();
}

static void parent_release(void) {
    parent_hold_start = 0;
}

int muxkid_main(void) {
    exit_status = 0;
    parent_hold_start = 0;
    parent_fired = 0;

    init_module(__func__);
    init_theme(1, 1);

    init_ui_common_screen(&theme, &device, &lang, "Games");
    lv_obj_set_user_data(ui_screen, mux_module);
    lv_label_set_text(ui_lbl_datetime, get_datetime());

    init_fonts();
    build_ui();

    header_and_footer_setup();
    setup_nav((struct nav_bar[]) {{ui_lbl_nav_a_glyph, "", 0}, {ui_lbl_nav_a, "Play", 0}, {NULL, NULL, 0}});

    scan_games();

    current_game = file_exist(KID_IDX_FILE) ? read_line_int_from(KID_IDX_FILE, 1) : 0;
    if (current_game < 0 || current_game >= game_count) current_game = 0;
    read_view();
    const int start_level = level;
    level = KID_LEVEL_HOME;

    power_focus = 0;
    confirm_open = 0;
    msg_open = 0;
    msg_panel = NULL;
    confirm_yes = 0;
    slide_running = 0;
    last_bright_ms = 0;
    refresh_carousel();
    refresh_focus();

    // Back from a show: return to the list it was picked from.
    if (start_level != KID_LEVEL_HOME && shows_dir[0])
        enter_level(start_level, start_level == KID_LEVEL_SHOWS ? shows_idx : episode_idx);

    lv_timer_t *rescan = game_count > 0 ? NULL : lv_timer_create(rescan_task, 2000, NULL);
    lv_timer_t *bat_timer = lv_timer_create(kid_battery_task, KID_BAT_POLL_MS, NULL);
    zoom_timer = lv_timer_create(zoom_fix_task, ZOOM_FIX_MS, NULL);
    zoom_fix_arm();

    // A game that failed to start or crashed: say so in kid words, once.
    if (file_exist(KID_ERROR_FILE)) {
        char *why = read_all_char_from(KID_ERROR_FILE);
        remove(KID_ERROR_FILE);
        play_sound(snd_error);
        show_msg(why && strcmp(why, "start") == 0 ? "THIS GAME DIDN'T START.\nASK DAD!"
                                                  : "OOPS! THE GAME STOPPED.\nASK DAD!");
        free(why);
    }
    kid_battery_task(NULL);

    // Do the slow card reads now, while the boot logo is still up, so the carousel appears
    // complete and answers the first press. Must come before init_timer, which draws the
    // first frame: muOS starts its background jobs on that.
    find_art_nearby();
    ui_common_progress_tick();
    if (!image_async_wait(KID_READY_MS)) LOG_WARN(mux_module, "Covers not all loaded after %d ms", KID_READY_MS);
    lv_obj_update_layout(ui_screen); // the zoom comes from the tiles' real widths
    zoom_fix_now();

    init_timer(ui_gen_refresh_task, NULL);

    mux_input_options input_opts = {
        .hold_disabled = 1,
        .press_handler =
            {
                [mux_input_a] = handle_a,
                [mux_input_b] = handle_b,
                [mux_input_dpad_up] = handle_up,
                [mux_input_dpad_down] = handle_down,
                [mux_input_l2] = handle_l2,
                [mux_input_r2] = handle_r2,
                [mux_input_dpad_left] = handle_left,
                [mux_input_dpad_right] = handle_right,
            },
        .hold_handler =
            {
                [mux_input_l2] = handle_l2,
                [mux_input_r2] = handle_r2,
                [mux_input_dpad_up] = handle_up_hold,
                [mux_input_dpad_down] = handle_down_hold,
                [mux_input_dpad_left] = handle_left_hold,
                [mux_input_dpad_right] = handle_right_hold,
            },
    };

    init_input(&input_opts, 1);

    append_combo(
        &input_opts, (mux_input_combo) {
                         .type_mask = BIT(mux_input_select) | BIT(mux_input_start) | BIT(mux_input_l1)
                                      | BIT(mux_input_r1),
                         .press_handler = parent_press,
                         .hold_handler = parent_hold,
                         .release_handler = parent_release,
                     }
    );

    mux_input_task(&input_opts);

    if (rescan && game_count == 0) lv_timer_del(rescan);
    lv_timer_del(bat_timer);
    lv_timer_del(zoom_timer);
    zoom_timer = NULL;
    perf_write();
    lv_anim_del(&slide_var, NULL);
    slide_running = 0;
    pending_dir = 0;
    move_dir = 0;
    chain_count = 0;

    for (int i = 0; games && i < KID_MAX_GAMES; i++) free(games[i].art);
    free(games);
    games = NULL;
    game_count = 0;

    return exit_status;
}
