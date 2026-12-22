extends RefCounted
## Private one-player DensePerf. Ask the server for the real grant, take
## both named entries from its live palette and never click the world.
const Visit = preload("res://tools/alloy/party_member_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Identity = preload("res://systems/native_data/player_identity.gd")
const Prompt = preload("res://tools/alloy/cx_dm_popup.gd")
var placements := 0

func _observe(message: Dictionary) -> void:
	if message.kind == "native-dm-creator-placement": placements += 1

func _grant(session, wanted: bool) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while not session.closing and Time.get_ticks_msec() < deadline:
		var role := Identity.permission(session.stock_debug_dm_scope().get("gameMasterPermission"))
		if role.source == Identity.RECEIVED_PERMISSION and role.permission == wanted: return true
		await session.process_frame
	return false

func _choose(panel, object_type: int) -> bool:
	for item: TreeItem in panel.tree.get_root().get_children():
		var value: Variant = item.get_metadata(0)
		if value is Dictionary and value.type == object_type and value.resref.is_empty():
			item.select(0)
			panel.request_placement()
			return true
	return false

func _trial(pilot, visit: Dictionary, desk, kind: int, name: String, key: Key) -> String:
	var session = pilot.session
	var panel = desk.dm_creator
	if not Visit._scope(pilot, session, session.world, visit) or not _choose(panel, kind): return "Missing named DM palette entry"
	var popup = desk.dm_creator_text_prompt
	if not is_instance_valid(popup) or popup.get_script() != Prompt or panel.visible: return "Expected only the CX naming prompt"
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		if not Visit._scope(pilot, session, session.world, visit): return "Lost DM prompt owner"
		var native: Variant = session._alloy_renderer.stats().get("editPopup")
		if not native is Dictionary or native.presents < 2 or not native.focused: continue
		if native.view != popup.view or native.serial != popup.serial or native.owner != desk.actor_id \
				or native.dmType != kind or native.slot != null or native.item != null or native.recipe < 0 \
				or native.labels[2].caption != desk.owner_ui.text.raw({"strRef":Prompt.PROMPTS[kind]}) \
				or native.labels[2].vertices <= 0 or not popup.allows_pointer_capture() or not popup.edit.has_focus() \
				or not popup._read().is_empty() or not desk.blocks_pointer(Vector2.ZERO): return "Invalid CX naming document"
		var view: int = popup.view
		for letter in name:
			Keys._key(session.root, letter.to_upper().unicode_at(0) as Key, letter.unicode_at(0))
		if popup._read() != name: return "CX name entry"
		if key == KEY_NONE:
			# Keep a live document across a real permission withdrawal.
			desk.command({"kind":"native-player-dm-logout"})
			if not await _grant(session, false): return "DM logout not received"
		else:
			Keys._key(session.root, key)
		var arm := key in [KEY_ENTER, KEY_KP_ENTER] and (kind == 12 or not name.is_empty())
		if popup.wanted or popup.active() or desk.owner_ui.modal_order.has_live_top() or \
				(panel.visible != (key != KEY_NONE)) or (not arm and not desk.target.is_empty()):
			return "DM modal retirement or target decision"
		if arm:
			if desk.target.get("requestId") != panel.serial or desk.target.get("name") != name or desk.target.get("objectType") != kind:
				return "DM placement did not preserve identity and name"
			desk.cancel_dm_placement()
		for frame in 120:
			await RenderingServer.frame_post_draw
			if popup.view < 0 and session._alloy_renderer.stats().get("editPopup") == null: break
		if popup.view >= 0 or session._alloy_renderer.stats().get("editPopup") != null: return "CX retained the name editor"
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"edit_popup_pick", visit.epoch, view, 0, 0)
		if not stale is String or stale.is_empty(): return "Retired DM prompt accepted a pick"
		visit.dmPrompt.edits.append({"objectType":kind,"view":view,"recipe":native.recipe,
			"vertices":native.labels[2].vertices,"armed":arm,"revoked":key == KEY_NONE,"staleRejected":true})
		return ""
	return "DM prompt did not present"

func run(pilot, visit: Dictionary) -> String:
	var session = pilot.session
	var desk = session.gameplay_ui.desktop
	if not Visit._scope(pilot, session, session.world, visit) or not desk.dm_creator_scope().is_empty() \
			or not session.root.has_focus() or not desk.dm_creator_input_allowed(): return "Private DM admission"
	desk.toggle_dm_creator()
	if is_instance_valid(desk.dm_creator): return "Creator admitted without DM permission"
	var login := OS.get_environment("NWNANALOG_ALLOY_DM_TRIAL")
	OS.unset_environment("NWNANALOG_ALLOY_DM_TRIAL")
	if login.length() != 24: return "Missing disposable server login"
	visit.dmPrompt = {"edits":[], "beforeGrant":false}
	desk.request.connect(_observe)
	desk.command({"kind":"native-player-dm-login","password":login})
	login = ""
	if not await _grant(session,true): return "DM grant not received"
	if not Visit._scope(pilot, session, session.world, visit): return "Changed area during DM login"
	desk.toggle_dm_creator()
	var panel = desk.dm_creator
	if not is_instance_valid(panel): return "Missing Creator after grant"
	var deadline := Time.get_ticks_msec() + 30000
	while panel.waiting and Time.get_ticks_msec() < deadline: await session.process_frame
	if not panel.same_owner() or not panel.tree.visible or panel.tree.get_root() == null: return "No live Creator palette"
	for test in [[12,"cancel",KEY_ESCAPE],[15,"",KEY_ENTER],[12,"",KEY_ENTER],[15,"gate",KEY_KP_ENTER],[12,"stale",KEY_NONE]]:
		var issue := await _trial(pilot, visit, desk, test[0], test[1], test[2])
		if not issue.is_empty(): return issue
	desk.request.disconnect(_observe)
	visit.dmPrompt.placements = placements
	if placements or not desk.dm_creator_scope().is_empty() or panel.active(): return "Stale DM authority or unexpected placement"
	return ""
