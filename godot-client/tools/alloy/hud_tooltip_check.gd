extends RefCounted

## Use the ordinary viewport, router delay and live inventory receipts. No item
## button is pressed. The enclosing live visit owns the deadline and cancellation.
const Tips := preload("res://tools/alloy/party_tooltip_check.gd")
const MapLayout := preload("res://systems/native_data/area_map_layout.gd")
const Caption := preload("res://systems/native_data/popup_caption_state.gd")

static func run(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1": return ""
	var ui = check.session.gameplay_ui
	var skin = ui.desktop.map_frame
	var button: Button = skin.buttons.get("upbutton")
	if not check._same_visit(world, visit) or not is_instance_valid(button) \
			or skin.alloy_view != visit.map.view or not skin.display_ready():
		return "Missing current map zoom control for tooltip check"
	var text: String = ui.text.raw({"strRef":MapLayout.TOOLTIPS.upbutton})
	var caption := Caption.encoded(text)
	if not caption.ready or text.is_empty() or button.tooltip_text != text:
		return "Map zoom tooltip disagrees with the installed string table"
	return await _hover(check, world, visit, button, "label", caption.bytes)

static func run_inventory(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1": return ""
	var ui = check.session.gameplay_ui
	var owner = ui.inventory
	if not check._same_visit(world, visit) or owner.displayed_owner() != world.controlled_id \
			or owner.ui.wanted or not owner.ui.active_item_drag().is_empty() or ui.desktop.area_map.wanted:
		return "Inventory tooltip check requires the current idle player HUD"
	var prior: bool = owner.item_comparison_enabled
	owner.set_item_comparison_enabled(false)
	ui.toggle_inventory()
	var issue := await _items(check, world, visit, owner)
	if is_instance_valid(owner) and not owner.closed:
		owner.set_item_comparison_enabled(prior)
		if check._same_visit(world, visit) and owner.ui.wanted:
			ui.toggle_inventory()
			if owner.ui.wanted and issue.is_empty(): return "Inventory remained open after tooltip check"
	return issue

static func _items(check, world, visit: Dictionary, owner) -> String:
	var results: Dictionary = visit.get_or_add("hudTooltips", {})
	results.item = {"waiting":"live inventory"}
	while check.is_processing() and not check.session.closing:
		await RenderingServer.frame_post_draw
		if check.session.closing or not check.is_processing(): return ""
		if not check._same_visit(world, visit) or owner != check.session.gameplay_ui.inventory \
				or owner.closed or not owner.ui.wanted or owner.displayed_owner() != world.controlled_id:
			return "Lost controlled inventory during tooltip check"
		if not owner.ui.is_visible_in_tree() or owner.views.is_empty() or owner.ui.buttons.is_empty(): continue
		var button = _item_button(owner, false)
		if button == null: return "No visible disclosed inventory caption"
		var issue := await _hover(check, world, visit, button, "item", button.row.tooltip.nativeRawBytes)
		if not issue.is_empty() or check.session.closing or not check.is_processing(): return issue
		owner.set_item_comparison_enabled(true)
		var compared = _item_button(owner, true)
		if compared == null:
			results.comparison = {"available":false,"visibleCandidates":owner.ui.buttons.size()}
			return ""
		return await _hover(check, world, visit, compared, "comparison", compared.row.tooltip.nativeRawBytes)
	return ""

static func _item_button(owner, compare: bool):
	for button in owner.ui.buttons.values():
		if not is_instance_valid(button) or not button.is_visible_in_tree() or not button.current() \
				or button.row.get("channel") not in ["I","R"] or button.disabled or not button.size.is_finite() \
				or not button.get_global_rect().has_area(): continue
		var raw: Variant = button.row.get("tooltip", {}).get("nativeRawBytes")
		if not raw is PackedByteArray or raw.is_empty(): continue
		if compare and not owner.item_tooltips.content(button).has("comparison"): continue
		return button
	return null

static func _hover(check, world, visit: Dictionary, button: Button, model: String, raw: PackedByteArray) -> String:
	var session = check.session
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var ui = session.gameplay_ui
	var party = ui.desktop.party
	var tips = ui.inventory.item_tooltips
	var router = tips.router
	var result := {"waiting":"hover","submitted":0,"cleared":0}
	visit.get_or_add("hudTooltips", {})[model] = result
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	if not router.alloy_bound() or not tips.controls.has(button.get_instance_id()) \
			or not button.get_meta("native_tooltip_managed",false) or not button.get_tooltip(button.size * 0.5).is_empty():
		return "Missing exclusive router admission for " + model
	var initial: Dictionary = renderer.stats()
	var previous: int = initial.presents
	var scene: int = initial.partyPanel.scene
	Tips._move(window, point)
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if session.closing or not check.is_processing(): return ""
		if not check._same_visit(world, visit) or renderer != session._alloy_renderer or ui != session.gameplay_ui \
				or not is_instance_valid(button) or not button.is_visible_in_tree() or not is_instance_valid(tips) \
				or tips.closed or tips.router != router or not router.alloy_bound():
			return "HUD tooltip owner changed for " + model
		if not Tips._godot_clear(tips) or is_instance_valid(tips.plate) or is_instance_valid(tips.source) \
				or is_instance_valid(tips.comparison_panel) or is_instance_valid(tips.layer):
			return "Godot tooltip preparation or drawing active for " + model
		var state: Dictionary = renderer.stats()
		var panel: Variant = state.get("partyPanel")
		if state.generation != visit.epoch or state.faults != 0 or not panel is Dictionary or panel.scene != scene \
				or panel.owner != world.controlled_id or not panel.capture or not panel.has("tooltip"):
			return "Lost native HUD during tooltip check for " + model
		if state.presents <= previous: continue
		previous = state.presents
		var input: Dictionary = party.active_alloy_tooltip_input()
		var native: Variant = panel.tooltip
		if result.submitted == 2:
			if router.displayed.get("control") == button or not input.is_empty() or native != null:
				if result.cleared > 0: return "Dismissed tooltip was restored for " + model
				continue
			result.cleared += 1
			if result.cleared < 2: continue
			result.erase("waiting")
			result.success = true
			print("ALLOY live • HUD tooltip • ", model, " • ", result)
			return ""
		if window.gui_get_hovered_control() != button: return "Viewport missed live tooltip target " + model
		if input.is_empty(): continue
		if input.has("error"): return input.error
		var shown: Dictionary = router.displayed
		if shown.get("control") != button or shown.get("controller") != tips or input.source_id != shown.owner \
				or input.point != Vector2(Vector2i(point)) or input.model != model:
			return "Unexpected HUD tooltip source or pointer " + model
		if model == "comparison":
			if not shown.has("comparison") or input.secondary.is_empty() or not input.primary.hex_encode().contains(raw.hex_encode()):
				return "Missing real inventory comparison columns"
			for entry in shown.comparison.equipped:
				var name: PackedByteArray = entry.name.get("nativeRawBytes", PackedByteArray())
				if not name.is_empty() and not input.secondary.hex_encode().contains(name.hex_encode()):
					return "Comparison omitted a disclosed equipped caption"
		elif input.primary != raw or not input.secondary.is_empty():
			return "Incorrect original caption bytes for " + model
		result.waiting = "native text submission"
		if native == null: continue
		if native.model != model or native.bytes != input.primary.size() or native.scene in [0, scene] \
				or (native.comparison != null) != (model == "comparison"):
			return "Incorrect CX tooltip owner or byte count for " + model
		if not native.atlas or native.vertices <= 0 or native.issued < 2: continue
		if model == "comparison":
			var second: Dictionary = native.comparison
			if second.scene in [0, scene, native.scene] or second.bytes != input.secondary.size():
				return "Invalid CX comparison text owner"
			if second.vertices <= 0: continue
			result.secondary = second
		if result.submitted > 0 and result.scene != native.scene: return "Still-hovered tooltip was replaced"
		result.merge({"scene":native.scene,"bytes":native.bytes,"vertices":native.vertices,"godot":false}, true)
		result.submitted += 1
		if result.submitted == 2:
			result.waiting = "dismissal"
			Tips._move(window, Vector2(8,8))
	return ""
