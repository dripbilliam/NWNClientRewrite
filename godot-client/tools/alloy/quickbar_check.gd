extends RefCounted
## Live DensePerf. Observe the installed wizard's three banks without firing
## a shortcut, writing settings or moving the desktop pointer.

static func _modifier(bar, key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = pressed
	bar._input(event)

static func _hide(bar, hidden: bool) -> void:
	bar.set_quickbar_extras(bar.quickbar_hover_bind, bar.quickbar_spacing, hidden,
		bar.quickbar_hidden_bindings, bar.quickbar_show_compass)

static func _wait_panel(check, world, visit: Dictionary, page: int) -> Dictionary:
	var before: int = check.session._alloy_renderer.stats().presents
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return {}
		var state: Dictionary = check.session._alloy_renderer.stats()
		var bar: Variant = state.get("quickbar")
		if state.presents < before + 2 or state.generation != visit.generation or state.get("partyPanel") == null: continue
		if page < 0:
			if bar == null and state.partyPanel.issued != null: return state
		elif bar is Dictionary and bar.page == page and bar.presents >= 2 and bar.issued != null:
			return state
	return {}

static func _custom(check, world, visit: Dictionary, banks: int, side: bool) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var skin = desktop.quickbar_frame
	var before: int = check.session._alloy_renderer.stats().presents
	var state := {}
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Changed visit during a CX quickbar test"
		state = check.session._alloy_renderer.stats()
		var current: Variant = state.get("cxBar")
		if state.presents >= before + 2 and current is Dictionary and current.presents >= 2 and current.active \
				and current.visible and current.strips == banks and current.side == side and current.types.get("Icon", 0) > 0:
			break
		if frame == 149: return "CX quickbar was not recorded " + str(current)
	var native: Dictionary = state.cxBar
	if state.get("quickbar") != null or not native.nativeSkin or not native.atlas or native.cmds <= 0 \
			or native.vertices <= 0 or native.owner != world.controlled_id or native.view != bar.quickbar_id \
			or native.types.get("Skin", 0) <= 0 or native.types.get("Text", 0) <= 0 \
			or native.slots != banks * 12 or not bar.is_visible_in_tree() or not bar.shortcut_input_admitted \
			or bar.buttons.size() != 36 or skin.cx_bar == null or not skin.bank_surfaces.is_empty() \
			or is_instance_valid(skin.assets) or bar.retained_item_icons or is_instance_valid(bar.hover_bind_button):
		return "Missing CX quickbar window or retained Godot owner " + str(native)
	var hits := []
	for index in bar.buttons:
		var button = bar.buttons[index]
		if is_instance_valid(button.image) or is_instance_valid(button.secondary_image) or is_instance_valid(button.caption) \
				or is_instance_valid(button.counter) or button.get_child_count() or not button.text.is_empty():
			return "Duplicate custom quickbar slot renderer " + str(index)
		if button.is_visible_in_tree():
			if not button.call(&"_has_point", button.size * 0.5):
				return "CX quickbar missed slot %d at %s, %s" % [index, button.get_global_rect(), native]
			hits.append(index)
	if hits.size() != native.slots: return "Wrong number of live CX buttons " + str(hits)
	visit.get_or_add("cxQuickbar", []).append({"hud":native, "hits":hits, "legacy":false})
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var bar = check.session.gameplay_ui.desktop.quickbar
	var saved := [bar.quickbar_bank_count, bar.quickbar_side_by_side, bar.quickbar_scale, bar.quickbar_lock_slots,
		bar.quickbar_position_locked, bar.quickbar_position, bar.quickbar_positions.duplicate(), bar.quickbar_labels_always]
	var extras := [bar.quickbar_hover_bind, bar.quickbar_spacing, bar.quickbar_hidden, bar.quickbar_hidden_bindings, bar.quickbar_show_compass]
	var issue := ""
	# Exercise view changes through the ordinary game settings API. Leave
	# the preference file and server-owned shortcut assignments untouched.
	for banks in [1, 3, 2]:
		bar.set_quickbar_layout(banks, banks == 2, 0.85 if banks == 2 else 1.0, false, false, Vector2(-1,-1), {}, true)
		bar.set_quickbar_extras(false, 2.0, false, false, false)
		issue = await _custom(check, world, visit, banks, banks == 2)
		if not issue.is_empty(): return issue
	var id := int(bar.quickbar_id)
	bar.set_quickbar_layout(1, false, 1.0, false, true, Vector2(-1,-1), {}, true)
	bar.set_quickbar_extras(false, 0.0, false, false, false)
	if (await _wait_panel(check, world, visit, 0)).is_empty(): return "Missing stock view after CX settings change"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_bar_bounds", visit.generation, world.controlled_id, id, -1)
	if not stale is String or stale.is_empty(): return "Accepted retired CX custom controls"
	issue = await _stock(check, world, visit)
	if not check._same_visit(world, visit): return "Changed owner during quickbar tests"
	bar.set_quickbar_layout.callv(saved)
	bar.set_quickbar_extras.callv(extras)
	if not issue.is_empty(): return issue
	if bar.custom_quickbar() and not bar.quickbar_hidden:
		issue = await _custom(check, world, visit, bar.quickbar_bank_count, bar.quickbar_side_by_side)
	return issue

static func _stock(check, world, visit: Dictionary) -> String:
	var desktop = check.session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var skin = desktop.quickbar_frame
	if not bar.alloy_quickbar or bar.quickbar_id < 0 or bar.quickbar_hidden or bar.rows.size() != 36 \
			or not bar.shortcut_input_admitted or not bar.is_visible_in_tree():
		return "No live native quickbar input for the installed wizard"
	if bar.retained_item_icons or bar.admission_check.is_valid() or not bar.textures.is_empty() \
			or not bar.secondary_textures.is_empty() or not bar.pages.is_empty() or is_instance_valid(skin.assets) \
			or is_instance_valid(skin.stock_background) or is_instance_valid(skin.endcaps) or is_instance_valid(skin.item_icon_host) \
			or not skin.models.is_empty() or not skin.art_keys.is_empty() or not skin.jobs.is_empty():
		return "Legacy quickbar preparation or controls still connected"
	for bank in skin.bank_surfaces.values():
		if is_instance_valid(bank.backdrop) or is_instance_valid(bank.icon_host):
			return "Quickbar artwork still attached to the input layer"
	var first := int(bar.shown_page)
	var pages := []
	var total_icons := 0
	var scene := 0
	if first != 0 or bar.page != 0: return "Unexpected held quickbar modifier before check"
	for page in [0, 1, 2]:
		if page != 0: _modifier(bar, KEY_SHIFT if page == 1 else KEY_CTRL, true)
		var state: Dictionary = await _wait_panel(check, world, visit, page)
		if state.is_empty(): return "Quickbar page %s did not reach the GUI pass" % page
		var panel: Dictionary = state.quickbar
		if state.partyPanel.issued != null or panel.issued < 12 or panel.owner != world.controlled_id \
				or panel.view != bar.quickbar_id or panel.camera == 0 or panel.scene == 0 \
				or (scene != 0 and scene != panel.scene) or panel.buttons.size() != 12 or bar.buttons.size() != 12:
			return "Invalid quickbar ownership or submission " + str(panel)
		scene = panel.scene
		var hits := []
		var keys := 0
		var counts := 0
		for row in panel.buttons:
			var index := int(row.index)
			var slot = bar.buttons.get(index)
			if index / 12 != page or not is_instance_valid(slot) or not slot.is_visible_in_tree() \
					or is_instance_valid(slot.image) or is_instance_valid(slot.secondary_image) or is_instance_valid(slot.counter) \
					or is_instance_valid(slot.caption) or not slot.text.is_empty() or slot.size.x <= 0 \
					or not slot.call(&"_has_point", slot.size * 0.5) \
					or slot.call(&"_has_point", slot.get_global_transform_with_canvas().affine_inverse() * Vector2.ZERO):
				return "Inactive CX slot or duplicate Godot owner %d, page %d, presents %d, control %s" % [index, page, panel.presents, slot]
			var binding: Dictionary = bar.rows[index]
			if row.enabled != (binding.enabled or binding.empty) or row.clip not in ["up", "hilite", "down"]:
				return "Incorrect quickbar state " + str(row)
			var expected: String = slot.shortcut_caption if bar.quickbar_labels_always or not binding.empty else ""
			if row.caption != expected: return "Incorrect label for quickbar input " + str(index)
			if not row.caption.is_empty():
				if not row.keyVertices: return "Missing key glyphs " + str(row)
				keys += 1
			if not row.count.is_empty():
				if not row.countVertices: return "Missing use glyphs " + str(row)
				counts += 1
			hits.append(index)
		if panel.icons.layers < panel.icons.count: return "Missing quickbar icon layers"
		total_icons += int(panel.icons.count)
		pages.append({"page":page, "issued":panel.issued, "hits":hits, "keys":keys, "counts":counts, "icons":panel.icons})
		if page != 0: _modifier(bar, KEY_SHIFT if page == 1 else KEY_CTRL, false)
		if bar.shown_page != first: return "Shortcut did not follow modifier release"
	if total_icons <= 0: return "No installed shortcuts reached CX"
	var view := int(bar.quickbar_id)
	_hide(bar, true)
	var hidden: Dictionary = await _wait_panel(check, world, visit, -1)
	if not check._same_visit(world, visit): return "Changed visit while retiring the bar"
	if hidden.is_empty() or bar.is_visible_in_tree(): return "Quickbar survived hiding"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"quickbar_bounds", visit.generation, world.controlled_id, view, -1)
	if not stale is String or stale.is_empty(): return "Accepted a retired quickbar"
	bar.set_shown_page(first)
	_hide(bar, false)
	var restored: Dictionary = await _wait_panel(check, world, visit, first)
	if restored.is_empty() or not bar.is_visible_in_tree() or not bar.shortcut_input_admitted \
			or restored.quickbar.scene == scene or restored.quickbar.view != bar.quickbar_id or restored.quickbar.issued < 12:
		return "Quickbar failed to reattach"
	visit.partyOnly = hidden.partyPanel
	visit.quickbar = {"view":view, "pages":pages, "icons":total_icons, "godotArt":false,
		"restored":restored.quickbar.scene, "retired":scene, "partyOnly":hidden.partyPanel.issued}
	return ""
