extends "res://systems/draggable_panel.gd"
signal request(message: Dictionary)
const Text = preload("res://systems/server_text.gd")
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
var alloy_inputs: Control
var wanted := false
var journal_lifetime := 0
var view_id := -1
var page := 0
var tabs: Array = []
var scroll: ScrollContainer
var body: VBoxContainer
var state: Dictionary = {}
var positions: Dictionary = {}
var scroll_restore_pending := false
var scroll_restore_revision := 0
var native_skin

func setup(storage: String = "user://native-menu-layout.cfg", alloy := false) -> void:
	var navigation: Control
	if alloy:
		configure_placement("Journal", "journal", Vector2(250, 100), storage)
		add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		alloy_inputs = Control.new()
		alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(alloy_inputs)
		navigation = alloy_inputs
		close_button = HudButton.new()
		close_button.pressed.connect(request_window_close)
		navigation.add_child(close_button)
	else:
		configure("Journal", "journal", Vector2(250, 100), storage)
		navigation = HBoxContainer.new(); content.add_child(navigation)
	for index in 4:
		var button: Button = HudButton.new() if alloy else Button.new()
		if not alloy: button.text = ["Quests", "Completed", "Notes", "Messages"][index]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func(): choose(index))
		navigation.add_child(button)
		tabs.append(button)
	if alloy:
		set_meta("native_window_extras",[weakref(tabs[3])])
	else:
		scroll = ScrollContainer.new(); scroll.custom_minimum_size = Vector2(580, 450); scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; content.add_child(scroll)
		body = VBoxContainer.new(); body.size_flags_horizontal = Control.SIZE_EXPAND_FILL; scroll.add_child(body)
	close_requested.connect(close_journal); reset()

func clear_body() -> void:
	if body == null: return
	for child in body.get_children(): body.remove_child(child); child.queue_free()

func reset() -> void:
	if is_instance_valid(native_skin): native_skin.reset_view()
	journal_lifetime += 1
	scroll_restore_pending = false
	wanted = false; view_id = -1; page = 0; state.clear(); positions.clear(); remove_meta("native_journal_failure"); clear_body(); hide()

func open() -> void:
	if wanted: present_if_ready(); return
	journal_lifetime += 1
	wanted = true
	if alloy_inputs == null:
		remove_meta("native_journal_failure"); clear_body(); body.add_child(Text.label({"text": "Waiting for the server journal…"}, 550))
		present_if_ready()
	request.emit({"kind": "journal-open", "page":page, "journalLifetime":journal_lifetime})

func present_if_ready() -> void:
	if not wanted: hide(); return
	if alloy_inputs != null:
		if not is_instance_valid(native_skin) or not native_skin.alloy_header.current_record(view_id) or not native_skin.display_ready():
			hide()
			return
	elif is_instance_valid(native_skin):
		if not native_skin.failure.is_empty():
			window_column.show()
			if is_instance_valid(native_skin.stage): native_skin.stage.hide()
			var message: String="Original journal unavailable: "+native_skin.failure
			if get_meta("native_journal_failure","")!=message:
				set_meta("native_journal_failure",message); clear_body(); body.add_child(Text.label({"text":message},550))
		elif not native_skin.display_ready(): hide(); return
	show(); move_to_front()

func close_journal() -> void:
	var was_wanted := wanted
	if alloy_inputs != null and is_instance_valid(native_skin): native_skin.reset_view()
	scroll_restore_revision += 1
	wanted = false; hide()
	if was_wanted: request.emit({"kind": "journal-close", "journalLifetime":journal_lifetime})

func choose(index: int) -> void:
	if wanted and view_id >= 0 and index>=0 and index<4 and index != page:
		request.emit({"kind": "journal-page", "viewId": view_id, "page": index})

func receive(message: Dictionary) -> void:
	if message.kind == "journal-closed": reset(); return
	if not wanted or message.kind != "journal-view": return
	if alloy_inputs != null:
		page = int(message.page)
		view_id = int(message.viewId)
		state = message.duplicate(true)
		if page == 2: native_skin.request_pages()
		native_skin.render()
		return
	# The visible scroll offset can still belong to the outgoing page until layout settles.
	if not scroll_restore_pending:
		if is_instance_valid(native_skin) and native_skin.layout_ready and page != 2:
			positions[page] = native_skin.quest_scroll.scroll_vertical
		elif scroll != null:
			positions[page] = scroll.scroll_vertical
	scroll_restore_pending = false
	page = int(message.page); view_id = int(message.viewId); state = message.duplicate(true); remove_meta("native_journal_failure"); clear_body()
	if is_instance_valid(native_skin) and native_skin.layout_ready: native_skin.render(); present_if_ready(); return
	for index in tabs.size(): tabs[index].disabled = index == page
	for entry in state.entries:
		body.add_child(Text.label(entry.title, 550)); body.add_child(Text.label(entry.description, 550)); body.add_child(HSeparator.new())
	if state.entries.is_empty(): body.add_child(Text.label({"text": "No entries in this category." if state.loaded else "Waiting for the server journal…"}, 550))
	defer_scroll_restore(scroll); _clamp()

func defer_scroll_restore(target: ScrollContainer) -> void:
	scroll_restore_revision += 1
	scroll_restore_pending = true
	_apply_scroll_restore.call_deferred(target, int(positions.get(page, 0)), scroll_restore_revision)

func _apply_scroll_restore(target: ScrollContainer, offset: int, revision: int) -> void:
	if not wanted or not scroll_restore_pending or revision != scroll_restore_revision: return
	scroll_restore_pending = false
	if is_instance_valid(target): target.scroll_vertical = offset
