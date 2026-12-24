extends RefCounted

const BACKEND := &"NwnAlloy"
const QuickbarIcons = preload("res://tools/alloy/quickbar_icons.gd")
const CxQuickbar = preload("res://tools/alloy/cx_quickbar.gd")
const Numbers = preload("res://systems/native_data/game_numbers.gd")

static func release(ui, generation: int) -> String:
	if not is_instance_valid(ui) or not is_instance_valid(ui.desktop): return ""
	var skin = ui.desktop.quickbar_frame
	if not is_instance_valid(skin): return ""
	if skin.alloy_view < 0:
		skin.cx_bar = null
		if is_instance_valid(skin.panel): skin.panel.shortcut_input_admitted = false
		return ""
	if skin.alloy_generation != generation: return "Stale Alloy quickbar generation on release"
	var command := &"cx_bar_close" if skin.cx_bar != null else &"quickbar_close"
	var result: String = ClassDB.class_call_static(BACKEND, command, generation, skin.alloy_owner, skin.alloy_view)
	if not result.is_empty(): return result
	QuickbarIcons.release(ui.desktop)
	skin.alloy_pick = Callable()
	skin.cx_bar = null
	skin.alloy_generation = -1
	skin.alloy_owner = -1
	skin.alloy_view = -1
	skin.alloy_page = -1
	skin.layout_ready = false
	skin.panel.hide()
	skin.panel.shortcut_input_admitted = false
	return ""

# The caller has already verified the same live party card, area and generation.
# An absent or replaced quickbar still follows the normal teardown path.
static func suspend(ui, generation: int, owner: int) -> String:
	var desktop = ui.desktop
	var skin = desktop.quickbar_frame
	if not is_instance_valid(skin): return ""
	var panel = desktop.quickbar
	if not _can_retain(skin, panel, generation, owner):
		return release(ui, generation)
	if skin.cx_bar != null:
		skin.cx_bar.lost_focus()
		if not skin.failure.is_empty(): return skin.failure
	# Leave CX's resources attached. Only presented() can publish the next
	# picker. Hiding the input controls also cancels a held stock button.
	skin.alloy_pick = Callable()
	panel.shortcut_input_admitted = false
	panel.hide()
	return ""

static func _can_retain(skin, panel, generation: int, owner: int) -> bool:
	if skin.closed or skin.alloy_view < 0 or skin.alloy_generation != generation or skin.alloy_owner != owner \
			or not is_instance_valid(panel) or skin.panel != panel or panel.native_skin != skin \
			or skin.alloy_view != panel.quickbar_id: return false
	# A hidden custom bar can still own bindings. A hidden stock strip has no view.
	if skin.cx_bar != null: return skin.cx_bar._current()
	return not panel.custom_quickbar() and not panel.quickbar_hidden

static func sync(ui, world, generation: int) -> String:
	if not is_instance_valid(ui) or ui.closed or not ui.presentation_enabled or not is_instance_valid(ui.desktop):
		return release(ui, generation)
	var desktop = ui.desktop
	var skin = desktop.quickbar_frame
	var panel = desktop.quickbar
	if desktop.closed or not is_instance_valid(skin) or skin.closed or panel.quickbar_id < 0:
		return release(ui, generation)
	if desktop.generation != generation or desktop.actor_id != world.controlled_id or desktop.area_id != world.area_id:
		return release(ui, generation)
	if not skin.failure.is_empty(): return skin.failure
	if skin.alloy_view >= 0 and (skin.alloy_generation != generation or skin.alloy_owner != desktop.actor_id):
		return "Alloy quickbar outlived its controlled player"
	if not panel.layout_fixture:
		var flags: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_flags", generation, desktop.actor_id)
		if not flags is int: return str(flags)
		panel.apply_cx_flags(flags)
	var custom: bool = panel.custom_quickbar()
	if skin.alloy_view >= 0 and ((skin.cx_bar != null) != custom or (custom and skin.alloy_view != panel.quickbar_id)):
		var error := release(ui, generation)
		if not error.is_empty(): return error
	if custom:
		if not is_instance_valid(panel.key_bindings) or not panel.key_bindings.bindings_ready:
			return release(ui, generation)
		if panel.rows.size() != 36 or panel.buttons.size() != 36: return "Incomplete CX quickbar slot owners"
		for row in panel.rows:
			if row.itemIcon and not ui.inventory.icon_tables_ready(): return release(ui, generation)
		if skin.cx_bar == null: skin.cx_bar = CxQuickbar.new(desktop)
		return skin.cx_bar.sync(generation)
	if panel.quickbar_hidden:
		var closed := release(ui, generation)
		if closed.is_empty(): panel.admit_shortcuts()
		return closed
	var page: int = panel.shown_page
	if page < 0 or page >= 3 or panel.rows.size() != 36 or panel.buttons.size() != 12:
		return "Invalid Alloy quickbar page or shortcut count"
	for index in panel.buttons:
		if index < page * 12 or index >= (page + 1) * 12: return "Outdated Alloy quickbar shortcut"
		if panel.rows[index].get("itemIcon", false) and not ui.inventory.icon_tables_ready():
			return release(ui, generation)
	var owner: int = desktop.actor_id
	var view: int = panel.quickbar_id
	var size := Vector2i(panel.get_viewport().get_visible_rect().size.round())
	var result := ""
	if skin.alloy_view != view or skin.alloy_page != page or skin.alloy_viewport != size or skin.alloy_font != skin.dialog_font:
		result = ClassDB.class_call_static(BACKEND, &"quickbar_open", generation, owner, view, page, size.x, size.y, skin.dialog_font)
		if not result.is_empty(): return result
		QuickbarIcons.release(desktop)
		skin.alloy_view = view
		skin.alloy_owner = owner
		skin.alloy_generation = generation
		skin.alloy_page = page
		skin.alloy_viewport = size
		skin.alloy_font = skin.dialog_font
		skin.alloy_pick = Callable()
		result = ClassDB.class_call_static(BACKEND, &"quickbar_origin", generation, owner, view, -1, -1)
		if not result.is_empty(): return result
		var rect: Variant = ClassDB.class_call_static(BACKEND, &"quickbar_bounds", generation, owner, view, -1)
		if not rect is Rect2: return str(rect)
		if not rect.has_area(): return "Missing CX quickbar extent"
		skin.place_alloy_bank(rect)
	for index in panel.buttons:
		var row: Dictionary = panel.rows[index]
		var button = panel.buttons[index]
		var clip := "up"
		match button.get_draw_mode():
			BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: clip = "down"
			BaseButton.DRAW_HOVER: clip = "hilite"
		var caption: String = button.shortcut_caption if panel.quickbar_labels_always or not row.empty else ""
		result = ClassDB.class_call_static(BACKEND, &"quickbar_button", generation, owner, view, index, clip,
				caption, Numbers.text(row.uses, ""), int(row.enabled or row.empty))
		if not result.is_empty(): return result
		result = QuickbarIcons.sync(desktop, generation, owner, view, index, row)
		if not result.is_empty(): return result
	return ""

# New and recycled models have no authoritative hit bounds until CX has
# composed their attachments. Only publish input for the view it presented.
static func presented(ui, generation: int, pixel: Callable) -> String:
	if not is_instance_valid(ui) or not is_instance_valid(ui.desktop): return ""
	var desktop = ui.desktop
	var skin = desktop.quickbar_frame
	if not is_instance_valid(skin) or skin.alloy_view < 0: return ""
	var panel = desktop.quickbar
	if skin.alloy_generation != generation or skin.alloy_view != panel.quickbar_id \
			or skin.alloy_page != panel.shown_page or skin.alloy_owner != desktop.actor_id:
		return "Changed Alloy quickbar owner during presentation"
	if skin.cx_bar != null: return skin.cx_bar.presented()
	var owner: int = skin.alloy_owner
	var view: int = skin.alloy_view
	var local: Transform2D = panel.cells.get_global_transform_with_canvas().affine_inverse()
	for index in panel.buttons:
		var button = panel.buttons[index]
		# The input control anchors its existing tooltip and drag actions to
		# native geometry. Only a CX panel hit can activate the shortcut.
		var bounds: Variant = ClassDB.class_call_static(BACKEND, &"quickbar_bounds", generation, owner, view, index)
		if not bounds is Rect2: return str(bounds)
		button.position = local * bounds.position
		button.size = bounds.size
	if not skin.alloy_pick.is_valid(): skin.alloy_pick = _pick.bind(desktop, pixel)
	panel.admit_shortcuts()
	return ""

static func _pick(point: Vector2, desktop, pixel: Callable) -> int:
	var skin = desktop.quickbar_frame
	if desktop.closed or skin.closed or not skin.layout_ready or not skin.panel.is_visible_in_tree() \
			or not skin.panel.shortcut_input_admitted or skin.panel.get_window().mode == Window.MODE_MINIMIZED \
			or desktop.generation != skin.alloy_generation or desktop.actor_id != skin.alloy_owner \
			or skin.panel.quickbar_id != skin.alloy_view or skin.panel.shown_page != skin.alloy_page: return -1
	var at: Vector2i = pixel.call(point)
	if at.x < 0: return -1
	var answer: Variant = ClassDB.class_call_static(BACKEND, &"quickbar_pick", skin.alloy_generation, skin.alloy_owner, skin.alloy_view, at.x, at.y)
	if not answer is int:
		skin.failure = "CX quickbar pick failed: " + str(answer)
		return -1
	return answer
