extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
signal rendered(kind: String)
signal door_check_again_requested
signal door_override_requested
const Text = preload("res://systems/server_text.gd")
const DoorPanel = preload("res://systems/arelith_door_panel.gd")
const DOOR_PREFERRED_SIZE := Vector2(440, 552)
const DOOR_SIZE_KEY := "local-dialog-door-checks"
var body: RichTextLabel
var replies: VBoxContainer
var end_button: Button
var entry_id := -1
var pending := false
var opened := false
var reply_ids: Array[int] = []
var reply_available: Array[bool] = []
var rows: Array=[]
var serial:=0
var local_end:=false
var speaker_id:=-1
var native_skin
var modal_order
var entry_rich: Dictionary={}
var failure_notice: RichTextLabel
var door_reply_allowed: Callable
var _door_state: Dictionary = {}
var _door_panel: DoorPanel
var _stock_dialog_minimum_size := Vector2.ZERO
var _stock_dialog_size := Vector2.ZERO
var _stock_dialog_position := Vector2.ZERO
var _door_preferred_size := DOOR_PREFERRED_SIZE
var _door_resize_origin := Vector2.ZERO
var _door_resize_previous := Vector2.ZERO
var _door_resizing := false

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	close_hides = false
	configure("Conversation", "local-dialog", Vector2(550, 200), storage)
	body = Text.label({}, 540)
	body.custom_minimum_size.y = 75
	content.add_child(body)
	var scroller := ScrollContainer.new()
	scroller.custom_minimum_size = Vector2(560, 280)
	content.add_child(scroller)
	replies = VBoxContainer.new()
	replies.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(replies)
	end_button = Button.new()
	end_button.text = "End conversation"
	end_button.focus_mode = Control.FOCUS_NONE
	end_button.pressed.connect(func(): choose(4294967295, true))
	content.add_child(end_button)
	failure_notice=Text.label({},540); failure_notice.hide(); content.add_child(failure_notice)
	close_requested.connect(func(): choose(4294967295, true))
	reset()

func clear_replies() -> void:
	for child in replies.get_children():
		replies.remove_child(child)
		child.queue_free()
	reply_ids.clear()
	reply_available.clear(); rows.clear()

func reset_scroll(child: Control) -> void:
	var scroller := child.get_parent() as ScrollContainer
	if scroller != null:
		scroller.scroll_vertical = 0

func reset() -> void:
	serial+=1; local_end=false; speaker_id=-1
	opened = false
	entry_id = -1
	pending = false
	clear_replies()
	_set_door_state({})
	body.clear()
	entry_rich.clear()
	if is_instance_valid(failure_notice): failure_notice.hide()
	hide()

func present_if_ready() -> void:
	if not opened: hide(); return
	if door_panel_active():
		window_column.hide()
		if is_instance_valid(native_skin) and is_instance_valid(native_skin.stage):
			native_skin.stage.hide()
		_door_panel.show()
		show()
		move_to_front()
		return
	if is_instance_valid(native_skin):
		var failure: String=native_skin.art_failure()
		if not failure.is_empty():
			window_column.show()
			if is_instance_valid(native_skin.stage): native_skin.stage.hide()
			failure_notice.text="Original conversation unavailable: "+failure
			failure_notice.show()
		elif not native_skin.display_ready(): hide(); return
		else:
			failure_notice.hide()
			if is_instance_valid(native_skin.stage): native_skin.stage.show()
	show(); move_to_front()

func present(message: Dictionary) -> void:
	match message.kind:
		"dialog-close": reset()
		"dialog-entry":
			serial+=1; speaker_id=int(message.get("speakerId",-1)); local_end=false
			opened = true
			entry_id = -1
			pending = false
			end_button.disabled = true
			clear_replies()
			_set_door_state({})
			entry_rich=message.get("rich", {"text": message.get("text", "")}).duplicate(true)
			Text.set_text(body, entry_rich)
			reset_scroll(body)
			reset_scroll(replies)
			present_if_ready()
			rendered.emit(str(message.kind))
		"dialog-replies":
			if not opened:
				return
			var next_entry_id := int(message.entryId)
			if entry_id >= 0 and next_entry_id != entry_id:
				reset_scroll(replies)
			clear_replies()
			serial+=1; local_end=bool(message.get("localEnd",false))
			entry_id = next_entry_id
			pending = false
			end_button.disabled = false
			for row in message.replies:
				var reply_id := int(row.id)
				var server_available := bool(row.get("server_available", row.get("available", true)))
				var bound:=serial; var index:=reply_ids.size()
				reply_ids.append(reply_id)
				reply_available.append(server_available)
				var presentation_row: Dictionary = row.duplicate(true)
				presentation_row["server_available"] = server_available
				presentation_row["available"] = server_available
				rows.append(presentation_row)
				var button := Text.reply_button(row.get("rich", {"text": row.get("text", "")}), reply_ids.size())
				button.disabled=not server_available
				var handle: WeakRef=weakref(button)
				button.pressed.connect(func():
					if bound==serial and index<reply_ids.size() and reply_available[index] and replies.get_child(index)==handle.get_ref(): choose(reply_id))
				replies.add_child(button)
			_set_door_state(message.get("door_checks", {}))
			rendered.emit(str(message.kind))
			if door_panel_active():
				present_if_ready()
		"dialog-error":
			if int(message.get("entryId", -1)) != entry_id:
				return
			pending = false
			for index in replies.get_child_count(): replies.get_child(index).disabled=not reply_available[index]
			if door_panel_active():
				_door_state["can_repeat"] = false
				var failure := str(message.get("text", "")).strip_edges()
				_door_state["error"] = tr("The server did not accept that choice.") if failure.is_empty() else failure
				_render_door_panel()
			end_button.disabled = entry_id < 0
			rendered.emit(str(message.kind))
		"dialog-selected":
			# Original6fbbc0 updates the matching reply, not the speaker's entry.
			if opened and int(message.get("field1",-1))==entry_id:
				var found:=-1
				for index in reply_ids.size():
					if reply_ids[index]==int(message.field0): found=index; break
				if found>=0:
					rows[found].rich=message.get("rich",{}); rows[found].selected=true
				else:
					reply_ids.append(int(message.field0)); reply_available.append(false); rows.append({"id":int(message.field0),"rich":message.get("rich",{}),"available":false,"server_available":false,"selected":true,"offered":false})
					var button:=Text.reply_button(message.get("rich",{}),reply_ids.size()); button.disabled=true; replies.add_child(button)
				if door_panel_active():
					_render_door_panel()
				rendered.emit(str(message.kind))

func door_panel_active() -> bool:
	return not _door_state.is_empty()

func update_door_checks(state: Dictionary) -> void:
	if not opened or entry_id < 0:
		return
	var was_active := door_panel_active()
	if not state.is_empty() and _door_state.has("error"):
		state = state.duplicate()
		state["error"] = _door_state["error"]
	_set_door_state(state)
	if was_active != door_panel_active():
		rendered.emit("dialog-replies")
		present_if_ready()

func _set_door_state(state: Dictionary) -> void:
	var was_active := door_panel_active()
	_door_state = state.duplicate()
	var active := door_panel_active()
	if not was_active and not active:
		return
	var blocked_ids: Array = _door_state.get("policy_blocked_ids", [])
	for index in reply_ids.size():
		var row: Dictionary = rows[index]
		var enabled := bool(row.get("server_available", true)) and not blocked_ids.has(reply_ids[index])
		row["available"] = enabled
		reply_available[index] = enabled
		replies.get_child(index).disabled = pending or not enabled
	if active:
		if not was_active:
			_open_door_panel()
		_render_door_panel()
	else:
		_close_door_panel()

func _open_door_panel() -> void:
	if not is_instance_valid(_door_panel):
		_door_panel = DoorPanel.new()
		_door_panel.setup()
		_door_panel.requested.connect(choose)
		_door_panel.check_again_requested.connect(door_check_again_requested.emit)
		_door_panel.override_requested.connect(door_override_requested.emit)
		_door_panel.resize_started.connect(_begin_door_resize)
		_door_panel.resize_changed.connect(_resize_door_panel)
		_door_panel.resize_finished.connect(_finish_door_resize)
		add_child(_door_panel)
		_load_door_size()
	_stock_dialog_minimum_size = custom_minimum_size
	_stock_dialog_size = size
	_stock_dialog_position = position
	custom_minimum_size = Vector2.ZERO
	window_column.hide()
	if is_instance_valid(native_skin) and is_instance_valid(native_skin.stage):
		native_skin.stage.hide()
	_door_panel.show()
	call_deferred("_clamp")

func _close_door_panel() -> void:
	_door_panel.hide()
	custom_minimum_size = _stock_dialog_minimum_size
	size = _stock_dialog_size
	if not stock_window_position:
		position = _stock_dialog_position
	window_column.visible = not is_instance_valid(native_skin) or not is_instance_valid(native_skin.stage)

func _render_door_panel() -> void:
	var panel_state := _door_state.duplicate()
	panel_state["busy"] = pending or bool(_door_state.get("busy", false))
	var trap_id := int(_door_state.get("trap_reply_id", -1))
	var primary_ids: Array = _door_state.get("primary_reply_ids", [])
	var choices: Array[Dictionary] = []
	for index in rows.size():
		var row: Dictionary = rows[index]
		if not bool(row.get("offered", true)):
			continue
		var rich: Dictionary = row.get("rich", {})
		var id := reply_ids[index]
		var shortcut := str((index + 1) % 10) if index < 10 else ""
		var choice := {"id": id, "label": str(rich.get("text", row.get("text", ""))), "shortcut": shortcut,
			"enabled": reply_available[index], "trap": id == trap_id, "primary": primary_ids.has(id)}
		if id == trap_id:
			choices.push_front(choice)
		else:
			choices.append(choice)
	panel_state["choices"] = choices
	_door_panel.render(entry_rich, panel_state)

func _clamp() -> void:
	if not door_panel_active():
		super._clamp()
		return
	_fit_door_panel(_door_preferred_size)
	if stock_window_position or _door_resizing:
		return
	if hud_layout_active:
		super._clamp()
	var bounds := _door_viewport_bounds()
	var scaled_size := size * scale.abs()
	position = position.clamp(bounds.position, bounds.position + (bounds.size - scaled_size).max(Vector2.ZERO))

func apply_stock_window_position(value: Vector2) -> void:
	super.apply_stock_window_position(value)
	if door_panel_active():
		_fit_door_panel(_door_preferred_size)

func _door_viewport_bounds() -> Rect2:
	var bounds := get_viewport_rect()
	var parent_canvas := get_parent() as CanvasItem
	if not is_instance_valid(parent_canvas):
		return bounds
	var inverse := parent_canvas.get_global_transform_with_canvas().affine_inverse()
	var start := inverse * bounds.position
	return Rect2(start, inverse * bounds.end - start).abs()

func _fit_door_panel(requested_size: Vector2) -> void:
	var bounds := _door_viewport_bounds()
	var extent := bounds.size
	if stock_window_position or _door_resizing:
		extent = bounds.end - position.max(bounds.position)
	var fit := (extent - Vector2(4, 4)).max(Vector2.ONE) / scale.abs().max(Vector2(0.01, 0.01))
	var minimum := DoorPanel.MINIMUM_SIZE.min(fit)
	if _door_panel.custom_minimum_size != minimum:
		_door_panel.custom_minimum_size = minimum
	var target := requested_size.clamp(minimum, fit)
	if not size.is_equal_approx(target):
		size = target

func _begin_door_resize() -> void:
	_door_resize_origin = size
	_door_resize_previous = _door_preferred_size
	_door_resizing = true
	move_to_front()

func _resize_door_panel(offset: Vector2) -> void:
	if not door_panel_active() or not _door_resizing or not offset.is_finite():
		return
	_fit_door_panel(_door_resize_origin + offset)
	_door_preferred_size = _door_resize_previous if size.is_equal_approx(_door_resize_origin) else size

func _finish_door_resize() -> void:
	_door_resizing = false
	if _door_preferred_size.is_equal_approx(_door_resize_previous) or settings_path.is_empty():
		return
	var config := ConfigFile.new()
	if config.load(settings_path) not in [OK, ERR_FILE_NOT_FOUND]:
		return
	config.set_value("sizes", DOOR_SIZE_KEY, _door_preferred_size)
	config.save(settings_path)

func _load_door_size() -> void:
	if settings_path.is_empty():
		return
	var config := ConfigFile.new()
	if config.load(settings_path) != OK:
		return
	var saved: Variant = config.get_value("sizes", DOOR_SIZE_KEY, DOOR_PREFERRED_SIZE)
	if saved is Vector2 and saved.is_finite() and saved.x > 0.0 and saved.y > 0.0:
		_door_preferred_size = saved

func available(reply_id: int) -> bool:
	for index in reply_ids.size():
		if reply_ids[index]==reply_id and reply_available[index]: return true
	return false
func choose(reply_id: int, abort: bool = false) -> void:
	if not opened or entry_id < 0 or pending or not abort and not available(reply_id):
		return
	if not abort and door_reply_allowed.is_valid() and not door_reply_allowed.call(reply_id):
		return
	if local_end: reset(); return
	pending = true
	for button in replies.get_children():
		button.disabled = true
	if door_panel_active():
		_door_state.erase("error")
		_render_door_panel()
	end_button.disabled = true
	rendered.emit("dialog-pending")
	request.emit({"kind": "reply", "entryId": entry_id, "replyId": reply_id, "abort": abort})

func _title_input(event: InputEvent) -> void:
	if is_instance_valid(native_skin) and int(native_skin.design.get("placement", 0)) != 0:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			move_to_front()
		return
	super._title_input(event)

func _save() -> void:
	if is_instance_valid(native_skin) and not stock_window_position and not _stock_window_drag_locked:
		var snap := int(native_skin.window_design.get("snap", 0))
		if snap > 0:
			position = Appearance.snap(position, snap)
			_clamp()
	super._save()

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed or event.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	for sibling in get_parent().get_children():
		if sibling is PanelContainer and sibling.visible and sibling.get_index() > get_index():
			return
	if event.keycode == KEY_ESCAPE:
		choose(4294967295, true)
		get_viewport().set_input_as_handled()
	elif event.keycode >= KEY_0 and event.keycode <= KEY_9:
		if is_instance_valid(modal_order) and modal_order.has_live_top():
			return
		var index: int = 9 if event.keycode == KEY_0 else int(event.keycode) - KEY_1
		if index < reply_ids.size() and reply_available[index]:
			choose(reply_ids[index])
			get_viewport().set_input_as_handled()
