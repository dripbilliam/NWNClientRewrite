extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
signal recipe_selected(id: int)
signal door_check_again_requested
signal door_override_requested
const DoorPanel = preload("res://systems/arelith_door_panel.gd")
const DialogPanel = preload("res://systems/arelith_dialog_panel.gd")
const CraftPanel = preload("res://systems/arelith_crafting_panel.gd")
const CraftPolicy = preload("res://systems/native_data/arelith_crafting_policy.gd")
const CRAFT_PREFERRED_SIZE := Vector2(504, 484)
const CRAFT_SIZE_KEY := "local-dialog-crafting"
const DOOR_PREFERRED_SIZE := Vector2(440, 552)
const DOOR_SIZE_KEY := "local-dialog-door-checks"
var entry_id := -1
var pending := false
var opened := false
var reply_ids: Array[int] = []
var reply_available: Array[bool] = []
var rows: Array=[]
var serial:=0
var local_end:=false
var owner_id:=-1
var actor_id:=-1
var speaker_id:=-1
var entry_rich: Dictionary={}
var crafting: Dictionary = {}
var door_reply_allowed: Callable
var _door_state: Dictionary = {}
var _door_panel: DoorPanel
var _craft_panel: CraftPanel
var _custom_panel: DialogPanel
var _size_key := ""
var _saved_sizes := {}
var _stock_dialog_minimum_size := Vector2.ZERO
var _stock_dialog_size := Vector2.ZERO
var _custom_preferred_size := DOOR_PREFERRED_SIZE
var _custom_resize_origin := Vector2.ZERO
var _custom_resize_previous := Vector2.ZERO
var _custom_resizing := false

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	# CX owns the conversation. Only the optional Arelith helpers need a
	# separate movable input surface.
	close_hides = false
	settings_path = storage
	set_process_input(false)
	reset()

func clear_replies() -> void:
	reply_ids.clear()
	reply_available.clear()
	rows.clear()

func reset() -> void:
	_set_crafting({})
	serial+=1; local_end=false; owner_id=-1; actor_id=-1; speaker_id=-1
	opened = false
	entry_id = -1
	pending = false
	clear_replies()
	_set_door_state({})
	entry_rich = {}
	hide()

func present_if_ready() -> void:
	if not opened or not custom_panel_active():
		hide()
		return
	_custom_panel.show()
	show()
	move_to_front()

func present(message: Dictionary) -> void:
	match message.kind:
		"dialog-close": reset()
		"dialog-entry":
			serial+=1; speaker_id=int(message.get("speakerId",-1)); local_end=false
			owner_id = int(message.get("ownerId", -1))
			actor_id = int(message.get("actorId", -1))
			opened = true
			entry_id = -1
			pending = false
			clear_replies()
			_set_door_state({})
			entry_rich = message.get("rich", {})
			_set_crafting(message.get("crafting", {}))
			present_if_ready()
		"dialog-replies":
			if not opened:
				return
			clear_replies()
			serial+=1; local_end=bool(message.get("localEnd",false))
			entry_id = int(message.entryId)
			pending = false
			var helpers := crafting_panel_active() or message.has("door_checks")
			for row in message.replies:
				var reply_id := int(row.id)
				reply_ids.append(reply_id)
				if not helpers: continue
				var server_available := bool(row.get("server_available", row.get("available", false)))
				reply_available.append(server_available)
				var presentation_row: Dictionary = row.duplicate(true)
				presentation_row["server_available"] = server_available
				presentation_row["available"] = server_available
				rows.append(presentation_row)
			_set_door_state(message.get("door_checks", {}))
			if crafting_panel_active():
				# Verify the workstation once. Only show search on pages where
				# production by ID is currently offered and usable.
				crafting.root = CraftPolicy.production_reply(entry_rich, rows) >= 0
				if not crafting.root and not crafting.confirmed:
					_set_crafting({})
				else:
					crafting.confirmed = true
					if crafting.root:
						_show_crafting()
					elif _custom_panel != null and _custom_panel == _craft_panel:
						_close_custom_panel()
			present_if_ready()
		"dialog-error":
			if int(message.get("entryId", -1)) != entry_id:
				return
			pending = false
			if door_panel_active():
				_door_state["can_repeat"] = false
				var failure := str(message.get("text", "")).strip_edges()
				_door_state["error"] = tr("The server did not accept that choice.") if failure.is_empty() else failure
				_render_door_panel()
			if _custom_panel != null and _custom_panel == _craft_panel:
				_craft_panel.set_busy(false, str(message.get("text", tr("Choice unavailable."))))
		"dialog-selected":
			# Only the current workstation needs the selected reply text.
			if not crafting_panel_active() or not opened or int(message.get("field1", -1)) != entry_id:
				return
			for index in rows.size():
				if reply_ids[index] == int(message.field0):
					rows[index].rich = message.get("rich", {})
					rows[index].selected = true
					break

func custom_panel_active() -> bool:
	return is_instance_valid(_custom_panel)

func crafting_panel_active() -> bool:
	return not crafting.is_empty()

func release_crafting_panel() -> void:
	if not crafting_panel_active(): return
	_set_crafting({})
	present_if_ready()

func _set_crafting(details: Dictionary) -> void:
	crafting = details.duplicate()
	# Keep the workstation scope across pages. Show search only when the
	# current page offers the selectable production-by-ID reply.
	if _custom_panel != null and _custom_panel == _craft_panel:
		_close_custom_panel()

func _show_crafting() -> void:
	if not is_instance_valid(_craft_panel):
		_craft_panel = CraftPanel.new()
		_craft_panel.setup()
		_craft_panel.header.gui_input.connect(_title_input)
		_craft_panel.recipe_selected.connect(recipe_selected.emit)
		_attach_custom_panel(_craft_panel)
	_craft_panel.render(crafting, pending)
	if _custom_panel != _craft_panel:
		_open_custom_panel(_craft_panel, CRAFT_SIZE_KEY, CRAFT_PREFERRED_SIZE)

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
		present_if_ready()

func _set_door_state(state: Dictionary) -> void:
	var was_active := door_panel_active()
	_door_state = state.duplicate()
	var active := door_panel_active()
	if not was_active and not active:
		return
	var blocked_ids: Array = _door_state.get("policy_blocked_ids", [])
	for index in rows.size():
		var row: Dictionary = rows[index]
		var enabled := bool(row.get("server_available", true)) and not blocked_ids.has(reply_ids[index])
		row["available"] = enabled
		reply_available[index] = enabled
	if active:
		if not was_active:
			_set_crafting({})
			_open_door_panel()
		_render_door_panel()
	else:
		_close_custom_panel()

func _open_door_panel() -> void:
	if not is_instance_valid(_door_panel):
		_door_panel = DoorPanel.new()
		_door_panel.setup()
		_door_panel.header.gui_input.connect(_title_input)
		_door_panel.check_again_requested.connect(door_check_again_requested.emit)
		_door_panel.override_requested.connect(door_override_requested.emit)
		_attach_custom_panel(_door_panel)
	_open_custom_panel(_door_panel, DOOR_SIZE_KEY, DOOR_PREFERRED_SIZE)

func _attach_custom_panel(panel: DialogPanel) -> void:
	panel.resize_started.connect(_begin_custom_resize)
	panel.resize_changed.connect(_resize_custom_panel)
	panel.resize_finished.connect(_finish_custom_resize)
	add_child(panel)

func _open_custom_panel(panel: DialogPanel, key: String, preferred: Vector2) -> void:
	if layout_key.is_empty():
		configure_placement("", "local-dialog-assist", Vector2(12, 100), settings_path)
		add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	set_process_input(true)
	_custom_panel = panel
	_size_key = key
	_custom_preferred_size = _saved_sizes.get(key, preferred)
	if not _saved_sizes.has(key):
		_load_custom_size()
		_saved_sizes[key] = _custom_preferred_size
	_stock_dialog_minimum_size = custom_minimum_size
	_stock_dialog_size = size
	custom_minimum_size = Vector2.ZERO
	_custom_panel.show()
	_clamp()
	call_deferred("_clamp")

func _close_custom_panel() -> void:
	_custom_panel.hide()
	_custom_panel = null
	custom_minimum_size = _stock_dialog_minimum_size
	size = _stock_dialog_size
	dragging = false
	set_process_input(false)
	hide()

func _render_door_panel() -> void:
	var panel_state := _door_state.duplicate()
	panel_state["busy"] = pending or bool(_door_state.get("busy", false))
	_door_panel.render(panel_state)

func _clamp() -> void:
	if not custom_panel_active(): return
	_fit_custom_panel(_custom_preferred_size)
	if stock_window_position or _custom_resizing:
		return
	if hud_layout_active:
		super._clamp()
	var bounds := _custom_viewport_bounds()
	var scaled_size := size * scale.abs()
	position = position.clamp(bounds.position, bounds.position + (bounds.size - scaled_size).max(Vector2.ZERO))

func apply_stock_window_position(value: Vector2) -> void:
	super.apply_stock_window_position(value)
	if custom_panel_active():
		_fit_custom_panel(_custom_preferred_size)

func _custom_viewport_bounds() -> Rect2:
	var bounds := get_viewport_rect()
	var parent_canvas := get_parent() as CanvasItem
	if not is_instance_valid(parent_canvas):
		return bounds
	var inverse := parent_canvas.get_global_transform_with_canvas().affine_inverse()
	var start := inverse * bounds.position
	return Rect2(start, inverse * bounds.end - start).abs()

func _fit_custom_panel(requested_size: Vector2) -> void:
	var bounds := _custom_viewport_bounds()
	var extent := bounds.size
	if stock_window_position or _custom_resizing:
		extent = bounds.end - position.max(bounds.position)
	var fit := (extent - Vector2(4, 4)).max(Vector2.ONE) / scale.abs().max(Vector2(0.01, 0.01))
	var minimum := DialogPanel.MINIMUM_SIZE.min(fit)
	if _custom_panel.custom_minimum_size != minimum:
		_custom_panel.custom_minimum_size = minimum
	var target := requested_size.clamp(minimum, fit)
	if not size.is_equal_approx(target):
		size = target

func _begin_custom_resize() -> void:
	_custom_resize_origin = size
	_custom_resize_previous = _custom_preferred_size
	_custom_resizing = true
	move_to_front()

func _resize_custom_panel(offset: Vector2) -> void:
	if not custom_panel_active() or not _custom_resizing or not offset.is_finite():
		return
	_fit_custom_panel(_custom_resize_origin + offset)
	_custom_preferred_size = _custom_resize_previous if size.is_equal_approx(_custom_resize_origin) else size

func _finish_custom_resize() -> void:
	_custom_resizing = false
	_saved_sizes[_size_key] = _custom_preferred_size
	if _custom_preferred_size.is_equal_approx(_custom_resize_previous) or settings_path.is_empty():
		return
	var config := ConfigFile.new()
	if config.load(settings_path) not in [OK, ERR_FILE_NOT_FOUND]:
		return
	config.set_value("sizes", _size_key, _custom_preferred_size)
	config.save(settings_path)

func _load_custom_size() -> void:
	if settings_path.is_empty():
		return
	var config := ConfigFile.new()
	if config.load(settings_path) != OK:
		return
	var saved: Variant = config.get_value("sizes", _size_key, _custom_preferred_size)
	if saved is Vector2 and saved.is_finite() and saved.x > 0.0 and saved.y > 0.0:
		_custom_preferred_size = saved

func available(reply_id: int) -> bool:
	for index in reply_available.size():
		if reply_ids[index]==reply_id and reply_available[index]: return true
	return false

func receive_cx(owner: int, page: int, reply: int, abort: bool) -> bool:
	if not opened or pending or local_end or actor_id < 0 or owner < 0 or page < 0 \
			or owner != owner_id or page != entry_id:
		return false
	# CX selected the reply. Only Arelith's live door policy may veto it.
	if not abort and door_reply_allowed.is_valid() and not door_reply_allowed.call(reply):
		return false
	mark_reply_pending()
	request.emit({"kind":"reply", "actorId":actor_id, "ownerId":owner_id, "entryId":entry_id,
		"replyId":reply, "abort":abort})
	return true

func choose(reply_id: int, abort: bool = false) -> void:
	if not opened or entry_id < 0 or pending or not abort and not available(reply_id):
		return
	receive_cx(owner_id, entry_id, reply_id, abort)

func mark_reply_pending() -> void:
	pending = true
	if door_panel_active():
		_door_state.erase("error")
		_render_door_panel()
	if _custom_panel != null and _custom_panel == _craft_panel: _craft_panel.set_busy(true)
