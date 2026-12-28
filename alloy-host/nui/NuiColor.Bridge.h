/* Expose the same Nuklear functions reached by the active font, editor and
 * nk_convert. The text widget owns one block, even if it wraps to many lines. */
_Static_assert(offsetof(struct nk_user_font, userdata) == 0 &&
    offsetof(struct nk_user_font, height) == 8 &&
    offsetof(struct nk_user_font, width) == 16, "CX NUI font layout");

/* MSVC otherwise folds this into a short conditional jump that the
 * installed funchook cannot relocate. Keep just this boundary out of line. */
#pragma optimize("", off)
API __declspec(noinline) void nwn_nui_text(struct nk_context *ctx, const char *text, intptr_t length)
{
    nk_text_wrap(ctx, text, (int)length);
}
#pragma optimize("", on)

struct nwn_color_inputs {
    void (*width)(void);
    void (*add_text)(void);
    void (*edit)(void);
    void (*block)(void);
    void (*clear)(void);
};

API const struct nwn_color_inputs *nwn_nui_color_inputs(size_t size)
{
    static const struct nwn_color_inputs fields = {
        (void (*)(void))nk_font_text_width,
        (void (*)(void))nk_draw_list_add_text,
        (void (*)(void))nk_edit_buffer,
        (void (*)(void))nwn_nui_text,
        (void (*)(void))nk_clear
    };
    return size == sizeof(fields) ? &fields : NULL;
}
