extends "res://systems/draggable_panel.gd"

const Model = preload("res://systems/native_data/chat_enhancement.gd")

var chat: Node
var search: LineEdit
var results: ItemList
var route: OptionButton
var notifications: CheckBox
var retain: CheckBox
var roster: OptionButton
var pins: OptionButton
var snippets: OptionButton
var snippet: LineEdit
var status: Label

func setup(value: Node, path: String) -> void:
	chat = value
	configure("Chat tools", "chat-tools", Vector2(110, 100), path)
	custom_minimum_size.x = 460
	search = LineEdit.new()
	search.placeholder_text = "Search messages and retained sent history"
	content.add_child(search)
	results = ItemList.new()
	results.custom_minimum_size.y = 150
	content.add_child(results)
	search.text_changed.connect(refresh_search)
	search.gui_input.connect(_escape_field)

	var routing := HBoxContainer.new()
	content.add_child(routing)
	var label := Label.new()
	label.text = "Incoming tells"
	routing.add_child(label)
	route = OptionButton.new()
	for value_label in ["All and Tells", "Tells only", "Separate pinned players"]:
		route.add_item(value_label)
	route.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	routing.add_child(route)
	route.item_selected.connect(_route_changed)

	var pin_row := HBoxContainer.new()
	content.add_child(pin_row)
	roster = OptionButton.new()
	roster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pin_row.add_child(roster)
	_button(pin_row, "Pin player", _pin_selected)
	var unpin_row := HBoxContainer.new()
	content.add_child(unpin_row)
	pins = OptionButton.new()
	pins.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	unpin_row.add_child(pins)
	_button(unpin_row, "Remove pin", _unpin_selected)

	var snippet_row := HBoxContainer.new()
	content.add_child(snippet_row)
	snippet = LineEdit.new()
	snippet.placeholder_text = "New reusable message"
	snippet.max_length = 1000
	snippet.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	snippet_row.add_child(snippet)
	_button(snippet_row, "Save snippet", _save_snippet)
	snippet.gui_input.connect(_escape_field)
	snippet.text_submitted.connect(func(_text): _save_snippet())
	var insert_row := HBoxContainer.new()
	content.add_child(insert_row)
	snippets = OptionButton.new()
	snippets.fit_to_longest_item = false
	snippets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insert_row.add_child(snippets)
	_button(insert_row, "Insert", _insert_snippet)
	_button(insert_row, "Remove", _remove_snippet)

	notifications = CheckBox.new()
	notifications.text = "Desktop notice for a tell while unfocused"
	content.add_child(notifications)
	notifications.toggled.connect(func(value): chat.model.notify = value; chat.settings_changed(false))
	retain = CheckBox.new()
	retain.text = "Retain sent messages for search and Up/Down"
	content.add_child(retain)
	retain.toggled.connect(_retain_changed)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(status)
	hide()

func _button(parent: Control, caption: String, pressed: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	parent.add_child(button)
	button.pressed.connect(pressed)

func open(find: bool) -> void:
	refresh()
	show()
	move_to_front()
	_clamp()
	if find:
		search.grab_focus()

func refresh() -> void:
	route.select(chat.model.routing)
	retain.set_pressed_no_signal(chat.model.retain_sent)
	notifications.set_pressed_no_signal(chat.model.notify)
	roster.clear()
	for player in Model.roster(chat.skin.player_roster(), chat.skin.owner_ui.text):
		if chat.model.pins.has(player.account):
			continue
		roster.add_item("%s (%s)" % [player.label, player.account] if player.label != player.account else player.account)
		roster.set_item_metadata(roster.item_count - 1, player.account)
	roster.disabled = roster.item_count == 0
	pins.clear()
	for account in chat.model.pins:
		pins.add_item(chat.model.pins[account])
		pins.set_item_metadata(pins.item_count - 1, account)
	pins.disabled = pins.item_count == 0
	snippets.clear()
	for value in chat.model.snippets:
		snippets.add_item(value.left(55))
	snippets.disabled = snippets.item_count == 0
	refresh_search(search.text)

func refresh_search(query: String) -> void:
	results.clear()
	if query.strip_edges().is_empty():
		return
	var needle := query.strip_edges().to_lower()
	for row in chat.model.sent:
		if str(row.text).to_lower().contains(needle):
			results.add_item("Sent · " + str(row.text))
	for row in chat.skin.panel.rows:
		var speaker := str(row.get("name", {}).get("text", ""))
		var text := str(row.get("rich", {}).get("text", row.get("text", "")))
		if (speaker + " " + text).to_lower().contains(needle):
			results.add_item((speaker + ": " if not speaker.is_empty() else "") + text)

func _route_changed(index: int) -> void:
	chat.model.routing = index
	chat.settings_changed(true)

func _retain_changed(value: bool) -> void:
	chat.model.retain_sent = value
	if not value:
		chat.model.sent.clear()
	chat.settings_changed(false)
	refresh_search(search.text)

func _pin_selected() -> void:
	if roster.selected < 0:
		return
	var account: String = roster.get_selected_metadata()
	for player in Model.roster(chat.skin.player_roster(), chat.skin.owner_ui.text):
		if player.account != account:
			continue
		if chat.model.add_pin(account, player.label):
			chat.settings_changed(true)
			refresh()
		elif not chat.model.pins.has(account):
			status.text = "Too many pinned players."
		return
	status.text = "That player has left the roster."
	refresh()

func _unpin_selected() -> void:
	if pins.selected < 0:
		return
	chat.remove_pin(str(pins.get_selected_metadata()))
	refresh()

func _save_snippet() -> void:
	var value := Model.single_line(snippet.text.strip_edges())
	if value.is_empty() or value in chat.model.snippets or chat.model.snippets.size() >= Model.MAX_SNIPPETS:
		return
	chat.model.snippets.append(value)
	snippet.clear()
	chat.settings_changed(false)
	refresh()

func _insert_snippet() -> void:
	if snippets.selected < 0:
		return
	var value: String = chat.model.snippets[snippets.selected]
	hide()
	chat.insert_snippet(value)

func _remove_snippet() -> void:
	if snippets.selected < 0:
		return
	chat.model.snippets.remove_at(snippets.selected)
	chat.settings_changed(false)
	refresh()

func _escape_field(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()

func _unhandled_key_input(event: InputEvent) -> void:
	_escape_field(event)
