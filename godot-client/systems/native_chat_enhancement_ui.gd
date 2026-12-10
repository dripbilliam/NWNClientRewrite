extends Node

const Model = preload("res://systems/native_data/chat_enhancement.gd")
const Tools = preload("res://systems/native_chat_tools.gd")

var skin: Node
var model: RefCounted
var profile := ""
var original_entry: LineEdit
var entries: Dictionary = {}
var tab_scroll: Dictionary = {}
var strip: HBoxContainer
var tabs: TabBar
var tools
var tools_layer: CanvasLayer
var save_timer: Timer
var completion: Dictionary = {}
var history_index := -1
var history_draft: Dictionary = {}
var history_preview := ""
var last_attention := -3000
var tell_notice_timer: Timer
var pending_tell_notice := 0
var refreshing := false

func configure(owner: Node) -> void:
	skin = owner
	original_entry = skin.panel.entry
	save_timer = Timer.new()
	save_timer.one_shot = true
	add_child(save_timer)
	save_timer.timeout.connect(flush)
	tell_notice_timer = Timer.new()
	tell_notice_timer.one_shot = true
	add_child(tell_notice_timer)
	tell_notice_timer.timeout.connect(func(): resolve_tell_notice(pending_tell_notice, false))
	skin.panel.visibility_changed.connect(panel_visibility_changed)

func panel_visibility_changed() -> void:
	if is_instance_valid(tools) and not skin.panel.is_visible_in_tree():
		tools.hide()

func set_profile(enabled: bool, next_profile: String) -> void:
	if not enabled:
		next_profile = ""
	if profile == next_profile:
		return
	var prior_focused: bool = skin.panel.entry.has_focus()
	close_profile()
	profile = next_profile
	if profile.is_empty():
		if prior_focused:
			original_entry.grab_focus()
		return
	if not is_instance_valid(strip):
		build_strip()
	model = Model.new()
	model.load_profile(skin.storage, profile)
	strip.show()
	refresh_tabs()
	show_entry(model.active, prior_focused)

func close_profile() -> void:
	if model == null:
		return
	flush()
	pending_tell_notice = 0
	tell_notice_timer.stop()
	if is_instance_valid(tools):
		tools.hide()
		tools.search.clear()
		tools.results.clear()
		tools.snippet.clear()
		tools.status.text = ""
	if is_instance_valid(strip):
		strip.hide()
	skin.panel.entry = original_entry
	original_entry.show()
	for entry in entries.values():
		skin.chat_fonts().unbind(entry)
		entry.hide()
		entry.queue_free()
	entries.clear()
	tab_scroll.clear()
	model = null
	profile = ""
	completion.clear()
	_clear_history_preview()

func build_strip() -> void:
	strip = HBoxContainer.new()
	strip.add_theme_constant_override("separation", 5)
	skin.stage.add_child(strip)
	tabs = TabBar.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.focus_mode = Control.FOCUS_NONE
	tabs.tab_changed.connect(select_tab)
	strip.add_child(tabs)
	for action in [["Find", true], ["Tools", false]]:
		var button := Button.new()
		button.text = action[0]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(open_tools.bind(bool(action[1])))
		strip.add_child(button)

func place(left: float, pane_top: float, width: float) -> void:
	if model == null or not is_instance_valid(strip):
		return
	strip.position = Vector2(left, maxf(0, pane_top - 27.0))
	strip.size = Vector2(width, 26)

func refresh_tabs() -> void:
	refreshing = true
	tabs.clear_tabs()
	for row in model.tabs():
		tabs.add_tab(row[1])
		tabs.set_tab_metadata(tabs.tab_count - 1, row[0])
		if row[0] == model.active:
			tabs.current_tab = tabs.tab_count - 1
	refreshing = false

func select_tab(index: int) -> void:
	if refreshing or model == null:
		return
	var tab := str(tabs.get_tab_metadata(index))
	if tab == model.active:
		return
	remember_scroll()
	show_entry(tab, skin.panel.entry.has_focus())
	restore_scroll()
	schedule_save()

func remember_scroll() -> void:
	var state := []
	for index in skin.panes.size():
		var pane: Dictionary = skin.panes[index]
		var snapshot: Dictionary = skin.scroll_snapshot(pane) if skin.scroll_restore.is_empty() else skin.scroll_restore[index].duplicate(true)
		if snapshot.has("anchor"):
			snapshot.trimmed = true
		state.append({"follow_end": pane.follow_end, "snapshot": snapshot})
	tab_scroll[model.active] = state

func restore_scroll() -> void:
	var state: Array = tab_scroll.get(model.active, [])
	if state.is_empty():
		for index in skin.panes.size():
			var follow := bool(skin.preferences.autoscroll)
			state.append({"follow_end": follow, "snapshot": {"position": 0.0, "anchor": {}, "trimmed": false}})
	skin.refresh_chat_tab(state.duplicate(true))

func show_entry(tab: String, focused: bool) -> void:
	var old: LineEdit = skin.panel.entry
	if not entries.has(tab):
		var editor := original_entry.duplicate(0) as LineEdit
		editor.text = ""
		editor.hide()
		skin.entry_clip.add_child(editor)
		editor.text_submitted.connect(skin.submit)
		editor.focus_entered.connect(skin.focused.bind(true))
		editor.focus_exited.connect(skin.focused.bind(false))
		editor.gui_input.connect(skin.entry_input)
		editor.minimum_size_changed.connect(skin.place_entry)
		editor.text_changed.connect(func(_text): schedule_save())
		skin.chat_fonts().bind(editor, skin.dialog_font_name())
		var draft: Dictionary = model.drafts.get(tab, {})
		editor.text = str(draft.get("text", ""))
		editor.caret_column = int(draft.get("caret", editor.text.length()))
		entries[tab] = editor
	var next: LineEdit = entries[tab]
	model.active = tab
	if old != next:
		_restore_history_draft()
		skin.panel.entry = next
		old.hide()
	next.show()
	completion.clear()
	_clear_history_preview()
	skin.refresh_modes()
	skin.place_entry()
	if focused:
		next.grab_focus()

func activate_tell(account: String) -> bool:
	if model == null or not model.pins.has(account):
		return false
	var key := Model.PIN_PREFIX + account
	for index in tabs.tab_count:
		if tabs.get_tab_metadata(index) == key:
			tabs.current_tab = index
			skin.panel.entry.grab_focus()
			return true
	return false

func refresh_font() -> void:
	for entry in entries.values():
		skin.chat_fonts().bind(entry, skin.dialog_font_name())

func open_tools(find: bool) -> void:
	if model == null or not skin.owner_ui.presentation_enabled:
		return
	if not is_instance_valid(tools):
		tools_layer = CanvasLayer.new()
		tools_layer.layer = 95
		add_child(tools_layer)
		tools = Tools.new()
		tools_layer.add_child(tools)
		tools.setup(self, skin.storage)
	tools.open(find)

func blocks_pointer(point: Vector2) -> bool:
	return (is_instance_valid(strip) and strip.is_visible_in_tree() and strip.get_global_rect().has_point(point)) or (is_instance_valid(tools) and tools.is_visible_in_tree() and tools.get_global_rect().has_point(point))

func remove_pin(account: String) -> void:
	var retired := Model.PIN_PREFIX + account
	var was_focused: bool = skin.panel.entry.has_focus()
	var retiring_active: bool = model.active == retired
	model.remove_pin(account)
	tab_scroll.erase(retired)
	if retiring_active:
		show_entry(model.active, was_focused)
	if entries.has(retired):
		var previous: LineEdit = entries[retired]
		skin.chat_fonts().unbind(previous)
		previous.queue_free()
		entries.erase(retired)
	settings_changed(not retiring_active)
	if retiring_active:
		refresh_tabs()
		restore_scroll()

func settings_changed(rebuild: bool) -> void:
	if rebuild:
		refresh_tabs()
		skin.refresh_chat_tab()
	schedule_save()

func schedule_save() -> void:
	if model != null and is_instance_valid(save_timer):
		save_timer.start(0.75)

func flush() -> void:
	if model == null:
		return
	save_timer.stop()
	for tab in entries:
		var editor: LineEdit = entries[tab]
		var draft := _editor_draft(editor)
		if editor == skin.panel.entry and _is_history_preview(editor):
			draft = history_draft
		if draft.text.is_empty():
			model.drafts.erase(tab)
		else:
			model.drafts[tab] = {"text": draft.text, "caret": draft.caret}
	if not model.save_profile() and is_instance_valid(tools):
		tools.status.text = "Chat preferences could not be saved."

func handle_entry_key(event: InputEventKey) -> bool:
	if model == null or event.shift_pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return false
	if event.keycode == KEY_TAB:
		return complete_name()
	if event.keycode not in [KEY_UP, KEY_DOWN] or not model.retain_sent:
		return false
	var editor: LineEdit = skin.panel.entry
	if history_index >= 0 and not _is_history_preview(editor):
		_clear_history_preview()
	var history: Array[Dictionary] = model.sent
	var step := -1 if event.keycode == KEY_UP else 1
	var cursor := history_index
	if cursor < 0:
		if step > 0:
			return true
		cursor = history.size()
		history_draft = _editor_draft(editor)
	cursor += step
	while cursor >= 0 and cursor < history.size():
		if history[cursor].tab == model.active:
			history_index = cursor
			replace_entry(history[cursor].text)
			history_preview = editor.text
			return true
		cursor += step
	if cursor >= history.size() and history_index >= 0:
		_restore_history_draft()
	return true

func dismiss_entry() -> void:
	_restore_history_draft()
	schedule_save()

static func _editor_draft(editor: LineEdit) -> Dictionary:
	return {
		"text": editor.text,
		"caret": editor.caret_column,
		"selection_start": editor.get_selection_from_column() if editor.has_selection() else 0,
		"selection_end": editor.get_selection_to_column() if editor.has_selection() else 0,
	}

func _is_history_preview(editor: LineEdit) -> bool:
	return history_index >= 0 and editor.text == history_preview

func _clear_history_preview() -> void:
	history_index = -1
	history_draft = {}
	history_preview = ""

func _restore_history_draft() -> void:
	var editor: LineEdit = skin.panel.entry
	if _is_history_preview(editor):
		replace_entry(history_draft.text)
		editor.select(int(history_draft.selection_start), int(history_draft.selection_end))
		editor.caret_column = int(history_draft.caret)
	_clear_history_preview()

func complete_name() -> bool:
	var current: String = skin.panel.entry.text
	# Adjacent Tab presses cycle from the original prefix. Other edits
	# invalidate that cycle and use the current roster from the start.
	var active_roster: Array = skin.player_roster()
	var original: String = completion.prefix if completion.get("last") == current else current
	var candidates := Model.name_completion(original, active_roster, skin.owner_ui.text)
	if candidates.is_empty():
		completion.clear()
		return false
	var index := 0
	if completion.get("last") == current:
		index = (int(completion.index) + 1) % candidates.names.size()
	var value := "/invite " + str(candidates.names[index]) if candidates.command == "/invite" else '%s "%s" ' % [candidates.command, candidates.names[index]]
	replace_entry(value)
	completion = {"prefix": original, "last": value, "index": index}
	return true

func replace_entry(value: String) -> void:
	var editor: LineEdit = skin.panel.entry
	editor.deselect()
	editor.delete_text(0, editor.text.length())
	editor.caret_column = 0
	editor.insert_text_at_caret(value)
	editor.caret_column = editor.text.length()
	schedule_save()

func insert_snippet(value: String) -> void:
	var editor: LineEdit = skin.panel.entry
	if editor.has_selection():
		var start := editor.get_selection_from_column()
		editor.delete_text(start, editor.get_selection_to_column())
		editor.caret_column = start
	editor.insert_text_at_caret(value)
	editor.grab_focus()
	schedule_save()

func sent(value: String) -> void:
	_clear_history_preview()
	model.remember(value)
	schedule_save()
	if is_instance_valid(tools) and tools.visible:
		tools.refresh_search(tools.search.text)

func received(row: Dictionary) -> void:
	if model == null:
		return
	if is_instance_valid(tools) and tools.visible and not tools.search.text.is_empty():
		tools.refresh_search(tools.search.text)
	if DisplayServer.get_name() != "headless":
		notify_tell(row, skin.get_window().has_focus())

func notify_tell(row: Dictionary, focused: bool) -> void:
	if model == null or not model.notify or not skin.owner_ui.presentation_enabled or focused:
		return
	var sender := int(row.get("objectId", -1))
	if int(row.get("channel", 0)) not in [4, 20] or sender <= 0 or sender == int(skin.owner_ui.controlled_id):
		return
	var now := Time.get_ticks_msec()
	if now - last_attention < 3000:
		return
	last_attention = now
	pending_tell_notice = maxi(1, Time.get_ticks_usec())
	tell_notice_timer.start(1.5)
	skin.owner_ui.request.emit({"kind": "chat-tell-notification", "requestId": pending_tell_notice})

func resolve_tell_notice(request_id: int, shown: bool) -> void:
	if pending_tell_notice == 0 or request_id != pending_tell_notice:
		return
	pending_tell_notice = 0
	tell_notice_timer.stop()
	if not shown and model != null and model.notify and skin.owner_ui.presentation_enabled:
		_request_taskbar_attention()

func _request_taskbar_attention() -> void:
	if DisplayServer.get_name() != "headless" and not skin.get_window().has_focus():
		DisplayServer.window_request_attention(skin.get_window().get_window_id())

func close() -> void:
	close_profile()
	if is_instance_valid(tools_layer):
		tools_layer.queue_free()
	if is_instance_valid(strip):
		strip.queue_free()
