/* NWNAnalog's Nuklear allocations. The recorder gets the real context,
 * command buffer, font texture and upstream entry points. No GL backend. */
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#define NK_INCLUDE_FIXED_TYPES
#define NK_INCLUDE_STANDARD_IO
#define NK_INCLUDE_STANDARD_VARARGS
#define NK_INCLUDE_DEFAULT_ALLOCATOR
#define NK_INCLUDE_VERTEX_BUFFER_OUTPUT
#define NK_INCLUDE_FONT_BAKING
/* The converter must call this entry point to reach CX's glyph handler. */
struct nk_draw_list;
struct nk_user_font;
struct nk_rect;
struct nk_color;
extern __declspec(noinline) void nk_draw_list_add_text(struct nk_draw_list *,
    const struct nk_user_font *, struct nk_rect, const char *, int, float, struct nk_color);
#define NK_IMPLEMENTATION
#include "nuklear.h"

#define API __declspec(dllexport)
#include "NuiScrollbars.Bridge.h"
#include "NuiColor.Bridge.h"

/* Read the active panel after begin, including actual group/list deductions.
 * Scroll and clipping are applied by Nuklear when the widget consumes its box. */
API int nwn_nui_panel_input(struct nk_context *ctx, struct nk_rect *area,
    struct nk_vec2 *gap, float *min_height)
{
    if (!ctx || !ctx->current || !ctx->current->layout || !area || !gap || !min_height)
        return 0;
    const struct nk_panel *panel = ctx->current->layout;
    *area = nk_rect(0, 0, panel->bounds.w, panel->bounds.h);
    *gap = ctx->style.window.spacing;
    *min_height = panel->row.min_height;
    return 1;
}

#define CHECK(member, bytes) _Static_assert(offsetof(struct nk_buffer, member) == bytes, "nk_buffer." #member)
_Static_assert(sizeof(void *) == 8 && sizeof(nk_draw_index) == 2, "CX requires x64 and 16-bit indices");
_Static_assert(sizeof(struct nk_buffer) == 0x78, "nk_buffer");
CHECK(type, 0x38);
CHECK(memory.ptr, 0x40);
CHECK(memory.size, 0x48);
CHECK(allocated, 0x58);
CHECK(needed, 0x60);
CHECK(calls, 0x68);
CHECK(size, 0x70);
_Static_assert(sizeof(struct nk_convert_config) == 0x40, "nk_convert_config");
_Static_assert(offsetof(struct nk_convert_config, tex_null) == 0x18, "tex_null");
_Static_assert(offsetof(struct nk_convert_config, vertex_layout) == 0x28, "vertex_layout");
_Static_assert(sizeof(struct nk_draw_command) == 0x20 && offsetof(struct nk_draw_command, texture) == 0x18, "draw command");
_Static_assert(sizeof(struct nk_draw_vertex_layout_element) == 0x10, "vertex layout");
_Static_assert(NK_FORMAT_FLOAT == 6 && NK_FORMAT_R8G8B8A8 == 11 && NK_FORMAT_COUNT == 19, "vertex formats");
_Static_assert(NK_COMMAND_SCISSOR == 1 && NK_COMMAND_RECT_FILLED == 5 && NK_COMMAND_IMAGE == 17, "NUI commands");

/* NkWindow.Name spans 64 bytes. NuiWindows uses a 0x400-byte scratch window.
 * NkCommand.Colours reads contiguous spans for multi-colour and text. */
_Static_assert(NK_KEY_F12 == 42 && NK_KEY_MAX == 43, "nk_keys");
_Static_assert(NK_WINDOW_MAX_NAME == 64 && sizeof(struct nk_window) <= 0x400, "NUI window");
_Static_assert(sizeof(nk_size) == 8 && sizeof(struct nk_rect) == 16 &&
               sizeof(struct nk_color) == 4 && offsetof(struct nk_color, a) == 3, "NUI command fields");
_Static_assert(offsetof(struct nk_command_rect_multi_color, right) ==
               offsetof(struct nk_command_rect_multi_color, left) + 3 * sizeof(struct nk_color), "NUI rect colours");
_Static_assert(offsetof(struct nk_command_text, foreground) ==
               offsetof(struct nk_command_text, background) + sizeof(struct nk_color), "NUI text colours");

struct nwn_nui {
    struct nk_context ctx;
    struct nk_buffer cmds;
    struct nk_font_atlas atlas;
    struct nk_font *font;
    struct nk_draw_null_texture solid;
    struct nk_context *active;
    int initialized;
};

struct nui_inputs {
    struct nk_context *ctx;
    struct nk_buffer *cmds;
    struct nk_draw_null_texture *solid;
    nk_flags (*convert)(struct nk_context *, struct nk_buffer *, struct nk_buffer *,
                        struct nk_buffer *, const struct nk_convert_config *);
    void (*clear)(struct nk_context *);
    struct nk_context **context_slot;
    void (*widget_space)(struct nk_rect *, const struct nk_context *, struct nk_window *, int);
    nk_bool (*hovered)(const struct nk_context *);
};

API const struct nk_user_font *nwn_nui_font(const struct nk_context *ctx)
{
    return ctx->style.font;
}

API const struct nk_input *nwn_nui_input(const struct nk_context *ctx)
{
    return &ctx->input;
}

/* A server layout change retires button edges and wheel input against
 * the old bounds. Keep the focused editor's pending text and key events. */
API void nwn_nui_cancel_pointer(struct nk_context *ctx, int x, int y)
{
    struct nk_keyboard keyboard = ctx->input.keyboard;
    for (int i = 0; i < NK_BUTTON_MAX; ++i)
        nk_input_button(ctx, (enum nk_buttons)i, x, y, nk_false);
    nk_input_end(ctx);
    nk_input_begin(ctx);
    ctx->input.keyboard = keyboard;
}

API struct nk_rect nwn_nui_scissor(struct nk_command_buffer *canvas, struct nk_rect bounds)
{
    struct nk_rect previous = canvas->clip, clip;
    nk_unify(&clip, &previous, bounds.x, bounds.y, bounds.x + bounds.w, bounds.y + bounds.h);
    nk_push_scissor(canvas, clip);
    return previous;
}

API void nwn_nui_release(struct nwn_nui *n)
{
    if (!n) return;
    if (n->initialized) {
        n->active = NULL;
        nk_free(&n->ctx);
        nk_buffer_free(&n->cmds);
    }
    if (n->atlas.pixel)
        nk_font_atlas_end(&n->atlas, nk_handle_ptr(NULL), NULL);
    nk_font_atlas_clear(&n->atlas);
    free(n);
}

/* The returned atlas byte span is borrowed until attach or release. */
API struct nwn_nui *nwn_nui_bake(void *ttf, int len, float height, const void **pixels, int *w, int *h)
{
    if (!ttf || len <= 0 || !(height > 0) || !pixels || !w || !h) return NULL;
    struct nwn_nui *n = calloc(1, sizeof(*n));
    if (!n) return NULL;
    nk_font_atlas_init_default(&n->atlas);
    nk_font_atlas_begin(&n->atlas);
    n->font = nk_font_atlas_add_from_memory(&n->atlas, ttf, (nk_size)len, height, NULL);
    if (!n->font || !(*pixels = nk_font_atlas_bake(&n->atlas, w, h, NK_FONT_ATLAS_RGBA32))) {
        nwn_nui_release(n);
        return NULL;
    }
    return n;
}

API int nwn_nui_attach(struct nwn_nui *n, int texture, struct nui_inputs *out, size_t bytes)
{
    if (!n || !texture || !out || bytes != sizeof(*out) || !n->atlas.pixel || n->initialized) return 0;
    nk_font_atlas_end(&n->atlas, nk_handle_id(texture), &n->solid);
    nk_font_atlas_cleanup(&n->atlas);
    if (!nk_init_default(&n->ctx, &n->font->handle)) return 0;
    nk_buffer_init_default(&n->cmds);
    n->initialized = 1;
    if (!n->ctx.memory.memory.ptr || !n->cmds.memory.ptr) return 0;
    n->active = &n->ctx;
    *out = (struct nui_inputs){n->active, &n->cmds, &n->solid, nk_convert, nk_clear,
                               &n->active, nk_layout_widget_space, nk_window_is_any_hovered};
    return 1;
}

API size_t nwn_nui_queued(const struct nwn_nui *n)
{
    return n && n->initialized ? n->ctx.memory.allocated : 0;
}

/* Offsets from this build, in NuklearContext.Layout order. Reject mismatched tables. */
API const int *nwn_nui_layout_checked(size_t bytes)
{
    static const int layout[] = {
        sizeof(struct nk_context), offsetof(struct nk_context, delta_time_seconds),
        offsetof(struct nk_context, draw_list.cmd_count), offsetof(struct nk_context, draw_list.cmd_offset),
        offsetof(struct nk_context, memory.memory.ptr), offsetof(struct nk_context, memory.allocated),
        offsetof(struct nk_context, begin), offsetof(struct nk_context, seq),
        sizeof(struct nk_window), offsetof(struct nk_window, next), NK_WINDOW_HIDDEN,
        offsetof(struct nk_window, seq), offsetof(struct nk_window, name_string),
        offsetof(struct nk_window, flags), offsetof(struct nk_window, bounds),
        offsetof(struct nk_window, buffer.begin), offsetof(struct nk_window, buffer.end),
        offsetof(struct nk_window, buffer.last), offsetof(struct nk_command, type),
        offsetof(struct nk_command, next), offsetof(struct nk_command_scissor, x),
        offsetof(struct nk_command_scissor, y), offsetof(struct nk_command_scissor, w),
        offsetof(struct nk_command_scissor, h), offsetof(struct nk_command_rect_filled, x),
        offsetof(struct nk_command_rect_filled, y), offsetof(struct nk_command_rect_filled, w),
        offsetof(struct nk_command_rect_filled, h), offsetof(struct nk_command_line, color),
        offsetof(struct nk_command_curve, color), offsetof(struct nk_command_rect, color),
        offsetof(struct nk_command_rect_filled, color),
        offsetof(struct nk_command_rect_multi_color, left), offsetof(struct nk_command_circle, color),
        offsetof(struct nk_command_circle_filled, color), offsetof(struct nk_command_arc, color),
        offsetof(struct nk_command_arc_filled, color), offsetof(struct nk_command_triangle, color),
        offsetof(struct nk_command_triangle_filled, color), offsetof(struct nk_command_polygon, color),
        offsetof(struct nk_command_polygon_filled, color), offsetof(struct nk_command_polyline, color), offsetof(struct nk_command_text, background), offsetof(struct nk_command_image, img.handle),
        offsetof(struct nk_command_image, col),
        offsetof(struct nk_context, count)
    };
    return bytes == sizeof(layout) ? layout : NULL;
}

/* Layout read by CX's widget and hit services, independent of any one context. */
_Static_assert(NK_LAYOUT_STATIC_FREE == 6, "NUI static free layout");
_Static_assert(NK_COMMAND_IMAGE == 17, "CX image command");
/* Separate fields for CX's server-window placement pass. Current is the
 * window being built. Active is the focused one, which can be different. */
API const int *nwn_nui_placement_layout(size_t count)
{
    static const int fields[] = {
        offsetof(struct nk_context, active),
        offsetof(struct nk_context, input.mouse.buttons[NK_BUTTON_LEFT].down),
        offsetof(struct nk_context, input.mouse.buttons[NK_BUTTON_LEFT].clicked_pos),
        offsetof(struct nk_context, input.mouse.delta)
    };
    _Static_assert(sizeof(((struct nk_mouse_button *)0)->down) == 4, "CX left button");
    _Static_assert(sizeof(struct nk_vec2) == 8, "CX mouse position");
    _Static_assert(NK_WINDOW_MOVABLE == 2 && NK_WINDOW_SCALABLE == 4, "CX placement flags");
    _Static_assert(NK_WINDOW_MINIMIZED == (1u << 15), "CX collapsed header");
    return count == sizeof(fields) / sizeof(fields[0]) ? fields : NULL;
}

API const int *nwn_nui_widget_layout(size_t count)
{
    static const int fields[] = {
        offsetof(struct nk_context, input.mouse.pos),
        offsetof(struct nk_context, current),
        offsetof(struct nk_window, layout),
        offsetof(struct nk_panel, offset_x),
        offsetof(struct nk_panel, offset_y),
        offsetof(struct nk_panel, at_x),
        offsetof(struct nk_panel, at_y),
        offsetof(struct nk_panel, max_x),
        offsetof(struct nk_panel, clip),
        offsetof(struct nk_panel, row.type),
        offsetof(struct nk_panel, row.index),
        offsetof(struct nk_panel, row.height),
        offsetof(struct nk_panel, row.columns),
        offsetof(struct nk_panel, row.item_offset),
        offsetof(struct nk_panel, row.item),
        offsetof(struct nk_context, begin),
        offsetof(struct nk_context, seq),
        offsetof(struct nk_window, seq),
        offsetof(struct nk_window, name_string),
        offsetof(struct nk_window, flags),
        offsetof(struct nk_window, bounds),
        offsetof(struct nk_window, next),
        NK_WINDOW_HIDDEN | NK_WINDOW_CLOSED,
        offsetof(struct nk_context, memory.memory.ptr), offsetof(struct nk_context, memory.allocated),
        offsetof(struct nk_window, buffer.begin), offsetof(struct nk_window, buffer.end),
        offsetof(struct nk_command, type), offsetof(struct nk_command, next),
        offsetof(struct nk_command_image, x), offsetof(struct nk_command_image, y),
        offsetof(struct nk_command_image, w), offsetof(struct nk_command_image, h),
        offsetof(struct nk_command_image, img.handle),
        offsetof(struct nk_panel, bounds)
    };
    _Static_assert(sizeof(fields) / sizeof(fields[0]) == 35, "NUI widget, image and panel layout");
    /* The original baseline consumes the first 34 fields. */
    return count == 34 || count == sizeof(fields) / sizeof(fields[0]) ? fields : NULL;
}
