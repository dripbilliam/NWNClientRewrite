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

static func _activate(party, button: Button, release_at := Vector2.INF) -> bool:
	if not party.alloy_party:
		button.pressed.emit()
		return true
	# Route both button edges through the real client viewport and CX pick.
	# The system cursor and other windows are untouched.
	var hover := InputEventMouseMotion.new()
	hover.position = button.get_global_transform_with_canvas() * (button.size * 0.5)
	hover.global_position = hover.position
	button.get_viewport().push_input(hover, true)
	var held := false
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = hover.position if down or not release_at.is_finite() else release_at
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		button.get_viewport().push_input(event, true)
		if down: held = button.button_pressed
	return held

# The stock map and the CX chat surface use different input routes. Put the
# real close button under chat's gear and the board under its scrollable body.
# No saved window changes or extra map commands.
static func _close_under_chat(check, world, visit: Dictionary, state: Dictionary) -> String:
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var panel = desktop.area_map
	var skin = desktop.map_frame
	var button: Button = skin.buttons.xbutton
	var chat: Dictionary = state.chat
	var window: Window = session.root
	var transform := window.get_final_transform().affine_inverse()
	var gear := transform * Vector2(chat.x + chat.w - chat.gear / 2, chat.y + chat.gear / 2)
	var before: Vector2 = panel.position
	var center := button.get_global_transform_with_canvas() * (button.size * 0.5)
	panel.position += (gear - center).round()
	var issue := await _overlap(check, world, visit, state, button)
	if is_instance_valid(panel): panel.position = before
	return issue

static func _overlap(check, world, visit: Dictionary, state: Dictionary, button: Button) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var panel = desktop.area_map
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var ready := false
	for frame in 60:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit): return "HUD retired during overlap"
		var current: Dictionary = renderer.stats()
		if current.presents >= state.presents + 2 and current.get("mapPanel") is Dictionary \
				and current.mapPanel.scene == state.mapPanel.scene:
			ready = true
			break
	if not ready: return "No updated CX map under chat"
	var press := button.get_global_transform_with_canvas() * (button.size * 0.5)
	var wheel: Vector2 = panel.scroll.get_global_rect().get_center()
	if not ui.chat.blocks_pointer(press) or not ui.chat.blocks_pointer(wheel) \
			or not button.call(&"_has_point", button.size * 0.5) or not ui.chat._stock_gui_hit(press, false) \
			or ui.chat._stock_gui_hit(press, true) or not ui.chat._stock_gui_hit(wheel, true):
		return "Missing chat or stock input for %s and %s" % [press, wheel]
	var proof := {"gear":[press.x,press.y], "board":[wheel.x,wheel.y], "wheel":0}
	visit.map.chatOverlap = proof
	var observe := func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			proof.wheel += 1
	panel.board.gui_input.connect(observe)
	# The Windows display server emits both edges for each wheel notch.
	# The viewport holds the board's mouse focus until the release.
	for down in [true, false]:
		var edge := InputEventMouseButton.new()
		edge.position = wheel
		edge.global_position = wheel
		edge.pressed = down
		edge.button_index = MOUSE_BUTTON_WHEEL_UP
		window.push_input(edge, true)
	panel.board.gui_input.disconnect(observe)
	if proof.wheel != 1: return "CX did not release the wheel to the underlying map"
	proof.edges = []
	var edges := func(event: InputEvent):
		if event is InputEventMouseButton: proof.edges.append(event.pressed)
	button.gui_input.connect(edges)
	_activate(desktop.party, button)
	button.gui_input.disconnect(edges)
	var chat: Dictionary = renderer.stats().chat
	proof.press = {"visible":panel.visible,
		"wanted":panel.wanted, "settings":chat.panel != null, "keyboard":chat.keyboard, "sent":chat.sent - state.chat.sent,
		"stockPresses":chat.stockPresses-state.chat.stockPresses, "stockWheels":chat.stockWheels-state.chat.stockWheels,
		"stockConsumed":chat.stockConsumed-state.chat.stockConsumed}
	if proof.edges != [true, false] or panel.visible or panel.wanted or chat.panel != null or chat.keyboard or chat.sent != state.chat.sent \
			or proof.press.stockPresses != 1 or proof.press.stockWheels != 1 or proof.press.stockConsumed != 0:
		return "Stock map and chat overlap failed " + str(proof)
	proof.closed = true
	return ""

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
	if not skin.image_requests.is_empty() or not skin.requested_names.is_empty() or not skin.models.is_empty():
		return "Duplicate map or note editor artwork request"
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
			if alloy and OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") == "1" \
					and check.result.functional_only and check.result.endpoint == "127.0.0.1:5135":
				# A coalesced move can leave just the two button edges. Release
				# over a different known CX hit, then require a fresh click below.
				var face := desktop.party.cards[0].get_node("Box/Portrait") as Button
				var at := face.get_global_transform_with_canvas() * (face.size * 0.5)
				if not button.call(&"_has_point", button.size * 0.5):
					return "Missing CX Map hit before press"
				if not face.call(&"_has_point", face.size * 0.5) \
						or button.call(&"_has_point", button.get_global_transform_with_canvas().affine_inverse() * at):
					return "Missing distinct portrait hit before release"
				if not _activate(desktop.party, button, at):
					return "Viewport did not deliver the Map press"
				if button.button_pressed or panel.wanted or panel.visible or panel.view_id != prior:
					return "Map press did not cancel on release over the portrait"
				result.cancelledOnPortrait = true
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
			var tip_issue: String = await preload("res://tools/alloy/hud_tooltip_check.gd").run(check, world, visit)
			if not tip_issue.is_empty(): return tip_issue
			var note_issue: String = await preload("res://tools/alloy/map_note_check.gd").run(check, world, visit)
			if not note_issue.is_empty(): return note_issue
			state = renderer.stats()
			if OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") == "1" and check.result.functional_only \
					and check.result.endpoint == "127.0.0.1:5135":
				var overlap := await _close_under_chat(check, world, visit, state)
				if not overlap.is_empty(): return overlap
			else:
				_activate(desktop.party, skin.buttons.xbutton)
			# The overlap check waits for live frames before it clicks. The
			# retirement boundary is the synchronous close, after those frames.
			state = renderer.stats()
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
