extends Node
## Modal routing and map-note requests. The editable document, selection,
## text measurements, attachments and all displayed controls belong to CX.
const BACKEND := &"NwnAlloy"
const NotePanel = preload("res://systems/native_map_note_editor.gd").NotePanel
const Lease = preload("res://systems/native_data/modal_lease.gd")
const Capture = preload("res://systems/native_data/modal_button_capture.gd")
const Scrollbar = preload("res://systems/native_scrollbar.gd")
const Rail = preload("res://systems/native_data/scrollbar_layout.gd")
const Thumb = preload("res://systems/native_data/gui_scroll_range.gd")
const PartyScroll = preload("res://tools/alloy/party_scroll.gd")
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const BUTTONS := ["okbutton", "cancelbutton", "deletebutton"]

class NoteButton extends Button:
	var editor: WeakRef
	var model_name: String
	var bounds_ready := false

	func _has_point(local: Vector2) -> bool:
		var owner_note = editor.get_ref()
		return bounds_ready and is_visible_in_tree() and is_instance_valid(owner_note) \
			and owner_note.hit(get_global_transform_with_canvas() * local) == model_name

var owner_frame
var panel: NotePanel
var edit: Control
var title: Control
var bar: Scrollbar
var buttons := {}
var modal_lease := Lease.new()
var button_capture := Capture.new()
var serial := 0
var state := {}
var pending := false
var layout_ready := false
var failure := ""
var notice := ""
var _model := ""
var _controls := {}
var _generation := -1
var _view := -1
var _bound := -1
var _pixel: Callable
var _selecting := false
var _updating_range := false

func configure(frame, layout: Dictionary) -> void:
	owner_frame = frame
	_model = str(layout.get("Obj_ResRef", "")).to_lower()
	if _model.is_empty() or int(layout.get("Obj_Type", -1)) != 3:
		failure = "Missing map_pin_text panel model"
		return
	for child in layout.get("Obj_ChildList", []):
		var tag := str(child.get("Obj_Tag", "")).to_lower()
		if not _register(child, tag, 8 if tag == "pintextedit" else 9): return
		for nested in child.get("Obj_ChildList", []):
			if tag != "pintextedit" or str(nested.get("Obj_Tag", "")).to_lower() != "title":
				failure = "Unknown nested map_pin_text control"
				return
			if not _register(nested, "title", 5): return
	for tag in ["pintextedit", "title"] + BUTTONS:
		if not _controls.has(tag):
			failure = "Missing map_pin_text control " + tag
			return
	var ui = frame.desktop.owner_ui
	var surfaces = Lease.property(ui, "modal_surfaces")
	var canvas = Lease.property(ui, "layer")
	var parent: Node = ui.controls
	if is_instance_valid(surfaces) and canvas is CanvasLayer:
		parent = surfaces.create_root(ui.controls, canvas)
	panel = NotePanel.new()
	panel.pointer_capture = has_pointer_capture
	panel.cancel_pointer_capture = reset_pointer_capture
	parent.add_child(panel)
	panel.configure("Map Note", "map-note", Vector2(250, 160), frame.panel.settings_path)
	panel.window_column.hide()
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	panel.close_requested.connect(cancel)
	modal_lease.configure(panel, Lease.property(ui, "modal_order"), surfaces,
			parent.get_parent() if parent.get_parent() is CanvasLayer else null)
	modal_lease.bind_input(panel)
	modal_lease.admission_changed.connect(_admission_changed)
	panel.visibility_changed.connect(func():
		if not panel.is_visible_in_tree(): reset_pointer_capture())
	var stage := Control.new()
	panel.add_child(stage)
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title = Control.new()
	stage.add_child(title)
	title.gui_input.connect(panel._title_input)
	edit = Control.new()
	edit.set_meta(&"alloy_edit", true)
	edit.focus_mode = Control.FOCUS_ALL
	edit.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	stage.add_child(edit)
	edit.gui_input.connect(_edit_input)
	for tag in BUTTONS:
		var button := _button(tag)
		stage.add_child(button)
		button_capture.bind(button, allows_pointer_capture)
		buttons[tag] = button
	buttons.okbutton.pressed.connect(func(): submit("add" if state.get("type") == -1 else "change"))
	buttons.deletebutton.pressed.connect(submit.bind("delete"))
	buttons.cancelbutton.pressed.connect(cancel)
	_make_bar(stage)
	layout_ready = true
	panel.hide()

func _register(row: Dictionary, tag: String, kind: int) -> bool:
	if tag not in ["pintextedit", "title"] + BUTTONS or _controls.has(tag) or int(row.get("Obj_Type", -1)) != kind \
			or str(row.get("Obj_Caption", {}).get("AurString_Font", "")).is_empty() \
			or (kind != 5 and str(row.get("Obj_ResRef", "")).is_empty()):
		failure = "Malformed map_pin_text control " + tag
		return false
	_controls[tag] = row
	return true

func _button(tag: String) -> NoteButton:
	var button := NoteButton.new()
	button.model_name = tag
	button.editor = weakref(self)
	button.focus_mode = Control.FOCUS_NONE
	for style in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	return button

func _make_bar(stage: Control) -> void:
	# A range for the existing drag, wheel and repeat handlers. Its values
	# come from CX's TextDoc. No text container or art is rendered here.
	bar = Scrollbar.new()
	stage.add_child(bar)
	bar.alloy_input = true
	bar.alloy_pick = _bar_hit
	bar.range_control = VScrollBar.new()
	bar.range_control.hide()
	bar.add_child(bar.range_control)
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.set_process(false)
	for direction in ["up", "down"]:
		var arrow := _button("pb_scrl_" + direction)
		bar.add_child(arrow)
		bar.bind_arrow(arrow, direction)
	bar.watch_range()
	bar.range_control.value_changed.connect(_scrolled)
	bar.register_capture()
	bar.hide()

func _admission_changed(admitted: bool) -> void:
	if not admitted:
		panel.dragging = false
		reset_pointer_capture()
	elif panel.is_visible_in_tree() and not state.is_empty() and not pending:
		edit.grab_focus()

func allows_pointer_capture() -> bool:
	return layout_ready and is_instance_valid(panel) and panel.is_visible_in_tree() and not state.is_empty() \
			and _bound == serial and modal_lease.admits()

func has_pointer_capture() -> bool:
	return allows_pointer_capture() and (_selecting or button_capture.active() or bar.has_pointer_capture())

func _stop_selection() -> void:
	if not _selecting: return
	_selecting = false
	Lease.release_gui_pointer(edit)

func reset_pointer_capture() -> void:
	_stop_selection()
	button_capture.cancel()
	if is_instance_valid(bar):
		bar.cancel_drag()
		bar.stop_repeat()

func open(value: Dictionary) -> void:
	if not layout_ready or value.get("scope", []) != owner_frame.scope() \
			or value.get("viewId", -1) != owner_frame.panel.view_id or value.get("type") not in [-1, 1]: return
	reset_pointer_capture()
	serial += 1
	state = value.duplicate(true)
	pending = false
	notice = ""
	buttons.okbutton.disabled = false
	buttons.deletebutton.disabled = false
	buttons.deletebutton.visible = state.type == 1
	panel.show()
	panel.move_to_front()
	modal_lease.activate([serial])
	if modal_lease.admits(): edit.grab_focus()

func submit(operation: String) -> void:
	if pending or not allows_pointer_capture() or (state.type == -1 and operation != "add") \
			or (state.type == 1 and operation not in ["change", "delete"]): return
	var reply: Variant = _text(false)
	if not reply is Array: return
	var value := state.duplicate(true)
	value.operation = operation
	value.text = reply[0]
	value.editorSerial = serial
	if not owner_frame.submit_note(value): return
	pending = true
	_stop_selection()
	buttons.okbutton.disabled = true
	buttons.deletebutton.disabled = true
	notice = ""

func reject(message: String) -> void:
	if state.is_empty(): return
	pending = false
	buttons.okbutton.disabled = false
	buttons.deletebutton.disabled = false
	notice = message
	if modal_lease.admits(): edit.grab_focus()

func uncertain(message: String) -> void:
	if not state.is_empty(): notice = message

func cancel() -> void:
	reset_pointer_capture()
	modal_lease.retire()
	serial += 1
	state.clear()
	pending = false
	notice = ""
	if is_instance_valid(panel): panel.hide()

func close() -> void:
	cancel()
	modal_lease.close()
	layout_ready = false
	if is_instance_valid(bar): bar.close()
	if is_instance_valid(panel): panel.queue_free()

func _retire(generation: int, view: int) -> String:
	if _bound < 0: return ""
	if _generation != generation or _view != view: return "Stale map note retirement"
	var issue: String = ClassDB.class_call_static(BACKEND, &"note_close", generation, view, _bound)
	if issue.is_empty():
		_generation = -1
		_bound = -1
		_view = -1
		_pixel = Callable()
	return issue

func release(generation: int, view: int) -> String:
	cancel()
	return _retire(generation, view)

func _control(tag: String) -> String:
	var row: Dictionary = _controls[tag]
	var caption: Dictionary = row.Obj_Caption
	var label: String
	if tag == "pintextedit":
		label = state.text
	else:
		label = owner_frame.desktop.owner_ui.text.raw({"strRef":int(caption.Obj_StrRef)})
	var position_key := "Obj_Label_" if tag == "title" else "Obj_"
	return ClassDB.class_call_static(BACKEND, &"note_control", _generation, _view, _bound, tag,
			str(row.get("Obj_ResRef", "")).to_lower(), row[position_key + "X"], row[position_key + "Y"], row[position_key + "Z"],
			float(row.get("Obj_Label_Width", 0)), float(row.get("Obj_Label_Height", 0)), caption.AurString_Font, label,
			caption.AurString_AlignH, caption.AurString_AlignV, caption.AurString_ColorR, caption.AurString_ColorG,
			caption.AurString_ColorB, caption.AurString_ColorA)

func _bounds(tag: String) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"note_bounds", _generation, _view, _bound, tag)

func _place(control: Control, tag: String) -> String:
	var rect: Variant = _bounds(tag)
	if not rect is Rect2 or not rect.has_area(): return "Missing CX map note bounds for %s • %s" % [tag, rect]
	if control == panel:
		panel.custom_minimum_size = rect.size
		panel.size = rect.size
		panel._clamp()
	else:
		control.position = rect.position
		control.size = rect.size
	return ""

func _admit(generation: int, view: int) -> String:
	var issue: String = ClassDB.class_call_static(BACKEND, &"note_panel", generation, view, serial, _model)
	if not issue.is_empty(): return issue
	_generation = generation
	_view = view
	_bound = serial
	bar.alloy_owner = serial
	for tag in ["pintextedit", "title"] + BUTTONS:
		issue = _control(tag)
		if not issue.is_empty(): return issue
	issue = _place(panel, "panel")
	if not issue.is_empty(): return issue
	issue = _place(edit, "pintextedit")
	if not issue.is_empty(): return issue
	issue = _place(title, "title")
	if not issue.is_empty(): return issue
	for tag in BUTTONS:
		issue = _place(buttons[tag], tag)
		if not issue.is_empty(): return issue
		buttons[tag].bounds_ready = true
	return ""

func _publish_view() -> String:
	var at := panel.get_global_transform_with_canvas().origin
	var focused := edit.has_focus() and modal_lease.admits()
	return ClassDB.class_call_static(BACKEND, &"note_view", _generation, _view, _bound,
			roundi(at.x), roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(at.y) - roundi(panel.size.y),
			int(not pending), int(focused and not pending), notice)

func sync(generation: int, view: int, pixel: Callable) -> String:
	if not failure.is_empty(): return failure
	if not layout_ready: return "Map note controls are unavailable"
	if _bound >= 0 and _bound != serial:
		var retired := _retire(generation, view)
		if not retired.is_empty(): return retired
	if state.is_empty(): return ""
	if state.scope != owner_frame.scope() or state.viewId != view or owner_frame.alloy_view != view \
			or owner_frame.desktop.generation != generation or not pixel.is_valid():
		return "Stale CX map note"
	var issue := ""
	if _bound < 0:
		issue = _admit(generation, view)
		if not issue.is_empty(): return issue
	if _generation != generation or _view != view: return "Map note belongs to another area"
	_pixel = pixel
	issue = _publish_view()
	if not issue.is_empty(): return issue
	for tag in BUTTONS:
		var button: NoteButton = buttons[tag]
		var clip := ""
		if button.visible:
			match button.get_draw_mode():
				BaseButton.DRAW_NORMAL: clip = "up"
				BaseButton.DRAW_HOVER: clip = "hilite"
				BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: clip = "down"
				BaseButton.DRAW_DISABLED: clip = "disabled"
				_: return "Unknown map note button state"
		issue = ClassDB.class_call_static(BACKEND, &"note_clip", _generation, _view, _bound, tag, clip)
		if not issue.is_empty(): return issue
	return _scroll()

func _scroll() -> String:
	var metrics: Variant = ClassDB.class_call_static(BACKEND, &"note_metrics", _generation, _view, _bound)
	if not metrics is Array or metrics.size() != 4: return "Missing CX note metrics • " + str(metrics)
	var hooks: Variant = _bounds("scrollhooks")
	if not hooks is Rect2 or hooks.size.y <= 0.0: return "Invalid CX scroll hooks • " + str(hooks)
	var size_time := Rail.size_time(Rail.size_pixels(hooks.size.y))
	var span: Variant = ClassDB.class_call_static(BACKEND, &"note_scroll_span", _generation, _view, _bound, size_time)
	if not span is float or not is_finite(span) or span <= 0.0: return "Missing CX note rail • " + str(span)
	var height := float(metrics[2])
	if height <= 0 or metrics[3] < 0 or metrics[0] < 0 or metrics[1] < 0:
		return "Invalid CX note line metrics"
	_updating_range = true
	bar.line_step = height
	bar.range_control.max_value = metrics[0]
	# VisibleLines counts present lines (even zero). The page itself is the
	# full editable rectangle published by the StringGob.
	bar.range_control.page = edit.size.y
	bar.range_control.value = metrics[1]
	bar.refresh()
	_updating_range = false
	var maximum := bar.maximum()
	var thumb := Thumb.thumb(ceili(maximum) + 1, bar.visible_units(), span)
	var travel := Rail.thumb_travel(span, thumb.pixels)
	var offset := Rail.thumb_position(travel, bar.range_control.value, maximum)
	var issue: String = ClassDB.class_call_static(BACKEND, &"note_scroll", _generation, _view, _bound,
			thumb.time, offset, PartyScroll._clip(bar.up), PartyScroll._clip(bar.down))
	if not issue.is_empty(): return issue
	var bounds: Array[Rect2] = []
	for tag in ["scrollbar_simple", "thumb", "pb_scrl_up", "pb_scrl_down", "track"]:
		var rect: Variant = _bounds(tag)
		if not rect is Rect2: return "Missing CX note " + tag + " • " + str(rect)
		bounds.append(rect)
	if not bar.apply_alloy_bounds(bounds[0], bounds[1], bounds[2], bounds[3], bounds[4], travel):
		return "Invalid CX note scrollbar bounds"
	return ""

func _scrolled(value: float) -> void:
	if not _updating_range and allows_pointer_capture(): _send("scroll", "", roundi(value))

func _bar_hit(owner_serial: int, at: Vector2) -> String:
	return hit(at) if owner_serial == _bound else ""

func hit(at: Vector2) -> String:
	if not allows_pointer_capture() or not _pixel.is_valid(): return ""
	var point: Vector2i = _pixel.call(at)
	if point.x < 0: return ""
	var reply: String = ClassDB.class_call_static(BACKEND, &"note_hit", _generation, _view, _bound, point.x, point.y)
	if reply.begins_with("note_hit_error"):
		_fail(reply)
		return ""
	return reply

func _fail(issue: String) -> void:
	if not failure.is_empty() or issue.is_empty(): return
	failure = issue
	owner_frame.report_failure(issue)

func _text(selected: bool) -> Variant:
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"note_text", _generation, _view, _bound, int(selected))
	if reply is Array and reply.size() == 1 and reply[0] is String: return reply
	_fail("Missing CX map note text • " + str(reply))
	return null

func _send(action: String, text := "", value := 0, extend := false) -> void:
	if not allows_pointer_capture() or (pending and action != "scroll"): return
	if action == "insert":
		if text.is_empty(): return
		var bytes := Codec.encode(text, 0, true)
		if not bytes.ready or bytes.bytes.has(0):
			notice = "The active game code page cannot represent that text."
			return
	var issue := _publish_view()
	if issue.is_empty():
		issue = ClassDB.class_call_static(BACKEND, &"note_input", _generation, _view, _bound, action, text, value, int(extend))
	_fail(issue)

func _edit_input(event: InputEvent) -> void:
	if not allows_pointer_capture(): return
	if bar.wheel_input(event):
		edit.accept_event()
		return
	if pending: return
	var mode := ""
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			edit.grab_focus()
			if not Lease.acquire_gui_pointer(edit, _stop_selection):
				edit.accept_event()
				return
			_selecting = true
			mode = "double" if event.double_click else "shift" if event.shift_pressed else "down"
		elif _selecting:
			mode = "up"
			_stop_selection()
	elif event is InputEventMouseMotion and _selecting:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_stop_selection()
			return
		mode = "drag"
	if mode.is_empty(): return
	edit.accept_event()
	var pixel: Vector2i = _pixel.call(edit.get_global_transform_with_canvas() * event.position)
	if pixel.x < 0: return
	var issue := _publish_view()
	if issue.is_empty():
		issue = ClassDB.class_call_static(BACKEND, &"note_pointer", _generation, _view, _bound, pixel.x, pixel.y, mode)
	_fail(issue)

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not layout_ready or state.is_empty() \
			or not panel.is_visible_in_tree() or not modal_lease.admits(): return
	if event.keycode == KEY_ESCAPE:
		if event.pressed and not event.echo: cancel()
		get_viewport().set_input_as_handled()
		return
	if not edit.has_focus(): return
	get_viewport().set_input_as_handled()
	if not event.pressed or pending or _bound != serial: return
	var command: bool = event.is_command_or_control_pressed() and not event.alt_pressed
	if command:
		match event.keycode:
			KEY_A:
				_send("select_all")
				return
			KEY_C, KEY_X:
				var selected: Variant = _text(true)
				if selected is Array and not selected[0].is_empty():
					DisplayServer.clipboard_set(selected[0])
					if event.keycode == KEY_X: _send("cut")
				return
			KEY_V:
				_send("insert", DisplayServer.clipboard_get())
				return
	var action := ""
	match event.keycode:
		KEY_LEFT: action = "word_left" if command else "left"
		KEY_RIGHT: action = "word_right" if command else "right"
		KEY_UP: action = "up"
		KEY_DOWN: action = "down"
		KEY_HOME: action = "doc_home" if command else "home"
		KEY_END: action = "doc_end" if command else "end"
		KEY_BACKSPACE: action = "word_backspace" if command else "backspace"
		KEY_DELETE: action = "word_delete" if command else "delete"
		KEY_ENTER, KEY_KP_ENTER: _send("insert", "\n")
		_:
			if not command and event.unicode >= 32 and event.unicode != 127:
				_send("insert", String.chr(event.unicode))
	if not action.is_empty(): _send(action, "", 0, event.shift_pressed)
