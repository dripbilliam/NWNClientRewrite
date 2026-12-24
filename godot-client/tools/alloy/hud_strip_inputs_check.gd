extends SceneTree

# No renderer or network session. Exercise the real strip input owners before
# the first CX view, including callbacks already queued when a row retires.
const Gameplay := preload("res://systems/native_gameplay_ui.gd")
const Desktop := preload("res://systems/native_game_desktop.gd")
const Inventory := preload("res://systems/native_inventory.gd")
const Tips := preload("res://systems/native_item_tooltip.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Table := preload("res://systems/native_data/two_da.gd")
const Queue := preload("res://tools/alloy/cx_action_queue.gd")
const Effects := preload("res://tools/alloy/cx_effect_bar.gd")

var ui := Gameplay.new()
var desktop := Desktop.new()
var tips := Tips.new()
var actions := Queue.new()
var effects := Effects.new()
var requests: Array = []
var issues: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, reason: String) -> bool:
	if not ok: issues.append(reason)
	return ok

func _install(catalog) -> bool:
	var path := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(DisplayServer.get_name() == "headless" and not path.is_empty()
			and catalog.mount_install(path), "Expected a headless installed catalog"): return false
	catalog.build_resource_index()
	for table in ["actions", "effecticons"]:
		var parsed := Table.new().parse(catalog.get_resource(table, 2017).get_string_from_ascii())
		if not _check(not parsed.get("orderedRows", []).is_empty(), table + ".2da"): return false
		ui.text.publish_table(table, parsed)
	return _check(ui.text.base.open_file(path.path_join("lang/en/data/dialog.tlk")), "Installed dialog.tlk")

func _present() -> void:
	var state: Dictionary = desktop.actor().playerState
	actions.present(desktop.rules.queued_actions(state.actionQueue))
	effects.present(desktop.rules.effect_icons(state))

func _blocked(button: BaseButton) -> void:
	button.pressed.emit()
	_check(requests.is_empty() and actions.cancel_request_serial == 0 and actions.pending.is_empty(),
			"An unpresented or retired button issued a command")

func _retired(button: BaseButton) -> void:
	_check(button.is_queued_for_deletion() and button.get_parent() == null
			and not tips.controls.has(button.get_instance_id())
			and not button.has_meta("native_tooltip_controller"), "Retired button kept an owner")
	_blocked(button)

func _inputs(strip, keys: Array) -> bool:
	if not _check(strip._current() and strip._failure.is_empty() and strip.native_view < 0
			and not strip.visible and not strip.blocks_pointer(Vector2.ZERO)
			and strip.rows.size() == keys.size() and strip.buttons.size() == keys.size()
			and strip.get_child_count(true) == keys.size(), "Strip admission or pointer gate"): return false
	for index in keys.size():
		var button = strip.buttons.get(keys[index])
		if not _check(button is BaseButton and button.get_class() == "BaseButton" and button.get_child_count(true) == 0
				and button.get_parent() == strip and button.slot == index and button.pressed.has_connections()
				and not button._has_point(Vector2.ZERO), "Expected a bare input at slot " + str(index)): return false
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			_check(not button.has_theme_stylebox_override(state), "Retained style " + state)
		var id: int = button.get_instance_id()
		_check(tips.controls.has(id) and tips.controls[id].get_ref() == button
				and button.get_meta("native_tooltip_controller").get_ref() == tips
				and button.tooltip_text == strip.rows[index].label
				and button.native_tooltip_content().get("owner") == id, "Tooltip lost its installed label or owner")
		_blocked(button)
	return true

func _exercise() -> bool:
	var kind := -1
	for i in ui.text.tables.actions.orderedRows.size():
		if i not in [4, 19] and not Desktop.Rules.action_icon(desktop.rules.row("actions", i)).is_empty():
			kind = i
			break
	var icon := -1
	for i in ui.text.tables.effecticons.orderedRows.size():
		var entry: Dictionary = desktop.rules.row("effecticons", i)
		if desktop.rules.icon("effecticons", i) in ["", "****"]: continue
		var ref := Desktop.Rules.number(Desktop.Rules.cell(entry, "StrRef"))
		if not ui.text.raw({"strRef":ref}).is_empty():
			icon = i
			break
	if not _check(kind >= 0 and icon >= 0, "Missing installed action or named effect"): return false
	var first := {"widgetSerial":12, "type":kind, "group":6, "special":false}
	var state := {"actionQueue":[first], "effectIcons":{str(icon):true}, "effectIconSerials":{str(icon):21}}
	var actor := {"id":75, "areaId":3, "objectType":5, "nativeLifetime":8, "clientKnownLifetime":4, "playerState":state}
	desktop.set_world(1, 3, 75, {75:actor}, {})
	_present()
	if not _inputs(actions, [12]) or not _inputs(effects, [icon]): return false
	var action: BaseButton = actions.buttons[12]
	var effect: BaseButton = effects.buttons[icon]
	state.actionQueue.push_front({"widgetSerial":13, "type":kind, "group":7, "special":false})
	state.effectIcons[str(icon)] = false
	_present()
	if not _inputs(actions, [13, 12]) or not _inputs(effects, [icon]): return false
	_check(actions.buttons[12] == action and effects.buttons[icon] == effect and not effects.rows[0].state,
			"Reorder or nonidentity state change replaced the input")
	first.group += 2
	state.effectIconSerials[str(icon)] += 1
	_present()
	_retired(action)
	_retired(effect)
	_check(actions.buttons[12].get_meta("action_identity") == [kind, 8, false]
			and effects.buttons[icon].get_meta("effect_serial") == 22, "Row replacement identity")
	var removed: BaseButton = actions.buttons[13]
	state.actionQueue.pop_front()
	_present()
	_retired(removed)
	for key in ["clientKnownLifetime", "nativeLifetime"]:
		action = actions.buttons[12]
		effect = effects.buttons[icon]
		actor[key] += 1
		desktop.set_world(1, 3, 75, {75:actor}, {})
		_check(not actions._current() and not effects._current(), "Old strip accepted a new " + key)
		_present()
		_retired(action)
		_retired(effect)
		if not _inputs(actions, [12]) or not _inputs(effects, [icon]): return false
	action = actions.buttons[12]
	effect = effects.buttons[icon]
	actor.playerState = {"actionQueue":[], "effectIcons":{}, "effectIconSerials":{}}
	_present()
	_retired(action)
	_retired(effect)
	_check(_inputs(actions, []) and _inputs(effects, []) and tips.controls.is_empty(), "Rows survived withdrawal")
	actor.playerState = state
	_present()
	action = actions.buttons[12]
	effect = effects.buttons[icon]
	desktop.set_world(2, 3, 75, {75:actor}, {})
	_retired(action)
	_retired(effect)
	_check(actions.rows.is_empty() and effects.rows.is_empty() and tips.controls.is_empty(), "Cross-generation inputs")
	_present()
	action = actions.buttons[12]
	effect = effects.buttons[icon]
	desktop.close()
	_retired(action)
	_retired(effect)
	for strip in [actions, effects]:
		strip.close()
		_check(strip._closed and strip.desktop == null and strip.tooltips == null
				and strip.rows.is_empty() and strip.buttons.is_empty() and strip.get_child_count(true) == 0
				and strip.release(2).is_empty(), "Strip retained resources after close")
	return _check(tips.controls.is_empty() and "plate" not in tips and tips.get_child_count(true) == 0,
			"Legacy tooltip surface or registration survived")

func _journal_inputs(journal, skin) -> void:
	var actor := {"id":82, "objectType":5, "areaId":3, "replicated":{"name":{"text":"Journal check"}}}
	ui.text.objects = {82:actor}
	var quest := {"tag":"test", "title":{"strRef":0xf809}, "description":{"text":"Quest detail"}}
	var message := {"id":12, "title":{"text":"From the server"}, "description":{"text":"Message body"}}
	var state := {"journal":{"entries":[quest], "worldEntries":[message], "loaded":true}}
	desktop.set_world(1, 3, 82, {82:actor}, state)
	journal.request.connect(desktop.input_request)
	journal.open()
	var key: String = skin.notes.key
	_check(not key.is_empty() and not journal.visible and skin.snapshot().pending == 1
			and journal.state.entries.size() == 1 and journal.state.entries[0].title == ui.text.raw({"strRef":0xf809})
			and journal.state.entries[0].description == "Quest detail", "Journal category or installed title lost")
	var prior: int = journal.view_id
	journal.tabs[3].pressed.emit()
	_check(journal.page == 3 and journal.state.entries.size() == 1
			and journal.state.entries[0].description == "Message body", "Server messages tab lost")
	skin.expand("world:12", prior)
	_check(skin.message_expanded.is_empty(), "Retired journal modified a message")
	skin.expand("world:12", journal.view_id)
	_check(skin.message_expanded.get("world:12") == false, "Current message did not collapse")
	journal.tabs[2].pressed.emit()
	_check(not skin.edit_alloy_notes("Premature", key), "Unpresented notes accepted input")
	# Exercise the storage boundary without simulating an admitted editor.
	skin.notes.edit("Private draft")
	journal.tabs[0].pressed.emit()
	_check(skin.notes.writes == 1 and skin.notes.drafts.is_empty(), "Journal page exit left an unsaved note")
	actor.replicated.name.text = "Different actor"
	skin.observe()
	_check(skin.notes.key != key and skin.notes.value.is_empty() and skin.message_expanded.is_empty(),
			"Journal state crossed characters")
	actor.replicated.name.text = "Journal check"
	skin.observe()
	_check(skin.notes.key == key and skin.notes.value == "Private draft", "Personal notes did not reload")
	journal.close_journal()
	_check(requests.size() == 2 and requests[0].kind == "native-panel" and requests[0].open
			and not requests[1].open and requests[0].journalLifetime == requests[1].journalLifetime,
			"Journal request lifetime changed")
	requests.clear()
	ui.text.objects = {}
	desktop.journal = null
	desktop.journal_frame = null
	skin.close()

func _players_inputs(players, skin) -> void:
	var actor := {"id":82, "objectType":5, "areaId":3, "nativeLifetime":5, "clientKnownLifetime":2,
			"replicated":{"party":{"field7DC":true, "field7D8":83}}}
	var peer := {"name":"test", "objectId":83, "character":{"id":83,"firstName":{"text":"Peer"}}}
	var notice := {"serial":7, "inviter":83, "inviterPlayerId":9}
	desktop.set_world(1, 3, 82, {82:actor}, {"players":[[9,peer]], "partyInviteNotice":notice})
	players.opened.connect(desktop.refresh_players)
	players.open()
	var invite = skin.popup
	invite.observe()
	_check("list" not in players and "frame" not in skin and "panel" not in invite and "buttons" not in invite
			and players.rows.size() == 1 and skin.selected_row().get("playerId") == 9
			and not skin.admission_ready() and invite.current_notice(), "Players or independent invitation admission")
	skin.accept_players(players.view_id, [])
	skin.attitude_click(9)
	desktop.input_request({"kind":"players-attitude", "viewId":players.view_id, "entryId":0, "likes":false})
	_check(players.rows.size() == 1 and requests.is_empty(), "Duplicate roster or pre-admission attitude request")
	invite.reply("ignore")
	invite.reply("reject")
	var id: int = invite.pending_id
	players.close_players()
	_check(requests.size() == 1 and requests[0].noticeSerial == 7 and requests[0].inviterPlayerId == 9
			and skin.pending.has(id) and invite.current_notice() and players.rows.is_empty(),
			"Closing Players lost or repeated a pending invitation")
	var reply := {"requestId":id, "generation":2, "areaId":3, "actorId":82, "accepted":false, "text":"Rejected"}
	skin.receive(reply)
	_check(skin.pending.has(id) and invite.pending_id == id, "Cross-generation reply was accepted")
	reply.generation = 1
	skin.receive(reply)
	_check(skin.pending.is_empty() and invite.pending_id == -1 and invite.current_notice()
			and skin.help_text == "Rejected", "Server refusal did not release the pending invitation")
	invite.reply("ignore")
	reply.requestId = invite.pending_id
	reply.accepted = true
	notice.serial = 8
	invite.observe()
	skin.receive(reply)
	_check(invite.current_notice() and invite.state.notice == 8 and skin.pending.is_empty(),
			"Old acceptance consumed the new notice")
	actor.clientKnownLifetime += 1
	invite.observe()
	_check(not invite.current_notice() and not invite.wanted, "Replacement actor inherited an invitation")
	requests.clear()
	skin.close()
	desktop.players = null
	desktop.players_frame = null

# Headers share these hit-only controls and must accept them before any view exists.
func _shared_inputs() -> void:
	var sheet = preload("res://systems/server_character_sheet.gd").new()
	var journal = preload("res://systems/server_journal.gd").new()
	var players = preload("res://systems/server_players.gd").new()
	for panel in [sheet, journal, players]:
		ui.controls.add_child(panel)
	sheet.setup("")
	var scratch := DirAccess.create_temp("alloy-journal-inputs")
	if not _check(scratch != null, "Journal scratch directory"): return
	journal.setup(scratch.get_current_dir().path_join("layout.cfg"))
	players.setup(scratch.get_current_dir().path_join("players.cfg"))
	_check("body" not in journal and "scroll" not in journal and journal.window_column == null
			and journal.alloy_inputs.get_parent() == journal and journal.tabs.size() == 4,
			"Journal did not start with input-only tabs")
	var skin = preload("res://systems/native_character_sheet_frame.gd").new()
	desktop.sheet = sheet
	desktop.sheet_frame = skin
	skin.configure(desktop, false)
	skin.stage = sheet.alloy_inputs
	var header = skin.alloy_header
	header.attach(skin)
	var small: String = skin.detail_font
	skin.set_large_dialog_font(true)
	_check("assets" not in skin and "selection_timings" not in sheet and sheet.window_column == null
			and header.view == -1 and skin.detail_font != small and sheet.tabs.size() == 3,
			"Character sheet created retired widgets or lost the dialog font setting")
	skin.set_large_dialog_font(false)
	sheet.open()
	sheet.receive({"kind":"sheet-view", "viewId":11, "page":1, "model":{"identity":"local"},
			"entries":[{"entryId":5, "id":19, "canDrag":true}]})
	sheet.render()
	_check(not sheet.visible and skin.selection_snapshot().is_empty() and sheet.entry_data.is_empty()
			and not sheet.can_drag({"viewId":11,"entryId":5}), "Sheet accepted a record without a CX view")
	sheet.selected["1"] = 19
	sheet.scrolls["1"] = 4
	header._press(2)
	sheet.receive({"kind":"sheet-view", "viewId":12, "page":1, "model":{"identity":"other"}, "entries":[]})
	_check(sheet.selected.is_empty() and sheet.scrolls.is_empty() and header._pressed == -1,
			"New subject inherited a selection, scroll or press")
	sheet.reset()
	var log_skin = preload("res://systems/native_journal_frame.gd").new()
	desktop.journal = journal
	desktop.journal_frame = log_skin
	log_skin.configure(desktop)
	var log_header = log_skin.alloy_header
	_check("assets" not in log_skin and "frame" not in log_skin and "stage" not in log_skin
			and "edit" not in log_skin and log_header.view == -1 and log_header._buttons.size() == 9,
			"Journal prepared an old renderer or opened a view before admission")
	var roster_skin = preload("res://systems/native_players_frame.gd").new()
	desktop.players = players
	desktop.players_frame = roster_skin
	roster_skin.configure(desktop)
	var roster_header = roster_skin.alloy_header
	var details = preload("res://tools/alloy/cx_character_details.gd").new(skin, -1, -1, header.pick, Callable())
	var controls: Array = header._buttons + [sheet.level_button, details.bar.up, details.bar.down]
	controls.append_array(log_header._buttons.values())
	controls.append_array(roster_header._buttons.values())
	for control in controls:
		_check(is_instance_valid(control) and control.get_class() == "BaseButton"
				and control.get_child_count(true) == 0 and control.hit.is_valid(), "Legacy shared widget")
	details.close()
	skin.close()
	_check(sheet.native_skin == null and header._buttons.is_empty(), "Sheet input survived teardown")
	desktop.sheet = null
	desktop.sheet_frame = null
	_journal_inputs(journal, log_skin)
	_players_inputs(players, roster_skin)
	for panel in [sheet, journal, players]: panel.free()
	for frame in [skin, log_skin, roster_skin]: frame.free()

# Exercise input registration and teardown without creating a graphics device.
# The live party check verifies the actual CX hooks and rendered models.
func _party_inputs() -> void:
	var party = preload("res://systems/server_party.gd").new()
	var skin = preload("res://systems/native_party_frame.gd").new()
	ui.controls.add_child(party)
	party.setup()
	skin.configure(party, ui.text, tips)
	var player := {"id":87,"entryId":0,"identity":[1],"available":true,"self":true,"label":"A",
			"health":{"current":8,"maximum":10},"canLevelUp":true}
	var member := {"id":90,"entryId":1,"identity":[3],"available":true,"self":false,"label":"B","health":null}
	var buttons: Array = []
	for i in Desktop.Rules.HUD_ACTIONS.size():
		buttons.append({"index":i,"id":Desktop.Rules.HUD_ACTIONS[i][0]})
	party.set_roster(1, 87, [player, member], buttons)
	_check(party.art_pending and not party.visible and not skin.layout_ready and tips.controls.is_empty(),
			"Party was admitted before receiving CX anchors")
	var anchors := {"portrait":Vector2.ZERO,"partymembers":Vector2(0, 180),"scrollmin":Vector2(63, 180),
			"nextlink":Vector2(0, 72)}
	var invalid := anchors.duplicate()
	invalid.nextlink = Vector2.ZERO
	_check(not skin.Plan.parse(invalid).error.is_empty(), "Accepted a zero-height party member")
	skin.finish_layout(anchors)
	_check("models" not in skin and "frame" not in skin and "assets" not in skin and "art" not in party
			and party.visible and skin.layout_ready and not party.art_pending, "Party initialized a second painter")
	var portrait: BaseButton = party.cards[1].get_node("Box/Portrait")
	var bar = skin.member_bar
	var controls: Array = party.action_buttons.values()
	controls.append_array([portrait, party.cards[0].get_node("Box/Level"), party.cards[0].get_node("Box/Portrait")])
	for control in controls:
		_check(control.get_class() == "BaseButton" and control.get_child_count(true) == 0
				and tips.controls.has(control.get_instance_id()) and not control.tooltip_text.is_empty()
				and not control.bounds_ready, "Party input has artwork, stale bounds or missing tooltip")
	_check(bar.up.get_class() == "BaseButton" and bar.down.get_class() == "BaseButton"
			and not bar.alloy_bounds_ready, "Party scrollbar used legacy arrows")
	_check(not party.apply_alloy_member_bounds(1, Rect2()) and not party.apply_alloy_member_bounds(2, Rect2(0, 0, 30, 40))
			and party.apply_alloy_member_bounds(1, Rect2(2, 3, 30, 40))
			and portrait.get_rect() == Rect2(2, 3, 30, 40), "Party portrait input bounds")
	party.set_roster(2, 87, [player], buttons)
	party.set_roster(1, 87, [player, member], buttons)
	_check(party.rows.size() == 1
			and not portrait.is_inside_tree() and not tips.controls.has(portrait.get_instance_id())
			and bar.closed and skin.member_bar == null, "A withdrawn party control survived")
	party.reset()
	skin.close()
	_check(tips.controls.is_empty() and party.native_skin == null, "Party controls retained after release")
	party.free()
	skin.free()

# Read the installed map note through the production gameplay asset service.
# This tests data, controls and withdrawal only. Actual picks need live CX.
func _map_inputs(catalog) -> void:
	var panel := preload("res://systems/server_map.gd").new()
	var skin := preload("res://systems/native_map_frame.gd").new()
	ui.assets = preload("res://systems/native_data/asset_service.gd").new()
	root.add_child(ui.assets)
	ui.assets.configure(catalog)
	ui.assets.completed.connect(ui.prepared)
	ui.modal_order = preload("res://systems/native_data/modal_order.gd").new()
	desktop.area_map = panel
	desktop.map_frame = skin
	ui.controls.add_child(panel)
	panel.setup("")
	root.add_child(skin)
	skin.configure(desktop)
	panel.open()
	panel.set_area(3, 2, 1)
	panel.set_area(2, 1, 1)
	var board = panel.board
	var entry := {"viewId":3, "type":1, "reference":4, "visible":true, "rich":{"text":"Marker"}}
	panel.set_disclosure(3, [1, 0], [entry])
	panel.set_disclosure(2, [0, 0], [])
	_check(not panel.visible and panel.view_id == 3 and board.columns == 2 and board.explored == [1, 0],
			"Map admitted a stale view or displayed without CX")
	for i in 250:
		if is_instance_valid(skin.editor) or not skin.failure.is_empty(): break
		await process_frame
	if _check(is_instance_valid(skin.editor) and skin.editor.layout_ready, "Map note not loaded " + skin.failure):
		_check(skin._note_request < 0 and skin._note_source == null and not ui.assets.completed.is_connected(skin._note_prepared)
				and skin.editor.panel.window_column == null and panel.window_column == null,
				"Map retained a worker callback or hidden window widgets")
		preload("res://tools/alloy/map_panel.gd")._make_inputs(skin)
		for button in skin.buttons.values() + skin.editor.buttons.values():
			_check(button.get_class() == "BaseButton" and button.get_child_count(true) == 0, "Map created a painted button")
		_check(tips.controls.has(board.get_instance_id()) and board._get_tooltip(Vector2.ZERO).is_empty(),
				"Map pin tooltip owner")
		board.hovered = 0
		var tip: Dictionary = board.native_tooltip_content()
		tip.control = board
		tip.point = Vector2.ZERO
		var payload := preload("res://tools/alloy/tooltip_content.gd").admit(tip)
		_check(payload.get("label") == "Marker" and payload.get("primary") == "Marker".to_ascii_buffer(),
				"Pin text missing from CX tooltip input")
		entry.visible = false
		panel.set_disclosure(3, [0, 0], [entry])
		_check(board.hovered < 0 and board.native_tooltip_content().is_empty(), "Withdrawal retained pin text")
		board.hovered = 0
		_check(board.native_tooltip_content().is_empty(), "Hidden pin exposed text")
	panel.close_map()
	panel.set_disclosure(3, [1, 1], [])
	skin.close()
	_check(tips.controls.is_empty() and panel.native_skin == null and not board.current(),
			"Map tooltip or input owner survived teardown")
	panel.free()
	skin.free()
	desktop.area_map = null
	desktop.map_frame = null
	ui.assets.close()
	ui.assets.free()
	ui.assets = null
	await process_frame

func _examine_shortcut() -> void:
	var registry := preload("res://systems/entity_registry.gd").new()
	var input := preload("res://systems/native_hud.gd").new()
	root.add_child(registry)
	root.add_child(input)
	var gate := {"admitted":false}
	var selector := Desktop.new()
	selector.area_id = 12
	selector.actor_id = 86
	selector.generation = 4
	for id in [86, 87]:
		selector.objects[id] = {"id":id, "areaId":12, "objectType":5, "clientKnownLifetime":id}
	input.configure(registry, func() -> bool: return gate.admitted, selector.capture_world_scope)
	var selected: Array[int] = []
	input.examine_requested.connect(func(id): selected.append(id))
	var first := preload("res://systems/native_render/actor_instance.gd").new()
	var second := preload("res://systems/native_render/actor_instance.gd").new()
	var disclosed: Dictionary = JSON.parse_string('{"id":87,"type":5,"eligible":true}')
	selector.objects[87].objectType = disclosed.type
	for invalid in [null, "9", 5.5, 9.1, 6, 7, 10]:
		_check(not preload("res://systems/native_hud.gd").scoped_examine_type(invalid),
				"Invalid or unrelated Examine selection was scoped")
	var event := InputEventKey.new()
	event.keycode = KEY_X
	event.pressed = true
	registry.register_native(87, disclosed, first)
	input.inspect_entity(87)
	input._unhandled_input(event)
	_check(selected == [87] and input.current_id == 87, "A suspended HUD issued Examine or dropped its target")
	gate.admitted = true
	input._unhandled_input(event)
	_check(input.get_child_count(true) == 0 and "panels" not in input and selected == [87,87],
			"Examine input created a parallel HUD or lost the X shortcut")
	registry.register_native(87, disclosed, second)
	input._unhandled_input(event)
	_check(input.current_id == -1 and selected.size() == 2, "Reused ID inherited the previous Examine target")
	input.inspect_entity(87)
	registry.forget_entity(87)
	input._unhandled_input(event)
	_check(input.current_id == -1 and selected.size() == 3, "Retired target accepted Examine")
	registry.register_native(87, disclosed, first)
	input.current_id = 87
	selector.objects[87].clientKnownLifetime += 1
	input._unhandled_input(event)
	_check(input.current_id == -1 and selected.size() == 3, "Same node inherited the old creature's selection")
	input.current_id = 87
	selector.objects[86].clientKnownLifetime += 1
	input._unhandled_input(event)
	_check(input.current_id == -1 and selected.size() == 3, "New controller inherited a selected creature")
	input.current_id = 87
	input._unhandled_input(event)
	_check(input.current_id == 87 and selected.size() == 4, "Fresh selection lost after creature readmission")
	registry.forget_entity(87)
	# Snapshots arrive through the same JSON decoder as the network UI.
	var prop: Dictionary = JSON.parse_string('{"id":87,"type":9,"eligible":true}')
	selector.objects[87].objectType = prop.type
	registry.register_native(87, prop, second)
	input.current_id = 87
	selector.objects[87].clientKnownLifetime += 1
	input._unhandled_input(event)
	_check(input.current_id == -1 and selected.size() == 4, "Replacement placeable inherited Examine")
	input.current_id = 87
	input._unhandled_input(event)
	_check(input.current_id == 87 and selected.size() == 5, "Fresh placeable lost after readmission")
	input.free()
	selector.free()
	registry.free()
	first.free()
	second.free()

func _examine_inputs(catalog) -> void:
	var table: Dictionary = Table.new().parse(catalog.get_resource("portraits", 2017).get_string_from_ascii())
	ui.text.publish_table("portraits", table)
	ui.catalog = catalog
	var portrait := ""
	var index := -1
	for i in table.get("orderedRows", []).size():
		var base := str(table.orderedRows[i].get("BaseResRef", ""))
		if base in ["", "****"]: continue
		var name := "po_" + base + "l"
		if not catalog.raster_location(name).is_empty():
			index = i
			portrait = name
			break
	if not _check(index >= 0, "No installed large portrait"): return
	var panel := preload("res://tools/alloy/cx_examine_panel.gd").new()
	var skin := preload("res://tools/alloy/cx_examine.gd").new()
	ui.controls.add_child(panel)
	panel.setup("")
	ui.examine = panel
	ui.examine_skin = skin
	skin.configure(ui)
	var caption: String = ui.text.raw({"strRef":0x2940})
	var record := {"kind":"examine","type":"creature","targetId":88,"name":{"text":"Local"},
			"description":{"text":caption},"portraitId":index}
	# Exercise the real reply queue with the installed portrait and a retained ID.
	var selector := Desktop.new()
	selector.area_id = 12
	selector.actor_id = 87
	selector.generation = 4
	for id in [87, 88]:
		selector.objects[id] = {"id":id, "areaId":12, "objectType":5, "clientKnownLifetime":id}
	ui.desktop = selector
	ui.area_id = 12
	ui.controlled_id = 87
	ui.generation = 4
	ui.bindings_installed = true
	ui.hud_ready = true
	ui.tables_ready = true
	ui.speech_text_revision = ui.text.revision
	var before: int = ui.stats.stale_messages
	ui.begin_examine_request(88, selector.capture_world_scope(88))
	ui.receive(record, 4)
	selector.objects[88].clientKnownLifetime += 1
	ui._profile_process(0.0)
	_check(ui.stats.stale_messages == before + 1 and panel.state.is_empty() and ui.examine_requested_target == -1,
			"Queued Examine reached a replacement creature")
	selector.objects[89] = {"id":89, "areaId":12, "objectType":9, "clientKnownLifetime":89}
	for changed in [89, 87]:
		before = ui.stats.stale_messages
		ui.begin_examine_request(89, selector.capture_world_scope(89, 9))
		ui.receive({"kind":"examine","type":"placeable","targetId":89}, 4)
		selector.objects[changed].clientKnownLifetime += 1
		ui._profile_process(0.0)
		_check(ui.stats.stale_messages == before + 1 and panel.state.is_empty() and ui.examine_requested_target == -1,
				"Stale player or placeable inherited a queued Examine")
	ui.begin_examine_request(88, selector.capture_world_scope(88))
	ui.receive(record, 4)
	ui._profile_process(0.0)
	ui.desktop = null
	selector.free()
	_check("portrait_jobs" not in ui and "pool" not in ui and not panel.has_method("set_native_portrait")
			and panel.window_column == null and skin.panel == panel and ui.inventory.examine_owner == skin,
			"Old Examine owner or portrait upload path remained")
	_check(panel.admission_pending and not panel.visible and panel.state.get("cx_portrait") == portrait
			and not caption.is_empty() and panel.state.get("cx_body") == caption, "Installed Examine record not ready for CX")
	ui.begin_examine_request(89)
	ui.begin_examine_request(90)
	record.targetId = 89
	ui.present_examine(record)
	_check(panel.state.is_empty(), "Superseded Examine reopened the old panel")
	record.targetId = 90
	record.portraitId = 65535
	record.portrait = "zz_no_portrait"
	ui.present_examine(record)
	_check(panel.state.get("cx_portrait") == "" and panel.state.targetId == 90,
			"Missing portrait reused another disclosure")
	record.close = true
	ui.present_examine(record)
	_check(not panel.admission_pending and panel.state.is_empty(), "Examine close retained pending disclosure")
	skin.close()
	_check(ui.inventory.examine_owner == null and panel.native_skin == null, "Examine owner survived close")
	ui.examine_message.clear()
	ui.examine = null
	ui.examine_skin = null
	panel.free()
	skin.free()

func _conversation_inputs() -> void:
	var panel := Gameplay.Conversation.new()
	ui.conversation = panel
	ui.controls.add_child(panel)
	panel.setup("")
	ui.chat = preload("res://tools/alloy/cx_chat.gd").new()
	ui.chat.ui = ui
	ui.desktop = desktop
	ui.controlled_id = 87
	ui.area_id = 12
	ui.generation = 4
	ui.crafting_dialog.configure(ui, func(): return "Local")
	var outputs: Array = []
	panel.request.connect(func(value): outputs.append(value))
	var entry := {"kind":"dialog-entry", "ownerId":80, "speakerId":85, "tokenObjectId":87, "text":{"strRef":0x2940}}
	var page := {"kind":"dialog-replies", "tokenObjectId":87, "entryId":13, "firstCount":1, "secondCount":1,
			"end":0, "replies":[{"id":101, "text":{"text":"Reply"}}, {"id":102, "text":{"text":"History"}}]}
	var dialog = ui.chat.dialog
	ui.present(page)
	_check(dialog._messages.is_empty(), "Accepted an orphan conversation page")
	ui.present(entry)
	ui.present(page)
	_check("conversation_skin" not in ui and "replies" not in panel and panel.window_column == null
			and panel.get_children(true).all(func(child): return child is Timer)
			and not panel.visible and not panel.is_processing_unhandled_key_input()
			and panel.rows.is_empty() and panel.reply_available.is_empty(), "Godot reply widgets or availability survived")
	_check(dialog._messages.size() == 2 and dialog._messages[0].body == ui.text.raw(entry.text)
			and not dialog._messages[0].body.is_empty() and dialog._messages[1].labels == ["Reply","History"]
			and dialog._messages[1].ids == [101,102] and dialog._messages[1].old == 1,
			"CX lost installed text, server order or history")
	_check(not panel.receive_cx(79,13,101,false) and not panel.receive_cx(80,14,101,false)
			and outputs.is_empty(), "Accepted a stale conversation")
	_check(panel.receive_cx(80,13,101,false) and not panel.receive_cx(80,13,101,false)
			and outputs.size() == 1 and outputs[0].actorId == 87, "Lost or duplicated CX selection")
	ui.present({"kind":"dialog-error","entryId":14})
	_check(panel.pending, "Unrelated rejection unlocked the conversation")
	ui.present({"kind":"dialog-error","entryId":13})
	_check(not panel.pending and dialog._messages.back().kind == "dialog-error", "Rejected reply stayed pending")
	var serial: int = panel.serial
	ui.present({"kind":"dialog-close"})
	ui.present(page)
	_check(not panel.opened and panel.serial > serial and panel.actor_id < 0 and panel.reply_ids.is_empty()
			and dialog._messages.back().kind == "dialog-close", "A late reply reopened a closed conversation")
	ui.present(entry)
	ui.present(page.merged({"firstCount":0,"secondCount":0,"end":1,"replies":[]}, true))
	_check(panel.local_end and dialog._messages.back().ids.is_empty() and not panel.receive_cx(80,13,0xffffffff,true),
			"Local End Dialog acquired a wire operation")
	ui.present({"kind":"dialog-close"})
	ui.crafting_dialog.set_enabled(true)
	entry.text = {"text":"Your Skill Rank: 12"}
	page.replies[0].text.text = Gameplay.Conversation.CraftPolicy.BY_ID
	ui.present(entry)
	ui.present(page)
	var craft = panel._craft_panel
	if _check(panel.visible and panel.crafting_panel_active() and is_instance_valid(craft), "Missing recipe helper"):
		craft._filter("iron")
		if _check(not craft._result_buttons.is_empty(), "Bundled recipe search failed"):
			desktop.set_world(4, 12, 87, {87:{"id":87,"objectType":5,"areaId":12}},
					{"players":[[3,{"name":"Local", "objectId":87}]]})
			var before := requests.size()
			craft._result_buttons[0].pressed.emit()
			if _check(requests.size() == before + 1 and panel.pending and outputs.size() == 1,
					"Recipe did not wait for its private Tell receipt"):
				var receipt := {"craftingRequestId":requests.back().craftingRequestId,"areaId":12,"actorId":87,
						"generation":3,"accepted":true}
				ui.crafting_dialog.chat_result(receipt)
				_check(outputs.size() == 1, "Old Tell receipt chose a recipe")
				receipt.generation = 4
				ui.crafting_dialog.chat_result(receipt)
				_check(outputs.size() == 2 and outputs.back().replyId == 101, "Recipe did not use the offered ID")
	ui.present({"kind":"dialog-close"})
	ui.crafting_dialog.set_enabled(false)
	var doors = ui.door_checks
	doors.configure(panel, func(): return {"key":[87,12]}, func(id): return [id,2] if id == 302 else [],
			Callable(), func(_scope, _first): return false)
	doors.observe_door_open(302)
	entry.text = {"text":doors.Policy.OCCUPIED_PROMPT}
	ui.present(entry)
	page.replies = []
	for label in ["Leave", "Knock on door", "Pick Lock", "Bash Door"]:
		page.replies.append({"id":201 + page.replies.size(), "text":{"text":label}})
	page.firstCount = 4
	page.secondCount = 0
	ui.present(page)
	_check(panel.visible and panel.door_panel_active() and doors.door == [302,2]
			and not panel.receive_cx(80,13,203,false), "Door helper lost its proxy speaker or pick veto")
	panel.door_override_requested.emit()
	_check(doors.overridden and panel.receive_cx(80,13,203,false), "Door override did not release the eligible choice")
	ui.present({"kind":"dialog-close"})
	_check(not panel.visible and not panel.custom_panel_active(), "Conversation helper stayed visible")
	dialog.retire()
	ui.chat.free()
	ui.chat = null
	panel.free()
	ui.conversation = null

func _run() -> void:
	var catalog := Catalog.new()
	var passed := false
	if _install(catalog):
		ui.alloy_party = true
		ui.inventory = Inventory.new()
		ui.inventory.item_tooltips = tips
		ui.controls = Control.new()
		root.add_child(ui.controls)
		ui.controls.add_child(tips)
		tips.configure()
		# This check owns pre-session controls only. Binding a nonexistent
		# CX session makes each headless tick query its tooltip settings.
		_check(not tips.router.alloy_bound(), "Pre-session HUD claimed a live CX owner")
		desktop.owner_ui = ui
		desktop.rules.text = ui.text
		desktop.action_queue = actions
		desktop.buffs = effects
		desktop.request.connect(func(message): requests.append(message))
		_shared_inputs()
		# Header controls can be reparented. The router prunes their weak
		# registrations on deferred tree exit, unlike explicit strip retirement.
		await process_frame
		_check(tips.controls.is_empty(), "Header tooltip registration survived deferred exit")
		_party_inputs()
		await _map_inputs(catalog)
		_examine_shortcut()
		_examine_inputs(catalog)
		_conversation_inputs()
		requests.clear()
		for strip in [actions, effects]:
			ui.controls.add_child(strip)
			strip.setup(desktop)
		passed = _exercise()
		desktop.close()
		tips.close()
		ui.controls.free()
		ui.inventory.free()
	else:
		actions.free()
		effects.free()
		tips.free()
	desktop.free()
	ui.text.base.close()
	ui.free()
	for issue in issues: push_error(issue)
	if passed and issues.is_empty(): print("HUD strip inputs verified (CPU only)")
	quit(0 if passed and issues.is_empty() else 1)
