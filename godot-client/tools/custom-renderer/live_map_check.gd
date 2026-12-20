extends RefCounted
## Loopback DensePerf only. Use the visible party HUD control on each side
## of travel. Do not create notes, reveal tiles or synthesize a map view.
const MapLayout = preload("res://systems/native_data/area_map_layout.gd")
const MapFrame = preload("res://systems/native_map_frame.gd")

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

static func _check_native(desktop, scope: Array, state: Dictionary, disclosed: Array[int]) -> String:
	var skin = desktop.map_frame
	var panel = desktop.area_map
	var board = panel.board
	var native: Dictionary = state.mapPanel
	var party: Variant = state.get("partyPanel")
	if state.generation != scope[0] or state.faults != 0 or not party is Dictionary or not party.capture \
			or party.owner != scope[2] or native.owner != scope[2] or native.view != panel.view_id \
			or skin.alloy_view != native.view or native.pixels != board.zoom or native.frame != skin.definition.resource \
			or native.scene in [0, party.scene] or native.board in [0, party.scene, native.scene] \
			or native.camera in [0, party.camera] or native.eye in [0, party.camera, native.camera] \
			or native.player == 0 or native.issued < 1:
		return "Stale or unsubmitted CX map " + str(native)
	if not board.alloy_view or not board.alloy_pick.is_valid() or not board.art.is_empty() or not board.tile_banks.is_empty() \
			or not desktop.map_jobs.is_empty() or not desktop.map_queue.is_empty() or not desktop.map_tile_queued.is_empty() \
			or desktop.map_set_job >= 0 or not desktop.map_definition.is_empty() or is_instance_valid(skin.main_image):
		return "Godot map drawing or asset preparation is still active"
	# The note editor owns its separate controls, including its own close button.
	for request in skin.image_requests.values():
		var image: Object = request.owner.get_ref()
		if not is_instance_valid(image) or not skin.editor.panel.is_ancestor_of(image):
			return "A map image was prepared outside the note editor"
	for model in skin.requested_names:
		if not model in MapFrame.NOTE_MODELS: return "Duplicate map model request " + str(model)
	for model in skin.models:
		if not model in MapFrame.NOTE_MODELS: return "Duplicate map model " + str(model)
	var submitted: Array[int] = []
	for index in native.indices: submitted.append(int(index))
	submitted.sort()
	if submitted != disclosed or native.tiles != disclosed.size() or skin.alloy_explored != board.explored:
		return "CX tiles disagree with the player's exploration %s vs %s" % [submitted, disclosed]
	var pins := 0
	for pin in board.pins:
		if not pin.visible: continue
		var cell := floori(float(pin.position[1]) / 10.0) * int(board.columns) + floori(float(pin.position[0]) / 10.0)
		if pin.scope != scope or pin.viewId != panel.view_id or not cell in disclosed \
				or skin.alloy_pins.get(pin.key) != [pin.type, pin.reference]:
			return "Map pin is outside the current disclosure"
		pins += 1
	if native.pins != pins or skin.alloy_pins.size() != pins: return "Unexpected CX map pins"
	var bars := 0
	for bar in skin.bars:
		if is_instance_valid(bar.texture): return "Godot map panbar artwork still present"
		if bar.visible: bars += 1
	if native.bars != bars: return "Incorrect CX map panbar count"
	for hook in MapLayout.TOOLS:
		var button: Button = skin.buttons.get(hook)
		var model: String = MapLayout.TOOLS[hook]
		if not button or button.get("model") != model or not button.is_visible_in_tree() \
				or skin.frame.button_geometry.has(button.get_instance_id()) \
				or not native.buttons.get(model, "") in ["up", "down", "hilite", "disabled"] \
				or not button.call(&"_has_point", button.size * 0.5):
			return "Missing CX map control hit or clip " + model + " " + str(native)
	return ""

static func run(check, world, visit: Dictionary, suffix := ".map.png") -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var panel = desktop.area_map
	var skin = desktop.map_frame
	var alloy: bool = desktop.party.alloy_party
	var renderer = session._alloy_renderer if alloy else null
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
			if alloy:
				# Leave the HUD button so its tooltip cannot own the final GUI view.
				var away := InputEventMouseMotion.new()
				away.position = session.root.get_visible_rect().get_center()
				away.global_position = away.position
				session.root.push_input(away, true)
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
		if board.explored != explored: continue
		if not alloy and (bank.is_empty() or not board.art.has(int(board.controls.get("player", -1)))):
			continue
		var tiles := 0
		var disclosed: Array[int] = []
		for i in mini(explored.size(), board.cells.size()):
			if int(explored[i]) == 1:
				disclosed.append(i)
				if not alloy and bank.has(int(board.cells[i])):
					tiles += 1
		var state := {}
		if alloy:
			if renderer != session._alloy_renderer: return "Alloy map renderer changed"
			state = renderer.stats()
			if not state.get("mapPanel") is Dictionary or state.mapPanel.presents < 2 or state.mapPanel.issued == null:
				result.waiting = "native map submission"
				continue
			tiles = state.mapPanel.tiles
			var issue := _check_native(desktop, scope, state, disclosed)
			if not issue.is_empty(): return issue
		result.explored = disclosed.size()
		result.tiles = tiles
		if tiles == 0 or tiles != disclosed.size(): continue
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
		result.merge({"view": panel.view_id, "marker": true, "zoom": board.zoom})
		if alloy:
			result.native = state.mapPanel
			_activate(desktop.party, skin.buttons.xbutton)
		else:
			var image: Image = session.root.get_texture().get_image()
			if image == null or image.is_empty() or image.save_png(str(session.args.report).trim_suffix(".json") + suffix) != OK:
				return "Map capture failed"
			_activate(desktop.party, button)
		result.viewportClick = alloy
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(panel) or panel.visible or panel.wanted \
				or not is_instance_valid(skin) or skin.scope() != scope or not skin.pending.is_empty() or not skin.overlays.is_empty():
			return "Map did not close cleanly"
		if alloy:
			# The control event closes synchronously, while the Alloy surface advances
			# on its own present. A Godot post-draw alone does not prove a CX frame.
			var after: Dictionary = renderer.stats()
			while after.presents <= state.presents and Time.get_ticks_msec() < until:
				await RenderingServer.frame_post_draw
				if session.closing: return ""
				if not check._same_visit(world, visit): return "Changed visit while closing map"
				after = renderer.stats()
			result.release = {"before":state.presents, "after":after.presents, "map":after.get("mapPanel"),
				"active_view":skin.alloy_view, "retired_view":skin.alloy_retired_view,
				"party":state.partyPanel.scene, "remaining":after.get("partyPanel", {}) is Dictionary}
			if after.generation != scope[0] or after.faults != 0 or after.presents <= state.presents \
					or after.get("mapPanel") != null or not after.get("partyPanel") is Dictionary \
					or after.partyPanel.scene != state.partyPanel.scene or skin.alloy_view >= 0 \
					or skin.alloy_retired_view != result.view or not skin.alloy_explored.is_empty() or not skin.alloy_pins.is_empty():
				return "CX map did not retire independently of the player panel"
			var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"map_bounds", scope[0], result.view, "ctl_btn_x")
			if not stale is String or stale.is_empty(): return "Retired map still accepted geometry requests"
			result.retired = true
		result.erase("waiting")
		result.success = true
		print("DENSE_RENDER • map • ", result)
		return ""
	return "Timed out waiting for the current DensePerf map %s" % result
