extends RefCounted
## The ordinary DensePerf HUD after closing the area map. All pointer events
## stay in this viewport. The live check owns cancellation and the deadline.
const PartyLayout = preload("res://systems/native_data/party_bar_layout.gd")
const Bubbles = preload("res://systems/native_data/radial_text.gd")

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
	return is_instance_valid(router) and router.alloy_bound() and tips.get_child_count(true) == 0 \
		and "display_control" not in tips and "display_comparison" not in tips and "comparison_panel" not in tips \
		and "plate" not in tips and "source" not in tips and "layer" not in tips and "plain_panel" not in router \
		and not tips.has_method("prepare") and not router.has_method("show_content")

static func _native_card(desktop, card: Control) -> bool:
	var party = desktop.party
	var layout = desktop.party_frame
	if not is_instance_valid(card) or card.get_class() != "Control" or not card.has_node("Box/Portrait") \
			or not is_instance_valid(layout) or party.native_skin != layout or layout.panel != party \
			or not layout.layout_ready or not layout.failure.is_empty() or layout.tooltips != desktop.owner_ui.inventory.item_tooltips:
		return false
	for field in ["alloy_party", "art", "art_error", "art_notice"]:
		if field in party: return false
	for field in ["frame", "assets", "models", "jobs", "static_art_keys", "layout_models"]:
		if field in layout: return false
	for child in card.find_children("*", "Node", true, false):
		if child is BaseButton:
			if child.get_class() != "BaseButton" or child.get_child_count(true) != 0: return false
		elif child.get_class() != "Control" or child.name not in [&"Box", &"Actions"]:
			return false
	return card.get_node("Box/Portrait") is BaseButton

static func run(check, visit: Dictionary) -> String:
	var ui = check.session.gameplay_ui
	var party = ui.desktop.party
	var results := {}
	visit.partyTooltips = results
	for action in party.actions:
		var row: Array = PartyLayout.ACTIONS[action.id]
		var control: BaseButton = party.action_buttons[action.index]
		var issue := await _hover(check, visit, control, row[0], ui.text.raw({"strRef":int(row[2])}))
		if not issue.is_empty() or check.session.closing or not check.is_processing(): return issue
	var player: Dictionary = party.rows[0]
	if player.canLevelUp and OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") == "1":
		var level: BaseButton = party.cards[player.entryId].get_node("Box/Level")
		return await _hover(check, visit, level, "ctl_btn_pb_lvlup", ui.text.raw({"strRef":0x209a}))
	var portrait: BaseButton = party.cards[player.entryId].get_node("Box/Portrait")
	var caption := str(player.label)
	if player.health is Dictionary: caption += " %d/%d" % [player.health.current, player.health.maximum]
	return await _hover(check, visit, portrait, "pb_portrait", caption)

static func _hover(check, visit: Dictionary, button: BaseButton, model: String, label: String) -> String:
	var session = check.session
	var renderer = session._alloy_renderer
	var world = session.world
	var window: Window = session.root
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var party = desktop.party
	var tips = desktop.party_frame.tooltips
	var result := {"success":false, "waiting":"clear prior hover", "model":model,
		"owner":party.actor_id, "triggered":false, "submitted":0, "cleared":0}
	visit.partyTooltips[model] = result
	if not check._same_visit(world, visit) or "alloy_party" in party or not is_instance_valid(button) \
			or button.get_class() != "BaseButton" or button.get_child_count(true) != 0 or tips != ui.inventory.item_tooltips \
			or not is_instance_valid(tips) or tips.closed or not is_instance_valid(tips.router) \
			or button.get("model_name") != model or not button.get("bounds_ready") \
			or label.is_empty() or button.tooltip_text != label or not button.get_meta("native_tooltip_managed", false):
		return "Missing current party button or localized tooltip for " + model
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	if not button.call(&"_has_point", button.size * 0.5) or button.call(&"_get_tooltip", button.size * 0.5) != "":
		return "Party control requires CX hit and no engine tooltip for " + model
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
				or not party.is_ancestor_of(button) or not is_instance_valid(tips) or tips.closed:
			return "Party tooltip lost its owner or the map reopened"
		var stats: Dictionary = renderer.stats()
		var panel: Variant = stats.get("partyPanel")
		# The tooltip trial needs a visible client. An unrelated minimize
		# interrupts the trial even if CX retained the last scene correctly.
		if window.mode == Window.MODE_MINIMIZED and stats.get("generation") == visit.generation and stats.get("faults") == 0:
			result.windowInterruption = {"mode":window.mode, "stage":result.waiting, "presents":stats.get("presents"),
				"previous":previous, "surfaceVisible":stats.get("surfaceVisible"), "scene":scene,
				"retained":panel is Dictionary and panel.get("scene") == scene and panel.get("owner") == world.controlled_id}
			return "Window minimized during party tooltip " + model + " " + str(result.windowInterruption)
		if stats.get("generation") != visit.generation or stats.get("faults") != 0 or not panel is Dictionary \
				or panel.scene != scene or panel.owner != world.controlled_id or not panel.capture or not panel.has("tooltip"):
			# Keep the last successful owner and the admission gates at the failing
			# draw. A missing stats reply and a retired panel both read as null.
			result.ownerFailure = {"expected": scene, "priorPresent": previous,
				"reported": stats.has("partyPanel"), "presents": stats.get("presents"),
				"generation": stats.get("generation"), "faults": stats.get("faults"),
				"window": window.visible, "mode": window.mode, "presentation": ui.presentation_enabled,
				"admitted": ui.presentation_admitted, "suspended": ui.gui_suspended,
				"desired": world.desired.has(world.controlled_id), "view": party.view_id,
				"available": not party.rows.is_empty() and party.rows[0].available,
				"shown": party.is_visible_in_tree(), "pending": party.art_pending,
				"layout": desktop.party_frame.layout_ready, "layoutFailed": not desktop.party_frame.failure.is_empty()}
			if panel is Dictionary:
				result.ownerFailure.panel = {"scene": panel.get("scene"), "owner": panel.get("owner"),
					"capture": panel.get("capture"), "tooltipField": panel.has("tooltip")}
			return "Invalid CX scene during party tooltip " + model + " " + str(result.ownerFailure)
		if stats.presents <= previous: continue
		previous = stats.presents
		var info: Dictionary = party.active_alloy_tooltip()
		var shown: Dictionary = tips.router.displayed
		var native: Variant = panel.tooltip
		if not _godot_clear(tips): return "Godot tooltip displayed while checking " + model
		if button.tooltip_text != label:
			return "Party label changed on %s from '%s' to '%s'" % [model, label, button.tooltip_text]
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
				print("ALLOY live • native tooltip • ", model, " • ", result.bubble)
				return ""
			result.waiting = "normal hover trigger"
			hovering = true
			_move(window, point)
			continue
		if window.gui_get_hovered_control() != button:
			var actual := window.gui_get_hovered_control()
			result.miss = {"hovered":str(actual.get_path()) if actual else "", "point":str(point),
				"rect":str(button.get_global_rect()), "pointer":str(window.get_mouse_position()),
				"native":party.alloy_party_pick.call(party.actor_id, point), "focused":window.has_focus()}
			return "Viewport hover missed the native control " + model + " " + str(result.miss)
		if info.is_empty():
			if result.triggered or native != null: return "CX tooltip disagrees with router selection"
			continue
		if shown.get("control") != button or shown.get("owner") != button.get_instance_id() \
				or not shown.get("alloy_party",false) or shown.has("rich") or shown.has("comparison") \
				or info.model != model or info.label != label or info.below or info.point != Vector2(Vector2i(point)):
			return "Incorrect party tooltip ownership, raw label or trigger point " + str(info)
		result.triggered = true
		result.waiting = "submitted native bubble and text"
		if native == null:
			if result.submitted > 0: return "CX lost an active party tooltip"
			continue
		if not native is Dictionary or native.model != model or native.scene == 0 or native.scene == panel.scene \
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
