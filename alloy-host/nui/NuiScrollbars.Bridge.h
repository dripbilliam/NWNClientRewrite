/* Only borrow the entry points and field offsets of our actual Nuklear
 * library. The receiver runs CX's existing scrollbar service. */
struct nwn_nui_scroll_inputs {
    void (*behavior)(void);
    void (*draw)(void);
    int down, clicked, clicked_pos, delta, wheel, input_size;
};
_Static_assert(offsetof(struct nk_context, input) == 0, "CX input base");
_Static_assert(NK_VERTICAL == 0 && NK_HORIZONTAL == 1 && NK_WIDGET_STATE_ACTIVED == 0x20,
               "CX scrollbar constants");
_Static_assert(sizeof(((struct nk_mouse_button *)0)->clicked) == 4, "CX mouse clicks");

API const struct nwn_nui_scroll_inputs *nwn_nui_scroll_inputs(size_t size)
{
    static const struct nwn_nui_scroll_inputs fields = {
        (void (*)(void))nk_scrollbar_behavior,
        (void (*)(void))nk_draw_scrollbar,
        offsetof(struct nk_input, mouse.buttons[NK_BUTTON_LEFT].down),
        offsetof(struct nk_input, mouse.buttons[NK_BUTTON_LEFT].clicked),
        offsetof(struct nk_input, mouse.buttons[NK_BUTTON_LEFT].clicked_pos),
        offsetof(struct nk_input, mouse.delta),
        offsetof(struct nk_input, mouse.scroll_delta),
        sizeof(struct nk_input)
    };
    return size == sizeof(fields) ? &fields : NULL;
}
