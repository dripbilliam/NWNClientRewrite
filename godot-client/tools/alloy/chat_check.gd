extends RefCounted
## Loopback only. Exercise the root viewport and cancel a draft. The optional
## self-Tell also has an independent recipient guard in the session launcher.
const Reply = preload("res://systems/native_data/chat_reply.gd")

static func _key(window: Window, code: Key, character := 0, ctrl := false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.unicode = character if down else 0
		event.pressed = down
		event.ctrl_pressed = ctrl
		window.push_input(event, true)

static func _click(window: Window, pixel: Vector2) -> void:
	var point := window.get_final_transform().affine_inverse() * pixel
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = point
		event.global_position = point
		event.pressed = down
		window.push_input(event, true)

static func _sample(check, world, visit: Dictionary, editing: bool, length: int, view: int) -> Dictionary:
	var session = check.session
	var renderer = session._alloy_renderer
	var before: int = renderer.stats().presents
	for frame in 150:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit) or session._alloy_renderer != renderer: return {}
		var state: Dictionary = renderer.stats()
		if state.generation != visit.generation or state.faults != 0: return {}
		if state.presents < before + 2 or not renderer.world_presented(world, visit.epoch): continue
		var chat: Variant = state.get("chat")
		if not chat is Dictionary or not chat.active: continue
		visit.chatSample = chat
		if view != 0 and chat.view != view: return {}
		if chat.keyboard != editing or chat.editing != editing or (length >= 0 and chat.length != length) or chat.pending != 0: continue
		if chat.view == 0 or chat.roster <= 0 or chat.delivered <= 0 or chat.lines <= 0: continue
		if chat.w == null or chat.h == null or chat.w <= 0 or chat.h <= 0: continue
		if editing and (chat.textCommands <= 0 or chat.skinCommands <= 0): continue
		return chat
	return {}

static func _probe(code: Key, ctrl: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.ctrl_pressed = ctrl
	event.pressed = true
	return event

static func _shortcut(bar) -> InputEventKey:
	if OS.get_environment("NWNANALOG_ALLOY_BAR_PROFILE_CHECK") == "1":
		var saved := _probe(KEY_J, true)
		if not bar.custom_quickbar() or bar.key_bindings.hotbar_index(saved, bar.page) != 1 \
				or bar.key_bindings.hotbar_index(_probe(KEY_F2, false), bar.page) != -1: return null
		return saved
	for code in [KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_F11, KEY_F12]:
		var event := _probe(code, false)
		if bar.key_bindings.hotbar_index(event, bar.page) >= 0: return event
	return null

static func run(check, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") != "1": return ""
	if check.result.get("endpoint") != "127.0.0.1:5135": return "Chat input check requires the isolated server"
	var session = check.session
	var ui = session.gameplay_ui
	var window: Window = session.root
	var bar = ui.desktop.quickbar
	if not check._same_visit(world, visit) or not window.has_focus() or not ui.presentation_admitted:
		return "No focused gameplay window for chat input"
	if "chat_skin" in ui or not is_instance_valid(ui.chat) or ui.chat.get_class() != "Node" \
			or not ui.chat.is_inside_tree() or not ui.chat.find_children("*", "CanvasItem", true, false).is_empty():
		return "Missing Alloy chat owner or retained Godot chat artwork"
	var owner: Node = ui.chat
	var start := await _sample(check, world, visit, false, 0, 0)
	if start.is_empty() or ui.chat != owner or ui.chat.keyboard or start.sent != 0:
		return "No idle CX chat window with a roster and delivered messages"
	if not is_instance_valid(bar.key_bindings) or not bar.shortcut_input_admitted:
		return "No gameplay shortcut owner before opening chat"
	var shortcut := _shortcut(bar)
	if shortcut == null: return "No mapped quickbar key before opening chat"
	var index: int = bar.key_bindings.hotbar_index(shortcut, bar.page)
	var view := int(start.view)
	var proof := {"view":view, "delivered":start.delivered, "lines":start.lines, "roster":start.roster,
		"window":[start.x, start.y, start.w, start.h], "slot":index, "godotArt":false, "cancelled":false}
	proof.custom = bar.custom_quickbar()
	proof.key = int(shortcut.keycode)
	proof.ctrl = shortcut.ctrl_pressed
	visit.chatInput = proof
	if check.result.visits.size() == 1 and visit.generation != check.result.visits[0].generation:
		var first: Dictionary = check.result.visits[0].chatInput
		# The travel snapshot precedes the optional name-click check,
		# which opens and cancels a Tell before this editor check starts.
		if not first.get("travelTyping", false) or visit.chat.focusEvents != first.travelFocus + 1 or visit.chat.keyboard:
			return "Typing was not released at the area boundary"
		var click: Dictionary = visit.get("plateInputs", {}).get("feedback", {}).get("nameClick", {})
		if start.focusEvents != visit.chat.focusEvents + (2 if not click.is_empty() else 0):
			return "Unexpected chat focus changes after travel"
		proof.travelReleased = true
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_hit", int(visit.generation) - 1, view, 0, 0)
	if not stale is String or not "retired session or area" in stale: return "Unexpected stale chat response: " + str(stale).left(128)
	proof.staleRejected = true
	_key(window, KEY_ENTER)
	var opened := await _sample(check, world, visit, true, 0, view)
	if opened.is_empty() or ui.chat != owner or not ui.chat.keyboard or opened.focusEvents != start.focusEvents + 1:
		return "Enter did not focus the native chat window"
	if not bar.key_bindings.blocked() or bar.key_bindings.hotbar_index(shortcut, bar.page) != -1:
		_key(window, KEY_ESCAPE)
		return "A gameplay shortcut was still eligible while CX owned typing"
	proof.quickbarBlocked = true
	if OS.get_environment("NWNANALOG_ALLOY_BAR_PROFILE_CHECK") == "1":
		var requests: Array = []
		var observe := func(message): requests.append(message.kind)
		bar.request.connect(observe)
		_key(window, shortcut.keycode, 0, shortcut.ctrl_pressed)
		var guarded := await _sample(check, world, visit, true, 0, view)
		if is_instance_valid(bar): bar.request.disconnect(observe)
		if not requests.is_empty() or guarded.is_empty() or guarded.sent != start.sent:
			return "The saved chord reached gameplay or changed the chat draft"
		proof.requests = requests.size()
	_key(window, KEY_X, "x".unicode_at(0))
	var typed := await _sample(check, world, visit, true, 1, view)
	if typed.is_empty() or ui.chat != owner or not ui.chat.keyboard or typed.sent != start.sent:
		return "Viewport text did not reach the current native edit buffer"
	proof.length = typed.length
	proof.textCommands = typed.textCommands
	proof.skinCommands = typed.skinCommands
	_key(window, KEY_Y, 0x1f600)
	var replaced := await _sample(check, world, visit, true, 2, view)
	if replaced.is_empty(): return "An unsupported scalar did not occupy one engine byte"
	proof.unsupportedKey = true
	_key(window, KEY_BACKSPACE)
	# Escape parks a draft in CX. Remove only our own character first.
	_key(window, KEY_BACKSPACE)
	var erased := await _sample(check, world, visit, true, 0, view)
	if erased.is_empty() or ui.chat != owner or not ui.chat.keyboard:
		return "Backspace did not remove the test character"
	var players: Array = ui.desktop.state.get("players", [])
	var name := Reply.character_name(Reply.player(players, Reply.for_speaker(players, ui.desktop.actor_id)), ui.text, true)
	if name.length() < 2: return "No live roster candidate for Tab"
	_key(window, name.to_upper().unicode_at(0) as Key, name.unicode_at(0))
	_key(window, KEY_TAB)
	var matched := await _sample(check, world, visit, true, -1, view)
	if matched.is_empty() or matched.areaReads != erased.areaReads + 1 or matched.creatures < 1 or matched.length <= 1:
		return "CX did not complete a name from the active area and roster"
	proof.completion = [matched.creatures, matched.namedVisible, matched.length]
	_key(window, KEY_TAB)
	var cycled := await _sample(check, world, visit, true, -1, view)
	if cycled.is_empty() or cycled.areaReads != matched.areaReads: return "Tab reread a live completion cycle"
	_key(window, KEY_A, 0, true)
	_key(window, KEY_BACKSPACE)
	_key(window, KEY_ESCAPE)
	var closed := await _sample(check, world, visit, false, 0, view)
	if closed.is_empty() or ui.chat != owner or ui.chat.keyboard or closed.sent != start.sent \
			or closed.focusEvents != start.focusEvents + 2 or closed.lines < start.lines or closed.delivered < start.delivered:
		return "Escape did not release chat cleanly without sending"
	if not bar.shortcut_input_admitted or bar.key_bindings.hotbar_index(shortcut, bar.page) != index:
		return "Gameplay shortcut did not recover after chat cancellation"
	proof.focusEvents = closed.focusEvents - start.focusEvents
	proof.sent = closed.sent - start.sent
	proof.cancelled = true
	proof.quickbarRestored = true
	if check.result.visits.size() == 1 and visit.generation == check.result.visits[0].generation:
		var issue := await _settings(check, world, visit, closed)
		if not issue.is_empty(): return issue
		if bar.key_bindings.hotbar_index(shortcut, bar.page) != index:
			return "Settings overlap did not release the saved shortcut"
	if OS.get_environment("NWNANALOG_ALLOY_SELF_TELL_CHECK") == "1" and check.result.visits.size() == 2:
		if OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") == "1":
			return await _plate_receipt(check, world, visit, closed)
		return await _self_tell(check, world, visit, closed)
	return ""

static func gear_center(chat: Dictionary, version: int) -> Vector2:
	if version == 18:
		var rect: Array = chat.gearRect
		return (Vector2(rect[0], rect[1]) + Vector2(rect[2], rect[3])) * 0.5
	# The pinned 0.16 baseline reports a square at the end of its tab row.
	return Vector2(chat.x + chat.w - chat.gear / 2, chat.y + chat.gear / 2)

static func _settings(check, world, visit: Dictionary, chat: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	# Let CX update the header before using its current gear bounds.
	var version: int = session._alloy_renderer.area_clock_version
	var transform := window.get_final_transform().affine_inverse()
	var hover := InputEventMouseMotion.new()
	hover.position = transform * gear_center(chat, version)
	hover.global_position = hover.position
	window.push_input(hover, true)
	var shown := await _sample(check, world, visit, false, 0, chat.view)
	if shown.is_empty(): return "Chat retired before gear press"
	var gear := gear_center(shown, version)
	visit.chatInput.gear = [gear.x, gear.y]
	if session.gameplay_ui.chat._stock_gui_hit(transform * gear, false):
		return "A stock control covers the CX chat gear"
	_click(window, gear)
	var opened := await _sample(check, world, visit, false, 0, chat.view)
	if opened.is_empty() or opened.panel == null: return "CX settings did not open on the gear"
	var rect: Array = opened.panel
	var top := Vector2(rect[0], rect[1])
	_click(window, top + Vector2(60, 132))
	var selected := await _sample(check, world, visit, false, 0, chat.view)
	if selected.is_empty() or selected.channelLabels != 63: return "CX did not request all six channel labels"
	visit.chatInput.channelLabels = selected.channelLabels
	var field := top + Vector2(rect[2] - 110, 170)
	# Put one real bar slot under the label field. Only the CX window order
	# can block this slot. Restore the in-memory HUD settings on every exit.
	var trial := preload("res://tools/alloy/quickbar_check.gd").LayoutTrial.new(check, world, visit)
	var issue := trial.select(1, false, 1.0, true)
	if issue.is_empty(): issue = await _overlap(check, world, visit, chat, field)
	issue = await trial.finish(issue)
	if not issue.is_empty(): return issue
	if (await _sample(check, world, visit, false, 0, chat.view)).is_empty():
		return "Chat did not recover after restoring the bar"
	return ""

static func _overlap(check, world, visit: Dictionary, chat: Dictionary, field: Vector2) -> String:
	var session = check.session
	var window: Window = session.root
	var desktop = session.gameplay_ui.desktop
	var bar = desktop.quickbar
	var skin = desktop.quickbar_frame
	var sample := await _sample(check, world, visit, false, 0, chat.view)
	if sample.is_empty() or sample.panel == null or skin.cx_bar == null: return "No active bar under the settings panel"
	var hud: Dictionary = session._alloy_renderer.stats().cxBar
	var travel := Vector2(window.size) - Vector2(hud.width, hud.height)
	var transform := window.get_final_transform()
	var index := -1
	for slot in bar.buttons:
		var button: BaseButton = bar.buttons[slot]
		if not button.is_visible_in_tree(): continue
		var center := transform * button.get_global_transform_with_canvas() * (button.size * 0.5)
		var origin := field - (center - Vector2(hud.x, hud.y))
		if not Rect2(Vector2.ZERO, travel).has_point(origin): continue
		index = int(slot)
		if bar.cx_window_service():
			var error: String = ClassDB.class_call_static(&"NwnAlloy", &"cx_bar_open", int(visit.generation),
					desktop.actor_id, bar.quickbar_id, origin.x, origin.y)
			if not error.is_empty(): return error
		else:
			bar.quickbar_position = origin / travel
		break
	if index < 0: return "No reachable CX slot under the chat settings"
	sample = await _sample(check, world, visit, false, 0, chat.view)
	if sample.is_empty() or sample.panel == null or skin.cx_bar == null: return "Chat lost its placement before overlap"
	var point := transform.affine_inverse() * field
	var target: BaseButton = bar.buttons[index]
	var local := target.get_global_transform_with_canvas().affine_inverse() * point
	if not Rect2(Vector2.ZERO, target.size).has_point(local) or not target.is_visible_in_tree():
		return "CX did not position slot %d beneath %s (local %s)" % [index, field, local]
	if desktop.quickbar_covered(point) or not session.gameplay_ui.chat.blocks_pointer(point) \
			or skin.cx_bar.pick(point) != -1 or target.call(&"_has_point", local):
		return "Overlapping chat and slot were not resolved solely by CX at " + str(field)
	visit.chatInput.overlap = {"slot":index, "field":[field.x, field.y], "blocked":true}
	_click(window, field)
	var ready := false
	for i in 30:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Chat settings scope expired"
		var state: Dictionary = session._alloy_renderer.stats().chat
		visit.chatSample = state
		if state.keyboard and not state.editing and state.panel != null:
			ready = true
			break
	if not ready: return "CX settings field did not capture typing"
	_key(window, KEY_END)
	_key(window, KEY_X, 120)
	_key(window, KEY_BACKSPACE)
	_key(window, KEY_HOME)
	_key(window, KEY_RIGHT)
	_key(window, KEY_ESCAPE)
	var cancelled := await _sample(check, world, visit, false, 0, chat.view)
	if cancelled.is_empty() or cancelled.panel == null: return "Failed to cancel only the settings label edit"
	_key(window, KEY_ESCAPE)
	var end := await _sample(check, world, visit, false, 0, chat.view)
	if end.is_empty() or end.panel != null or end.sent != chat.sent: return "Chat settings failed to release input"
	var after: Dictionary = session._alloy_renderer.stats().cxBar
	if after.moving or after.dragging or after.binding or session.gameplay_ui.chat.blocks_pointer(point) \
			or desktop.quickbar_covered(point) or skin.cx_bar.pick(point) != index or not target.call(&"_has_point", local):
		return "Slot failed to recover after closing chat settings " + str(visit.chatInput.overlap)
	visit.chatInput.overlap.restored = true
	visit.chatInput.settingsCancelled = true
	return ""

# Observe the same raw arrival used by the client before any log formatting.
# The isolated launcher already restricts the only send to this player.
static func _plate_receipt(check, world, visit: Dictionary, before: Dictionary) -> String:
	var ui = check.session.gameplay_ui
	var arrivals := preload("res://tools/alloy/cx_plate_speech.gd").new()
	var faults: Array[String] = []
	var receive := func(current: Dictionary, receipt: Dictionary):
		var error := arrivals.receive(current, receipt)
		if not error.is_empty(): faults.append(error)
	ui.speech_received.connect(receive)
	var error := await _self_tell(check, world, visit, before)
	if is_instance_valid(ui): ui.speech_received.disconnect(receive)
	if not error.is_empty(): return error
	if not faults.is_empty(): return faults[0]
	if not check._same_visit(world, visit): return "Speech source retired during self-Tell"
	var proof := {"received":0}
	visit.chatInput.tell.plate = proof
	var submit := func(event: Dictionary, channel: int, bytes: PackedByteArray, forced: float, _age: int) -> String:
		if channel != 4 or bytes != "cxcheck".to_ascii_buffer(): return ""
		var actor := preload("res://tools/alloy/cx_plate_objects.gd").object_facts(ui, world, world.controlled_id)
		if actor.is_empty() or not actor.visible or not actor.has("height") or forced != 0.0 \
				or event.witness != [actor.id, actor.nativeLifetime, actor.knownLifetime] \
				or event.scope != [visit.connection, world.generation, world.area_id]:
			return "Received self-Tell does not match the live CX model"
		proof.received += 1
		proof.serial = event.serial
		proof.witness = event.witness
		proof.scope = event.scope
		return ""
	error = arrivals.deliver(ui.overhead_context(), ui.text, submit)
	arrivals.clear()
	if not error.is_empty(): return error
	if proof.received != 1: return "Expected exactly one scoped self-Tell for the CX model"
	var actor_id: int = proof.witness[0]
	var renderer = check.session._alloy_renderer
	for frame in 90:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit): return "Speaker left during CX bubble verification"
		var state: Dictionary = renderer.stats()
		var plates: Variant = state.get("nameplates")
		if not plates is Dictionary or not plates.window or not plates.enabled: return "CX speech service missing"
		if plates.vertices <= 0 or not ui.alloy_plates.active_speakers().has(actor_id): continue
		for row in plates.rows:
			if row.id != actor_id or not row.bubble or row.channel != 4 or row.vertices <= 0: continue
			if row.lines != 1: return "One self-Tell yielded multiple CX lines"
			proof.bubble = row
			proof.draws = plates.draws
			proof.portraits = plates.portraits
			proof.held = plates.held
			var stale: String = ClassDB.class_call_static(&"NwnAlloy", &"cx_plate_line", world.generation,
				actor_id, int(proof.witness[1]), int(proof.witness[2]) - 1, 4, "cxcheck".to_ascii_buffer(), 1.0, 0.0, 0)
			if stale.is_empty(): return "CX accepted speech for another lifetime"
			if not "undisclosed or retired speaker" in stale: return "Unexpected speech refusal " + stale.left(200)
			proof.refusal = stale.get_slice("\n", 0).strip_edges()
			proof.staleRejected = true
			return ""
	return "The self-Tell reached chat but no live CX bubble was drawn"

static func _self_tell(check, world, visit: Dictionary, before: Dictionary) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var players: Array = ui.desktop.state.get("players", [])
	var id := Reply.for_speaker(players, ui.desktop.actor_id)
	var player := Reply.player(players, id)
	var name := Reply.character_name(player, ui.text, true)
	if check.result.endpoint != "127.0.0.1:5135" or players.size() != 1 or id < 0 or id >= Reply.NO_PLAYER \
			or name.is_empty() or str(player.get("name","")).is_empty() or not session.root.has_focus():
		return "Unconfirmed isolated trial character"
	ui.chat.prime_tell(name)
	if not ui.chat.keyboard: return "CX did not open a Tell for the controlled character"
	for ch in "cxcheck":
		_key(session.root, ch.to_upper().unicode_at(0) as Key, ch.unicode_at(0))
	_key(session.root, KEY_ENTER)
	var proof := {"sent":0, "lines":0, "portraits":0}
	visit.chatInput.tell = proof
	for frame in 200:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit): return "Chat area retired before Tell echo"
		var state: Dictionary = session._alloy_renderer.stats()
		var chat: Dictionary = state.chat
		if chat.view != before.view or state.faults != 0: return "Chat session changed during Tell"
		proof.sent = chat.sent - before.sent
		proof.lines = chat.lines - before.lines
		proof.portraits = chat.portraits
		if proof.sent == 1 and proof.lines > 0 and chat.delivered > before.delivered and chat.pending == 0 \
				and not chat.keyboard and not chat.editing and proof.portraits > 0:
			return ""
	return "No native Tell echo and portrait for the isolated test character"
