extends "res://tools/alloy/cx_hud_strip.gd"

var pending: Dictionary = {}
var cancel_request_serial := 0
var hud_owner := -1
var _art_revision := -1

func _init() -> void:
	super(&"action_queue_pick", &"action_queue_bounds", &"action_queue_close")

func _retire(serial: int) -> void:
	pending.erase(serial)
	super(serial)

func _identity(row: Dictionary) -> Array:
	return [int(row.type), int(row.group), bool(row.get("special", false))]

func present(entries: Array) -> void:
	if _closed: return
	if _scope != _owner(): reset()
	_scope = _owner()
	var active := {}
	for row: Dictionary in entries:
		var serial := int(row.widgetSerial)
		if serial < 0 or active.has(serial):
			_failure = "Invalid replicated action serial " + str(serial)
			hide()
			return
		active[serial] = _identity(row)
	for serial in buttons.keys():
		if active.get(serial) != buttons[serial].get_meta("action_identity"): _retire(serial)
	if rows == entries: return
	rows = entries.duplicate(true)
	_dirty = true
	if rows.is_empty(): hide()
	for index in rows.size():
		var row: Dictionary = rows[index]
		var serial := int(row.widgetSerial)
		if not buttons.has(serial):
			var control := HudButton.new()
			control.hit = _pick
			control.set_meta("action_identity", active[serial])
			control.pressed.connect(_cancel.bind(serial, control))
			buttons[serial] = control
			add_child(control)
			tooltips.register_control(control)
		var button: HudButton = buttons[serial]
		button.slot = index
		button.tooltip_text = str(row.get("label", ""))

func _cancel(serial: int, button: HudButton) -> void:
	if not _current() or _dirty or not is_visible_in_tree() or native_view < 0 \
			or buttons.get(serial) != button or pending.has(serial): return
	var row: Dictionary = rows[button.slot]
	if int(row.widgetSerial) != serial or button.get_meta("action_identity") != _identity(row): return
	for action: Dictionary in desktop.actor().get("playerState", {}).get("actionQueue", []):
		if int(action.widgetSerial) != serial or _identity(action) != _identity(row): continue
		cancel_request_serial += 1
		pending[serial] = cancel_request_serial
		desktop.command({"kind":"native-cancel-action", "actionId":int(action.type), "groupId":int(action.group),
			"widgetSerial":serial, "clientKnownLifetime":_scope[4], "requestId":cancel_request_serial})
		return

func rejected(request_id: int) -> bool:
	var serial: Variant = pending.find_key(request_id)
	if serial == null: return false
	pending.erase(serial)
	return true

func release(generation: int) -> String:
	hud_owner = -1
	_art_revision = -1
	return _release_view(generation)

func sync(generation: int) -> String:
	if not _failure.is_empty(): return _failure
	if _closed: return _release_view(generation)
	# Supply the active HUD's static icon names when it opens. A later
	# server action can still refer to a spell or feat icon of its own.
	var text = desktop.rules.text
	var art_revision: int = text.table_revision("actions")
	if hud_owner != desktop.actor_id or _art_revision != art_revision:
		var icons := {}
		for row: Dictionary in text.tables.get("actions", {}).get("orderedRows", []):
			var icon: String = desktop.rules.action_icon(row)
			if not icon.is_empty(): icons[icon] = true
		var reply: String = ClassDB.class_call_static(BACKEND, &"action_queue_art", generation, desktop.actor_id, icons.keys())
		if not reply.is_empty(): return reply
		hud_owner = desktop.actor_id
		_art_revision = art_revision
	if rows.is_empty() or not _current(): return _release_view(generation)
	if desktop.generation != generation or native_view >= 0 and (native_generation != generation or native_owner != desktop.actor_id):
		return "Stale action queue owner"
	var extent := Vector2i(get_viewport().get_visible_rect().size.round())
	var result := ""
	if _dirty or native_view < 0 or extent != _logical_size:
		_publication += 1
		result = ClassDB.class_call_static(BACKEND, &"action_queue_open", generation, desktop.actor_id, _publication, extent.x, extent.y, rows.size())
		if not result.is_empty(): return result
		native_owner = desktop.actor_id
		native_generation = generation
		native_view = _publication
		_logical_size = extent
		_pixel = Callable()
		_dirty = false
	for index in rows.size():
		var row: Dictionary = rows[index]
		var serial := int(row.widgetSerial)
		var button: HudButton = buttons[serial]
		var clip := "down" if button.is_pressed() else ("hilite" if button.is_hovered() else "up")
		result = ClassDB.class_call_static(BACKEND, &"action_queue_button", generation, native_owner, native_view,
			index, serial, clip, str(row.get("icon", "")), int(pending.has(serial)))
		if not result.is_empty(): return result
	return ""
