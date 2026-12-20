extends RefCounted
## Loopback DensePerf only. Use the visible party HUD control on each side
## of travel. Do not create notes, reveal tiles or synthesize a map view.

static func _button(party) -> Button:
	for action in party.actions:
		if action.id == "map":
			var button: Button = party.action_buttons.get(int(action.index))
			if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
				return button
	return null

static func _activate(party, button: Button) -> void:
	if not party.alloy_party:
		button.pressed.emit()
		return
	# Route both button edges through the real client viewport and CX pick.
	# The system cursor and other windows are untouched.
	var hover := InputEventMouseMotion.new()
	hover.position = button.get_global_transform_with_canvas() * (button.size * 0.5)
	hover.global_position = hover.position
	button.get_viewport().push_input(hover, true)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = hover.position
		event.global_position = hover.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		button.get_viewport().push_input(event, true)

static func run(check, world, visit: Dictionary, suffix := ".map.png") -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var panel = desktop.area_map
	var skin = desktop.map_frame
	var scope := [visit.epoch, visit.area_id, world.controlled_id]
	var prior: int = panel.view_id
	var result := {"success": false, "scope": scope, "prior_view": prior, "waiting": "HUD button"}
	visit.map = result
	var opened := false
	var presented := 0
	var until := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < until:
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(desktop) or desktop != session.gameplay_ui.desktop \
				or not is_instance_valid(panel) or panel != desktop.area_map or not is_instance_valid(skin) or skin != desktop.map_frame:
			return "World or UI changed during map check"
		if not skin.failure.is_empty(): return "Map artwork failed • " + skin.failure
		var button := _button(desktop.party)
		if not opened:
			if button == null or skin.scope() != scope: continue
			if panel.wanted or panel.visible: return "Map was already open before HUD input"
			_activate(desktop.party, button)
			if not panel.wanted: return "HUD map button did not open the map"
			opened = true
			result.waiting = "native map frame"
			continue
		if not panel.wanted or skin.scope() != scope or skin.context != scope or panel.view_id <= prior or panel.view_id != desktop.map_view:
			return "Map view did not belong to the current area and actor"
		var board = panel.board
		if button == null or not board.is_visible_in_tree() or not skin.display_ready() or not board.native_view:
			continue
		if board.columns != 10 or board.rows != 10 or board.cells.size() != 100:
			return "Unexpected DensePerf map dimensions"
		result.waiting = "exploration and tile art"
		var explored: Array = desktop.actor().get("playerState", {}).get("mapExploration", {}).get(str(visit.area_id), [])
		var bank: Dictionary = board.tile_banks.get(board.zoom, {})
		if board.explored != explored or bank.is_empty() or not board.art.has(int(board.controls.get("player", -1))):
			continue
		var tiles := 0
		var revealed := 0
		for i in mini(explored.size(), board.cells.size()):
			if int(explored[i]) == 1:
				revealed += 1
				if bank.has(int(board.cells[i])):
					tiles += 1
		result.explored = revealed
		result.tiles = tiles
		if tiles == 0 or tiles != revealed: continue
		result.waiting = "player marker"
		var actor: Dictionary = session.keyboard_context()
		if actor.get("id") != scope[2] or board.point.size() != 2: continue
		var p: Vector3 = actor.position
		var expected := Vector2(p.x / 10.0 - 5.0, p.y / 10.0 - 5.0) * 0.16
		if Vector2(board.point[0], board.point[1]).distance_to(expected) > 0.0001: continue
		var marker: Vector2 = board.get_global_transform() * board.center(board.point)
		if not panel.scroll.get_global_rect().has_point(marker): continue
		# Newly loaded tile art becomes visible on the following draw.
		presented += 1
		if presented < 2: continue
		var image: Image = session.root.get_texture().get_image()
		if image == null or image.is_empty() or image.save_png(str(session.args.report).trim_suffix(".json") + suffix) != OK:
			return "Map capture failed"
		result.merge({"view": panel.view_id, "marker": true, "zoom": board.zoom})
		_activate(desktop.party, button)
		result.viewportClick = desktop.party.alloy_party
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(panel) or panel.visible or panel.wanted \
				or not is_instance_valid(skin) or skin.scope() != scope or not skin.pending.is_empty() or not skin.overlays.is_empty():
			return "Map did not close cleanly"
		result.erase("waiting")
		result.success = true
		print("DENSE_RENDER • map • ", result)
		return ""
	return "Timed out waiting for the current DensePerf map %s" % result
