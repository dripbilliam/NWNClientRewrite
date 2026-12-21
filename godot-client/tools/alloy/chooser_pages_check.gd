extends RefCounted
## Same admitted chooser and installed preview, still before Play. The host
## checks the actual subscription writes separately from these UI receipts.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Labels = preload("res://systems/native_data/character_lobby_text.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const PAGES := [1, 2, 0, 2, 0]
var _scope := []
var _preview := {}
var _initial_body := 0

func _server(chooser, state: Dictionary, native: Dictionary, pages: Dictionary) -> String:
	var info: Dictionary = state.serverInfo
	if state.serverInfoPending or not info.get("extendedReceived", false): return ""
	if info.get("serverStatus", -1) != 2 or str(info.get("moduleName", "")).is_empty() \
			or str(info.get("serverVersion", "")).is_empty():
		return "Incomplete live lobby server metadata"
	if native.record != null or native.players != null or not native.server is Dictionary:
		return "CX Server page retained another chooser body"
	var server: Dictionary = native.server
	if server.model.to_lower() != "pmod_details800" or server.panel <= 0 or server.text <= 0 \
			or server.scene <= 0 or server.camera <= 0 or not chooser.slot_bounds(31).has_area():
		return "Missing native Server page or text owner"
	var body := Labels.info(chooser.text_owner, info, state.endpoint)
	var encoded := Encoding.encode(body, 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty(): return "Invalid Server page text"
	# An interim status-only body can still be presented on the update tick.
	if server.inputBytes != encoded.bytes.size() or not server.clipped or server.vertices <= 0 or server.lines <= 1: return ""
	pages.server = {"panel":server.panel, "text":server.text, "scene":server.scene, "camera":server.camera,
			"vertices":server.vertices, "lines":server.lines, "bytes":server.inputBytes, "extended":true, "running":true}
	pages.pages.append(1)
	return ""

func _players(chooser, native: Dictionary, pages: Dictionary) -> String:
	if native.record != null or native.server != null or not native.players is Dictionary:
		return "CX Players page retained another chooser body"
	var players: Dictionary = native.players
	if players.model.to_lower() != "ctl_pre_plyrlist" or players.list <= 0 or players.scene <= 0 \
			or players.camera <= 0 or players.count != 0 or not players.rows.is_empty() or players.clipped \
			or players.step <= 0 or players.top != 0 or not players.rail is Dictionary or players.rail.bar <= 0 \
			or not chooser.slot_bounds(32).has_area():
		return "Missing or populated CX Players list for the solo observer"
	if not pages.rosters.is_empty() and (pages.rosters[0].list == players.list or pages.rosters[0].rail == players.rail.bar):
		return "Reopened Players page retained a retired list or scrollbar"
	pages.rosters.append({"list":players.list, "scene":players.scene, "camera":players.camera,
			"count":players.count, "step":players.step, "rail":players.rail.bar, "clipped":players.clipped})
	pages.pages.append(2)
	return ""

func _returned(chooser, native: Dictionary, pages: Dictionary) -> String:
	if native.server != null or native.players != null or not native.record is Dictionary:
		return "CX lobby subpage did not retire on return to Character"
	var work = chooser.projection_work
	if work.wanted.size() != 3 or work.wanted[0] != _scope or work.wanted[1] != chooser.text_owner.revision \
			or work.task >= 0 or not work.pending.is_empty() or not chooser.record_projection.get("ready", false): return ""
	var sheet: Dictionary = native.record
	if sheet.page != 0 or sheet.body <= 0 or sheet.body == _initial_body or pages.returns.has(sheet.body) \
			or sheet.bodyModel.to_lower() != "pnl_chrsht_char2" or sheet.roster != null:
		return "Returning to Character did not create a fresh statistics owner"
	if sheet.icons.size() != 6 or not sheet.details.clipped or sheet.details.vertices <= 0: return ""
	pages.returns.append(sheet.body)
	pages.pages.append(0)
	return ""

func poll(session, lobby, chooser, proof: Dictionary, panel: Dictionary) -> String:
	var state: Dictionary = lobby.state
	var native: Dictionary = panel.chooser
	var reader = lobby.native_preview
	var selected: Variant = state.get("selected")
	var ack: Variant = state.get("selectionAck")
	var scope: Array = [lobby.connection, chooser.data_epoch, selected, chooser.interaction_epoch, reader.accepted]
	if is_instance_valid(session.world) or not chooser.is_current() or not state.get("canLobbyPages", false) \
			or not state.get("pageError", "").is_empty() or not state.players.is_empty():
		return "Solo pregame disclosure or lobby page authority changed"
	if not ack is Dictionary or ack.connection != proof.connection or ack.key != selected or ack.requestId != proof.requestId \
			or lobby.native_serial != proof.requestId or not lobby.delete_lease.is_empty() or native.selected != proof.index \
			or chooser.row_keys[proof.index] != selected or not reader.error.is_empty() or reader.accepted != reader.wanted:
		return "Lobby navigation changed the accepted character"
	if _scope.is_empty():
		if not native.record is Dictionary or native.page != 0 or state.lobbyPage != 0: return "Missing initial Character page"
		_scope = scope.duplicate(true)
		_preview = reader.value
		_initial_body = int(native.record.body)
		proof.lobbyPages = {"picks":[], "pages":[], "rosters":[], "returns":[]}
	elif scope != _scope or not is_same(_preview, reader.value):
		return "Lobby navigation replaced the installed preview"
	var pages: Dictionary = proof.lobbyPages
	var index: int = pages.pages.size()
	if pages.picks.size() > index:
		var page: int = PAGES[index]
		if chooser.page_index != page: return "Chooser tab lost ownership"
		if state.lobbyPage != page or native.page != page: return ""
		if page != 0 and not chooser.projection_work.wanted.is_empty(): return "Hidden Character projection stayed active"
		var issue := ""
		match page:
			1: issue = _server(chooser, state, native, pages)
			2: issue = _players(chooser, native, pages)
			0: issue = _returned(chooser, native, pages)
		if not issue.is_empty() or pages.pages.size() == index: return issue
		index += 1
	if index == PAGES.size():
		pages.restored = true
		pages.unchanged = true
		return ""
	var slot: int = 9 + PAGES[index]
	var box: Rect2 = chooser.slot_bounds(slot)
	if (int(panel.enabled) & (1 << slot)) == 0 or not box.has_area() or chooser.pick(box.get_center()) != slot:
		return "CX missed lobby tab " + str(slot)
	for down in [true, false]: Pointer._button(session.root, box.get_center(), down)
	if chooser.page_index != PAGES[index]: return "CX lobby tab did not change the active page"
	pages.picks.append(slot)
	return ""
