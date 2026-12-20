extends RefCounted
## The ordinary DensePerf HUD after closing the area map. All pointer events
## stay in this viewport. The live check owns cancellation and the deadline.
const MapCheck = preload("res://tools/custom-renderer/live_map_check.gd")
const Bubbles = preload("res://systems/native_data/radial_text.gd")
const MODEL := "pb_but_map"

static func _move(window: Window, point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	window.push_input(motion, true)

static func dismiss(check) -> void:
	var window: Window = check.session.root
	_move(window, window.get_visible_rect().get_center())

static func _godot_clear(tips) -> bool:
	var router = tips.router
	return tips.display_control == null and not tips.display_comparison \
		and (not is_instance_valid(tips.plate) or (not tips.plate.visible and tips.plate.caption.get_parsed_text().is_empty())) \
		and (not is_instance_valid(tips.comparison_panel) or not tips.comparison_panel.visible) \
		and (not is_instance_valid(router.plain_panel) or not router.plain_panel.visible)

static func run(check, visit: Dictionary) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var world = session.world
	var window: Window = session.root
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var party = desktop.party
	var tips = desktop.party_frame.frame.tooltips
	var button := MapCheck._button(party)
	var label: String = ui.text.raw({"strRef":0x1b7c})
	var result := {"success":false, "waiting":"clear prior hover", "model":MODEL,
		"owner":party.actor_id, "triggered":false, "submitted":0, "cleared":0}
	visit.partyTooltip = result
	if not check._same_visit(world, visit) or not party.alloy_party or not is_instance_valid(button) \
			or not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router) \
			or button.get("model_name") != MODEL or not button.get("bounds_ready") \
			or label.is_empty() or button.tooltip_text != label or not button.get_meta("native_tooltip_managed", false):
		return "Missing current map button or localized tooltip"
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	if not button.call(&"_has_point", button.size * 0.5) or button.call(&"_get_tooltip", button.size * 0.5) != "":
		return "Map button requires CX hit and no engine tooltip"
	var initial: Dictionary = renderer.stats()
	if not initial.get("partyPanel") is Dictionary: return "Missing CX party scene before tooltip"
	var scene: int = initial.partyPanel.scene
	var previous: int = initial.presents
	var hovering := false
	var leaving := false
	var grace := true
	dismiss(check)
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if session.closing or not check.is_processing(): return ""
		if not check._same_visit(world, visit) or renderer != session._alloy_renderer \
				or not is_instance_valid(ui) or ui != session.gameplay_ui or not is_instance_valid(desktop) \
				or desktop != ui.desktop or not is_instance_valid(party) or party != desktop.party \
				or desktop.area_map.visible or desktop.area_map.wanted or not is_instance_valid(button) \
				or button != MapCheck._button(party) or not is_instance_valid(tips) or tips.closed:
			return "Party tooltip lost its owner or the map reopened"
		var stats: Dictionary = renderer.stats()
		var panel: Variant = stats.get("partyPanel")
		if stats.get("generation") != visit.generation or stats.get("faults") != 0 or not panel is Dictionary \
				or panel.scene != scene or panel.owner != world.controlled_id or not panel.capture or not panel.has("tooltip"):
			return "Invalid CX scene during party tooltip " + str(panel)
		if stats.presents <= previous: continue
		previous = stats.presents
		var info: Dictionary = party.active_alloy_tooltip()
		var shown: Dictionary = tips.router.displayed
		var native: Variant = panel.tooltip
		if not _godot_clear(tips) or button.tooltip_text != label:
			return "Godot tooltip displayed or stale UI label while checking " + MODEL
		if not hovering:
			if window.gui_get_hovered_control() == button or not info.is_empty() or shown.get("alloy_party",false):
				return "Party tooltip remained selected after viewport motion"
			# The presenter may have run before the router on this process pass.
			if native != null:
				if not grace: return "CX retained a dismissed tooltip " + str(native)
				grace = false
				continue
			grace = false
			if leaving:
				result.cleared += 1
				if result.cleared < 2: continue
				result.erase("waiting")
				result.success = true
				print("ALLOY live • party tooltip • ",result)
				return ""
			result.waiting = "normal hover trigger"
			hovering = true
			_move(window, point)
			continue
		if window.gui_get_hovered_control() != button: return "Viewport hover missed the native map control"
		if info.is_empty():
			if result.triggered or native != null: return "CX tooltip disagrees with router selection"
			continue
		if shown.get("control") != button or shown.get("owner") != button.get_instance_id() \
				or not shown.get("alloy_party",false) or shown.has("rich") or shown.has("comparison") \
				or info.model != MODEL or info.label != label or info.below or info.point != Vector2(Vector2i(point)):
			return "Incorrect map tooltip ownership, raw label or trigger point " + str(info)
		result.triggered = true
		result.waiting = "submitted native bubble and text"
		if native == null:
			if result.submitted > 0: return "CX lost an active party tooltip"
			continue
		if not native is Dictionary or native.model != MODEL or native.scene == 0 or native.scene == panel.scene \
				or not Bubbles.BUBBLES.any(func(row): return row[2] == native.bubble):
			return "Unexpected native tooltip scene " + str(native)
		if native.vertices <= 0 or not native.atlas or native.issued < 2:
			if result.submitted > 0: return "CX stopped drawing the active party tooltip"
			continue
		if result.submitted > 0 and (native.scene != result.scene or native.bubble != result.bubble):
			return "CX replaced a still-active party tooltip"
		result.merge({"scene":native.scene,"bubble":native.bubble,"atlas":native.atlas,
			"vertices":native.vertices,"issued":native.issued,"godotDisplayed":false,
			"label":label,"x":info.point.x,"y":info.point.y},true)
		result.submitted += 1
		if result.submitted < 2: continue
		result.waiting = "native dismissal"
		hovering = false
		leaving = true
		grace = true
		dismiss(check)
	return ""
