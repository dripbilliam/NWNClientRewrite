extends Node
## CX owns the strip or grouped bar. This owner admits the shortcut inputs
## against the current CX view and supplies captions for the stock strip.
const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const PREFIX_REFS := [-1, 0x10c50, 0x10c51]
const SLOTS_PER_BANK := 12

var panel
var text_owner
var tooltips
var dialog_options
var dialog_font := DialogFont.font_name(false)
var layout_ready := false
var closed := false
var failure := ""
var alloy_view := -1
var alloy_owner := -1
var alloy_generation := -1
var alloy_page := -1
var alloy_viewport := Vector2i.ZERO
var alloy_font := ""
var cx_bar
var alloy_pick: Callable
var alloy_rect: Rect2

func configure(target, text, tooltip_owner, font_options = null) -> void:
	panel = target
	panel.native_skin = self
	text_owner = text
	tooltips = tooltip_owner
	panel.rendered.connect(render)
	dialog_options = font_options
	if is_instance_valid(dialog_options):
		dialog_options.settings_changed.connect(apply_dialog_preferences)
		apply_dialog_preferences(dialog_options.values)

func apply_dialog_preferences(values: Dictionary) -> void:
	dialog_font = DialogFont.font_name(bool(values.get(DialogFont.KEY, DialogFont.DEFAULT)))

func admission_ready() -> bool:
	return not closed and layout_ready and alloy_pick.is_valid() and alloy_view == panel.quickbar_id \
			and alloy_page == panel.shown_page and failure.is_empty()

func try_admit() -> void:
	if not admission_ready() or panel.quickbar_id < 0: return
	panel.admit_shortcuts()
	place()

func place_alloy_bank(rect: Rect2) -> void:
	alloy_rect = rect
	panel.custom_minimum_size = rect.size
	panel.size = rect.size
	layout_ready = true
	place()

func place() -> void:
	if not layout_ready or closed or panel.custom_quickbar(): return
	var inverse: Transform2D = panel.get_parent().get_global_transform_with_canvas().affine_inverse()
	panel.position = inverse * alloy_rect.position

func blocks_pointer(point: Vector2) -> bool:
	return admission_ready() and panel.is_visible_in_tree() and alloy_pick.call(point) != -1

func alloy_control_hit(point: Vector2, view: int, slot: int) -> bool:
	return view == alloy_view and admission_ready() and alloy_pick.call(point) == slot

func render() -> void:
	if closed or panel.custom_quickbar(): return
	var bindings = panel.key_bindings
	var ready: bool = is_instance_valid(bindings) and bindings.bindings_ready
	var active: Array = bindings.active.hotbar if ready else []
	var defaults: Array = bindings.hotbar_defaults() if ready else []
	var bank: int = panel.shown_page
	var prefix: String = "" if bank == 0 else text_owner.raw({"strRef": PREFIX_REFS[bank]})
	for index in panel.buttons:
		var button = panel.buttons[index]
		var slot := int(index)
		var label := prefix + "F%d" % (slot % SLOTS_PER_BANK + 1)
		if slot < active.size() and active[slot] != defaults[slot]:
			label = bindings.caption(active[slot], func(ref): return text_owner.raw({"strRef":ref}))
			button.tooltip_text += "\n" + (label if not label.is_empty() else "Unbound")
		button.shortcut_caption = label
		if is_instance_valid(tooltips): tooltips.register_control(button)

func snapshot() -> Dictionary:
	return {"ready":layout_ready, "admitted":panel.shortcut_input_admitted, "visible":panel.visible,
			"failure":failure, "owner":alloy_owner, "generation":alloy_generation, "view":alloy_view,
			"page":alloy_page, "custom":cx_bar != null, "slots":panel.buttons.size(), "native_only":true}

func close() -> void:
	if closed: return
	closed = true
	alloy_pick = Callable()
	if is_instance_valid(panel) and panel.rendered.is_connected(render):
		panel.rendered.disconnect(render)
	if is_instance_valid(dialog_options) and dialog_options.settings_changed.is_connected(apply_dialog_preferences):
		dialog_options.settings_changed.disconnect(apply_dialog_preferences)

func _exit_tree() -> void:
	close()
