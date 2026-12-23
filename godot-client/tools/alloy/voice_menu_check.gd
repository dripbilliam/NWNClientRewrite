extends RefCounted
# Exercise the installed command tree through the live viewport. Only the
# final click may request a voice, on the rejoined private solo Wizard.
const Quick = preload("res://tools/alloy/plate_quick_chat_check.gd")
const Member = preload("res://tools/alloy/party_member_check.gd")
const Source = preload("res://tools/alloy/cx_plate_objects.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")
const OPERATIONS := ["open", "dismiss", "open", "select", "select"]
const SELECTIONS := [0, 0, 0, KEY_W, KEY_D]

static func _request(message: Dictionary, proof: Dictionary) -> void:
	if message.kind == "native-quickchat":
		proof.failure = "Quick Chat bypassed the voice menu"
		return
	if message.kind != "native-panel" or message.panel != "quick-chat-menu": return
	var index: int = proof.events.size()
	proof.events.append(message.duplicate(true))
	if index >= OPERATIONS.size() or message.operation != OPERATIONS[index] or message.selection != SELECTIONS[index] \
			or message.open != (message.operation != "dismiss") or message.actorId != proof.witness[0] \
			or message.generation != proof.scope[1] or message.areaId != proof.scope[2] \
			or message.has("quickChat") != (index == 4):
		proof.failure = "Unexpected Quick Chat menu event " + str(index)
	elif index == 4:
		proof.requests += 1
		if message.quickChat != Quick.HEAL_ME or not proof.has("hovered"):
			proof.failure = "Voice request did not select the hovered Heal me row"

static func _no_panel(menu) -> bool:
	if not is_instance_valid(menu) or menu is Control: return false
	if menu is Node and not menu.find_children("*", "CanvasItem", true, false).is_empty(): return false
	for field in ["list", "panel"]:
		if field in menu and is_instance_valid(menu.get(field)): return false
	return true

static func _page(ui, menu, voice: Dictionary, key: int) -> int:
	var count := 5 if key == KEY_W else 9
	if not menu.visible or not menu.lease.active or not menu.lease.admits() or not ui.key_bindings.gameplay_shortcuts_suspended \
			or menu.page.size() != count or voice.rows.size() != count: return -1
	var found := -1
	for index in count:
		var child: Dictionary = menu.page[index]
		var row: Dictionary = voice.rows[index]
		var label: String = ui.text.raw({"strRef":child.Text})
		if row.index != index or row.key != child.Hotkey or label.is_empty() or row.text != label: return -1
		if row.key == key:
			if found >= 0: return -1
			found = index
	if found < 0: return -1
	var selected: Dictionary = menu.page[found]
	if key == KEY_W:
		if selected.get("CategoryList", []).size() != 9: return -1
	else:
		var sounds: Array = selected.get("ActionList", [])
		if not selected.get("CategoryList", []).is_empty() or sounds.size() != 1 \
				or sounds[0].get("SoundID") != Quick.HEAL_ME: return -1
	return found

static func _drag(window: Window, start: Vector2, end: Vector2) -> void:
	var to_view := window.get_final_transform().affine_inverse()
	for down in [true, false]:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = down
		button.position = to_view * (start if down else end)
		button.global_position = button.position
		window.push_input(button, true)
		if down:
			var motion := InputEventMouseMotion.new()
			motion.button_mask = MOUSE_BUTTON_MASK_LEFT
			motion.position = to_view * end
			motion.global_position = motion.position
			window.push_input(motion, true)

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	if OS.get_environment("NWNANALOG_ALLOY_VOICE_MENU_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") != "1" \
			or not Member._scope(check, session, world, visit) or check.result.visits.size() != 2 \
			or not visit.has("plateInputs") or visit.plateInputs.has("quickChat") \
			or visit.has("partyMember") or visit.has("voiceMenu"):
		return "Voice menu requires the private 5135 solo Wizard rejoin"
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var id: int = world.controlled_id
	if ui.popup_fonts != null or not is_instance_valid(desktop.quick_chat) \
			or desktop.quick_chat.get_script() != preload("res://systems/native_data/quick_chat_menu.gd") \
			or desktop.quick_chat.get_parent() != desktop or desktop.quick_chat is CanvasItem:
		return "Legacy Quick Chat resources still exist"
	if not Quick._solo(desktop, id) or not ui.alloy_party or ui.alloy_plates == null or ui.overhead != null \
			or not _no_panel(desktop.quick_chat) or not desktop.target.is_empty() or not ui.presentation_enabled:
		return "Expected a solo Wizard and CX voice owner without a Godot panel"
	var actor := Source.object_facts(ui, world, id)
	if not actor.get("visible", false) or actor.connection != visit.connection or not actor.has("height"):
		return "Missing Wizard speech owner for the voice menu"
	var tlk: Dictionary = ui.text.fetch_native_reference(Quick.HEAL_REF, 0)
	if not tlk.get("found", false) or not tlk.get("bytes") is PackedByteArray or tlk.bytes.is_empty():
		return "Missing installed Wizard Heal me text"
	var proof := {"code":Quick.HEAL_ME, "witness":[id, actor.nativeLifetime, actor.knownLifetime],
		"scope":[visit.connection, visit.epoch, visit.area_id], "requests":0, "received":0, "events":[],
		"soundset":int(desktop.actor().get("appearance", {}).get("field8A0", 65535)) & 65535,
		"waiting":"ready", "success":false}
	visit.voiceMenu = proof
	var receive: Callable = Quick._receipt.bind(proof, tlk.bytes)
	var request: Callable = _request.bind(proof)
	ui.quick_chat_received.connect(receive)
	desktop.request.connect(request)
	var issue := await _exercise(check, world, visit, proof)
	if is_instance_valid(ui): ui.quick_chat_received.disconnect(receive)
	if is_instance_valid(desktop): desktop.request.disconnect(request)
	return issue

static func _exercise(check, world, visit: Dictionary, proof: Dictionary) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var menu = desktop.quick_chat
	var renderer = session._alloy_renderer
	var voices = world.effects.creature_voices
	var window: Window = session.root
	var id: int = proof.witness[0]
	var previous: int = renderer.stats().presents
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not Member._scope(check, session, world, visit) or session.gameplay_ui != ui or ui.desktop != desktop \
				or not Quick._solo(desktop, id) or world.controlled_id != id or renderer != session._alloy_renderer \
				or world.effects.creature_voices != voices or not ui.presentation_enabled or not ui.presentation_admitted \
				or desktop.quick_chat != menu or not _no_panel(menu) or not desktop.target.is_empty():
			return "Voice menu lost its live Wizard, presentation or area"
		if proof.has("failure"): return proof.failure
		var actor := Source.object_facts(ui, world, id)
		if not actor.get("visible", false) or [id, actor.nativeLifetime, actor.knownLifetime] != proof.witness:
			return "Wizard speech identity changed during the voice menu"
		var state: Dictionary = renderer.stats()
		if state.presents <= previous: continue
		previous = state.presents
		var plates: Variant = state.get("nameplates")
		var chat: Variant = state.get("chat")
		if not chat is Dictionary or not chat.active: return "Missing the active CX chat window"
		var voice: Variant = chat.get("voice")
		if state.faults != 0 or state.generation != visit.generation or not plates is Dictionary \
				or not plates.window or not plates.enabled or plates.overflow != 0 or not state.get("nameplateIds") is Array \
				or not voice is Dictionary or not voice.window or voice.hidden:
			return "Missing native voice menu or speech presentation"
		var active: bool = ui.alloy_plates.active_speakers().has(id)
		var row: Dictionary = {}
		for candidate in plates.rows:
			if int(candidate.id) == id:
				if not row.is_empty(): return "Repeated Wizard nameplate during the voice menu"
				row = candidate
		var quiet: bool = not active and (not Member._tracked(state, id) if row.is_empty() else not row.bubble and row.lines == 0)
		var closed: bool = not voice.open and voice.alpha == 0 and voice.vertices == 0 and not menu.visible and not menu.lease.active \
				and not ui.key_bindings.gameplay_shortcuts_suspended
		if proof.waiting == "reply":
			if closed and not proof.has("closed"):
				if voice.revision != menu.page_revision or voice.revision <= proof.hovered.revision:
					return "The clicked voice page was not retired"
				proof.closed = voice
			if proof.received != 1: continue
			if not proof.has("bubble"):
				if not active or row.is_empty() or not row.bubble: continue
				if row.channel != -1 or row.lines != 1 or row.vertices <= 0 or not Member._tracked(state, id):
					return "Expected one CX Quick Chat bubble for the Wizard"
				proof.bubble = row
				proof.presented = previous
			elif quiet and closed:
				var issue := Quick._voice(voices, proof)
				if not issue.is_empty(): return issue
				if proof.events.size() != 5 or proof.requests != 1 or not menu.page.is_empty() or ui.key_bindings.blocked():
					return "Voice menu did not release after one Heal me request"
				proof.expired = previous
				proof.legacyIdle = true
				proof.released = true
				proof.success = true
				proof.erase("waiting")
				return ""
			continue
		if not window.has_focus() or ui.chat.keyboard or ui.playing_options_active or proof.soundset == 65535:
			return "Voice menu lost input focus or the Wizard soundset"
		for other in desktop.objects:
			if Member._owned(desktop, other): return "Refusing voice input with a summoned companion"
		if proof.waiting in ["ready", "dismissed"]:
			if not closed or not quiet: continue
			if ui.key_bindings.blocked() or ui.key_bindings.active.normal.values.get(64) != 100:
				return "The stock Quick Chat V binding is unavailable"
			if proof.waiting == "ready":
				proof.beforeWire = voices.wire_serial
				proof.beforeVoice = voices.serial
				proof.waiting = "first"
			else:
				if proof.events.size() != 2 or not menu.page.is_empty() or voice.revision != menu.page_revision \
						or voice.revision <= proof.first.revision:
					return "Escape did not dismiss Quick Chat"
				proof.dismissed = voice
				proof.waiting = "reopened"
			Chat._key(window, KEY_V, 118)
			continue
		if not voice.open or voice.revision != menu.page_revision or voice.alpha <= 0 or voice.vertices <= 0: continue
		if voice.w <= 0 or voice.h <= 0: return "Missing CX voice menu dimensions"
		if proof.waiting == "drag":
			if voice.x == proof.first.x or voice.y == proof.first.y or voice.revision != proof.first.revision:
				return "CX did not move its floating voice window"
			proof.moved = voice
			var edge := Vector2(voice.x + voice.w - 2, voice.y + voice.h * 0.5)
			proof.waiting = "resize"
			_drag(window, edge, edge + Vector2(40, 0))
			continue
		if proof.waiting == "resize":
			if voice.w <= proof.moved.w or voice.revision != proof.first.revision or proof.events.size() != 1:
				return "CX did not resize the voice window or issued a command during a drag"
			proof.resized = voice
			proof.waiting = "dismissed"
			Chat._key(window, KEY_ESCAPE)
			continue
		if proof.waiting in ["first", "reopened"]:
			if _page(ui, menu, voice, KEY_W) < 0: return "Installed Quick Chat root differs from CX"
			if proof.waiting == "first":
				if proof.events.size() != 1: return "Expected exactly one voice menu open event"
				var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_voice_page", world.generation,
					ui.chat.view, menu.page_revision, PackedInt32Array(), [])
				if not stale is String or not "Stale Quick Chat category" in stale:
					return "A repeated page revision could close the active voice menu"
				proof.staleRejected = true
				proof.first = voice
				if voice.floating:
					var title := Vector2(voice.x + voice.w * 0.5, voice.y + 4)
					proof.waiting = "drag"
					_drag(window, title, title + Vector2(28, 20))
					continue
				proof.waiting = "dismissed"
				Chat._key(window, KEY_ESCAPE)
			else:
				if proof.events.size() != 3 or voice.revision <= proof.dismissed.revision:
					return "Reopened Quick Chat retained an earlier revision"
				menu.select_row(0, int(proof.first.revision))
				if proof.events.size() != 3 or menu.page_revision != voice.revision:
					return "Voice owner accepted a click from a retired page"
				proof.staleClickRejected = true
				if proof.has("resized") and [voice.x, voice.y, voice.w] != [proof.resized.x, proof.resized.y, proof.resized.w]:
					return "CX did not retain its floating voice window placement"
				proof.reopened = voice
				proof.waiting = "branch"
				Chat._key(window, KEY_W, 119)
			continue
		var index := _page(ui, menu, voice, KEY_D)
		if index < 0 or proof.events.size() != 4 or voice.revision <= proof.reopened.revision:
			return "Quick Chat W did not open the installed nine-row branch"
		var y: float = voice.rows[index].y
		if y < 0: return "CX reported the Heal me row clipped"
		var pixel := Vector2(floorf(voice.x + voice.w * 0.5), floorf(y))
		var point := window.get_final_transform().affine_inverse() * (pixel + Vector2(0.5, 0.5))
		if not window.get_visible_rect().has_point(point): return "CX voice row outside the live viewport"
		if proof.waiting == "branch":
			proof.branch = voice
			proof.row = index
			proof.point = [int(pixel.x), int(pixel.y)]
			proof.waiting = "hovered"
			var motion := InputEventMouseMotion.new()
			motion.position = point
			motion.global_position = point
			window.push_input(motion, true)
			continue
		if index != proof.row or voice.revision != proof.branch.revision or proof.point != [int(pixel.x), int(pixel.y)]:
			return "CX voice command changed under the pointer"
		if voice.hover != index: continue
		if not quiet or not ui.blocks_pointer(point): return "Voice menu lost exclusive input before Heal me"
		proof.hovered = voice
		proof.waiting = "reply"
		Chat._click(window, pixel + Vector2(0.5, 0.5))
	return "Voice menu ended while awaiting " + str(proof.waiting)
