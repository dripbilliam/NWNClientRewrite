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

static func run(check, world, visit: Dictionary) -> String:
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
