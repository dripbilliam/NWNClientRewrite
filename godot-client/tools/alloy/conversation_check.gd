extends "res://tools/alloy/live_check.gd"
## One player on the private authored Native Speaker module. The session host
## independently checks each actual dialogue packet and the server scripts.
const Keys = preload("res://tools/alloy/chat_check.gd")
var _visit := {}
var _proof := {"pages":[], "closed":false, "verified":false, "legacyIdle":false, "stale":false}

func _ready() -> void:
	_proof.variant = OS.get_environment("NWNANALOG_ALLOY_CONVERSATION_VARIANT")
	if _proof.variant == "": _proof.variant = "custom"
	result.merge({"kind":"conversation", "endpoint":"127.0.0.1:5135", "conversation":_proof}, true)
	super._ready()
	if is_processing() and (_proof.variant not in ["custom", "stock", "hidden", "overflow", "end"] or not result.functional_only \
			or OS.get_environment("NWNANALOG_ALLOY_CONVERSATION_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" or OS.get_environment("NWNANALOG_ALLOY_PLAYERS_PEER") == "1"):
		_fail("Expected an isolated single-player conversation visit")

func _legacy_idle(ui) -> bool:
	var panel = ui.conversation
	if "conversation_skin" in ui or not is_instance_valid(panel) or not is_instance_valid(ui.chat) \
			or ui.chat.ui != ui or not is_instance_valid(ui.chat.dialog) \
			or ui.chat.dialog.get_script() != preload("res://tools/alloy/cx_conversation.gd"):
		return false
	for field in ["_alloy", "body", "replies", "end_button", "failure_notice", "native_skin", "modal_order"]:
		if field in panel: return false
	# Native Speaker offers ordinary replies. Only the separate crafting and
	# door helpers need a draggable surface or a copy of their reply rows.
	return not panel.visible and not panel.custom_panel_active() and not panel.is_processing_input() \
			and not panel.is_processing_unhandled_key_input() and panel.get_children(true).all(func(child): return child is Timer) \
			and panel.rows.is_empty() and panel.reply_available.is_empty()

func _enter(world, ui, state: Dictionary) -> void:
	var observed := {"focused":session.root.has_focus(), "world":is_instance_valid(world) and world.ready_for_control(),
		"ui":is_instance_valid(ui) and ui.presentation_admitted, "party":state.get("partyPanel") != null,
		"chat":state.get("chat") != null and state.chat.active and state.chat.roster == 1}
	if is_instance_valid(ui) and is_instance_valid(ui.desktop):
		observed.actors = ui.desktop.objects.values().filter(func(row): return int(row.get("objectType",0)) == 5).size()
		observed.controlled = is_instance_valid(world) and ui.desktop.actor_id == world.controlled_id
	if observed != result.get("observed"):
		result.observed = observed
		_record()
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_admitted: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id: return
	var speaker := -1
	for id in ui.desktop.objects:
		if int(ui.desktop.objects[id].get("objectType",0)) == 5 and not ui.desktop.objects[id].get("replicationRemoved",false) \
				and ui.text.name(null, int(id)) == "Native Speaker":
			speaker = int(id)
			break
	if speaker < 0: return
	_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id, "controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection \
			or not ui.desktop.journal.settings_path.replace("\\","/").contains("/journal-trials/"):
		_fail("Isolated conversation player or profile changed")
		return
	result.actor = world.controlled_id
	result.generation = session.epoch
	_proof.speaker = speaker
	if not _legacy_idle(ui) or ui.conversation.opened:
		_fail("Legacy dialogue controls active before the first entry")
		return
	# The isolated client alone must be focusable to admit real keyboard
	# events. Production windows still wait for the player's click.
	if not session.root.has_focus():
		session.root.unfocusable = false
		session.root.grab_focus()
	_talk(ui, "first entry")

func _talk(ui, next: String) -> void:
	_advance(next, 25)
	ui.desktop.command({"kind":"interact", "targetId":_proof.speaker, "action":"conversation.start"})

func _receipt(native: Variant) -> Variant:
	if native == null: return null
	# The game embeds raw colour bytes in the dialogue. Preserve them
	# losslessly even when the JSON writer would emit a control byte.
	var saved: Dictionary = native.duplicate()
	saved.bodyHex = saved.text.to_utf8_buffer().hex_encode()
	saved.erase("text")
	return saved

func _hud_state(ui, frame: Dictionary) -> Dictionary:
	return {"admitted":ui.presentation_admitted, "suspended":ui.gui_suspended,
		"enabled":ui.presentation_enabled, "party":frame.partyPanel != null, "presents":frame.presents}

func _page(ui, frame: Dictionary) -> void:
	var native: Variant = frame.get("conversation")
	if native == null or not native.visible or not native.open or native.rows.is_empty() \
			or not ui.conversation.opened or ui.conversation.pending or ui.conversation.entry_id != native.page: return
	var second := step == "second entry"
	if not native.text.contains("SECOND_ENTRY" if second else "FIRST_ENTRY"): return
	if not _proof.pages.is_empty() and native.serial <= _proof.pages.back().native.serial: return
	var hidden: bool = _proof.variant == "hidden" and step == "reopened"
	var stock: bool = native.get("stock", false)
	if stock != (_proof.variant in ["stock", "overflow", "end"] or hidden) or not ui.presentation_admitted \
			or ui.gui_suspended != hidden or ui.presentation_enabled == hidden or (frame.partyPanel == null) != hidden:
		_fail("Unexpected conversation owner or HUD state on " + step)
		return
	if int(native.get("draws" if stock else "vertices", 0)) <= 0: return
	var panel = ui.conversation
	if native.serial != panel.serial or ui.chat.dialog._serial != native.serial \
			or panel.actor_id != ui.controlled_id or panel.owner_id != native.owner or panel.speaker_id != _proof.speaker \
			or native.owner != _proof.speaker or native.speakerName != "Native Speaker" or not native.rows[0].selectable \
			or (not second and (native.rows.size() != 2 or not native.text.contains("token-ready"))):
		_fail("Conversation lost the speaker, server tokens or available replies")
		return
	if not session.root.has_focus() or (not hidden and not ui.chat._focused): return
	if _proof.variant == "overflow" and step == "first entry":
		if not _scroll_page(frame, native): return
	var input := "pointer" if second else ("escape" if step == "reopened" else "keyboard")
	if second and _proof.variant == "overflow": input = "continue"
	if input == "pointer":
		if not native.rows[0].hit: return
		# HitTestContent also reports the part of a reply under the live
		# resize edge. Wait for the window to cover the entire click.
		for dy in ([0] if stock else [0, 12]):
			var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_dialog_hit", result.generation, ui.chat.view,
					int(native.serial), int(native.rows[0].x), int(native.rows[0].y) + dy)
			if not hit is int:
				_fail(str(hit))
				return
			if hit == 0:
				_proof.waitingFor = dy
				return
		_proof.erase("waitingFor")
	_proof.pages.append({"input":input, "entryId":native.page, "replies":native.rows.map(func(row): return row.id),
		"hud":_hud_state(ui, frame), "native":_receipt(native)})
	match input:
		"keyboard":
			_advance("second entry", 20)
			Keys._key(session.root, KEY_1, 49)
		"pointer":
			_advance("server close", 20)
			var pixel := Vector2(native.rows[0].x, native.rows[0].y)
			preload("res://tools/alloy/party_tooltip_check.gd")._move(session.root, session.root.get_final_transform().affine_inverse() * pixel)
			Keys._click(session.root, pixel)
			_proof.pointerAccepted = ui.conversation.pending
		"continue":
			_advance("server close", 20)
			Keys._key(session.root, KEY_ESCAPE)
			_proof.continued = ui.conversation.pending
		"escape":
			_advance("server abort", 20)
			Keys._key(session.root, KEY_ESCAPE)

func _scroll_page(frame: Dictionary, native: Dictionary) -> bool:
	if not _proof.has("scrolled"):
		var points: Array = []
		for name in ["entryView", "replyView"]:
			var view = native.get(name)
			if view == null or view.vertices <= 0: return false
			points.append(session.root.get_final_transform().affine_inverse() * Vector2(view.x, view.y))
		_proof.scrolled = {"presents":frame.presents, "entryView":native.entryView, "replyView":native.replyView}
		for point in points:
			preload("res://tools/alloy/sheet_check.gd")._wheel(session.root, point, MOUSE_BUTTON_WHEEL_DOWN)
		return false
	return frame.presents > _proof.scrolled.presents and native.entryView.top > 0 and native.replyView.top > 0

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	var state: Dictionary = session._alloy_renderer.stats()
	if Time.get_ticks_msec() >= deadline:
		_proof.last = _receipt(state.get("conversation"))
		_proof.focused = session.root.has_focus()
		_fail("Conversation timed out during " + step)
		return
	if step == "return to menu":
		var lobby = session.character_lobby
		var menu = session.render_menu
		if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
				or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
				or not menu.pregame.main.is_visible_in_tree(): return
		state = session._alloy_renderer.retired_stats()
		if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
				or state.get("conversation") != null or state.textures != 0 or state.textureReferences != 0 or state.actors != 0:
			_fail("Conversation did not release the native session")
			return
		result.final = state
		result.success = true
		_advance("disconnected")
		set_process(false)
		session.shutdown()
		return
	var ui = session.gameplay_ui
	if step == "enter world":
		_enter(session.world, ui, state)
		return
	if not _same_visit(session.world, _visit) or not is_instance_valid(ui) or not _legacy_idle(ui) or state.chat.roster != 1:
		_fail("Conversation changed owners or activated legacy UI")
		return
	if _proof.variant == "hidden" and step in ["hide HUD", "reopened", "server abort"]:
		if not ui.gui_suspended or not ui.presentation_admitted or ui.presentation_enabled:
			_fail("The HUD did not stay suspended through the second conversation")
			return
		if step == "hide HUD":
			if state.partyPanel != null: return
			if ui.conversation.opened or state.get("conversation") != null:
				_fail("Conversation already open before the hidden Talk")
				return
			_proof.beforeTalk = _hud_state(ui, state)
			_talk(ui, "reopened")
			return
		if state.partyPanel != null:
			_fail("The HUD returned before the stock conversation closed")
			return
	if step in ["first entry", "second entry", "reopened"]:
		_page(ui, state)
		return
	if ui.conversation.opened or state.get("conversation") != null: return
	if ui.conversation.pending or ui.conversation.entry_id != -1 or ui.conversation.actor_id != -1 \
			or ui.conversation.owner_id != -1 or ui.conversation.speaker_id != -1:
		_fail("Retired conversation retained its speaker, reply or actor")
		return
	if step == "server close":
		var first: Dictionary = _proof.pages[0].native
		var refused: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_dialog_hit", result.generation,
				ui.chat.view, int(first.serial), 0, 0)
		if not refused is String or not refused.contains("Stale conversation"):
			_fail("Retired dialogue still accepts pointer input")
			return
		_proof.stale = true
		if _proof.variant == "hidden":
			_advance("hide HUD", 20)
			ui.set_gui_suspended(true)
		else:
			_talk(ui, "reopened")
	elif step == "server abort":
		_proof.closed = true
		if _proof.variant == "hidden":
			_proof.afterClose = _hud_state(ui, state)
			_advance("restore HUD", 20)
			ui.set_gui_suspended(false)
		else:
			_complete_conversation()
	elif step == "restore HUD":
		if ui.gui_suspended or not ui.presentation_enabled or state.partyPanel == null \
				or state.partyPanel.presents < 1 or state.presents <= _proof.afterClose.presents: return
		_proof.restored = _hud_state(ui, state)
		_complete_conversation()

func _complete_conversation() -> void:
	_proof.legacyIdle = true
	_proof.verified = _proof.closed and _proof.stale and _proof.pages.size() == 3
	_advance("disconnect")
