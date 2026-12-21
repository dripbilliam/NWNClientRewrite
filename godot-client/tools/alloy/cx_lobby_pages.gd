extends RefCounted
## PRE_PLAYMOD receives public lobby facts only. Player IDs belong to the
## subscription, never to world entities or the selectable character list.
const BACKEND := &"NwnAlloy"
const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const LobbyText = preload("res://systems/native_data/character_lobby_text.gd")
const SERVER := 1
const PLAYERS := 2
const PLAYER_LIST := 3
const SERVER_INFO := 4

var _source: Array = []
var _view := -1
var _page := 0
var _font := ""
var _leaving_players := false

func retire() -> void:
	_source.clear()
	_view = -1
	_page = 0
	_font = ""
	_leaving_players = false

func refresh(chooser) -> void:
	var lobby = chooser.owner_ui
	if _font.is_empty():
		var options = lobby.dialog_font_options
		var large: bool = is_instance_valid(options) and options.values.get(DialogFont.KEY, DialogFont.DEFAULT)
		_font = DialogFont.font_name(large)
	var subscribed := int(lobby.state.get("lobbyPage", 0)) == PLAYERS
	if not subscribed: _leaving_players = false
	if _page == chooser.page_index: return
	# A rapid return before the page-zero/one receipt must not resurrect
	# the preceding subscription's disclosed rows.
	if _page == PLAYERS and subscribed: _leaving_players = true
	_page = chooser.page_index
	_source.clear()
	_view = -1

func sync(chooser) -> String:
	if _page == 0: return ""
	var lobby = chooser.owner_ui
	var state: Dictionary = lobby.state
	var server: Dictionary = state.get("serverInfo", {})
	var endpoint: Dictionary = state.endpoint if state.get("endpoint") is Dictionary else {}
	var active := not _leaving_players and int(state.get("lobbyPage", 0)) == PLAYERS
	var players: Array = state.get("players", []) if active else []
	var source := [lobby.connection, chooser.data_epoch, chooser.text_owner.revision,
			[server, endpoint] if _page == SERVER else players]
	if _view == chooser.view and _source == source: return ""
	# Replacing a page invalidates its picks, including any held rail thumb.
	chooser.presented = false
	_view = chooser.view
	_source = source
	if _page == SERVER:
		chooser._lists[SERVER_INFO].top = 0
		var body := LobbyText.info(chooser.text_owner, server, endpoint)
		var encoded := Encoding.encode(body, 0, true, true)
		if not encoded.ready or encoded.bytes.has(0):
			return "Invalid server information in the active code page"
		return ClassDB.class_call_static(BACKEND, &"pre_lobby_info", _view, _font, encoded.bytes)
	var error: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", _view, PLAYER_LIST, players.size(), -1)
	if not error.is_empty(): return error
	for index in players.size():
		var player: Dictionary = players[index]
		error = ClassDB.class_call_static(BACKEND, &"pre_list_row", _view, PLAYER_LIST, index, 0,
				LobbyText.player_name(chooser.text_owner, player), LobbyText.player_classes(chooser.rules, player),
				chooser.rules.portrait({"replicated":player}, 1), "", "", "")
		if not error.is_empty(): return error
	return chooser.prepare_scroll(PLAYER_LIST)
