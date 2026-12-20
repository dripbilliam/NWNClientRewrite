extends "res://tools/alloy/cx_hud_strip.gd"

var _published_owner: Array = []

func _init() -> void:
	super(&"effect_pick", &"effect_bounds", &"effect_close")

func present(entries: Array) -> void:
	if _closed: return
	var current := _owner()
	if current != _scope: reset()
	_scope = current
	if rows == entries: return
	var active := {}
	for row: Dictionary in entries:
		var id := int(row.id)
		if active.has(id) or int(row.serial) < 0:
			_failure = "Invalid replicated effect identity " + str(id)
			hide()
			return
		active[id] = int(row.serial)
	for id in buttons.keys():
		if active.get(id) != buttons[id].get_meta("effect_serial"): _retire(id)
	rows = entries.duplicate(true)
	_dirty = true
	if rows.is_empty(): hide()
	for index in rows.size():
		var row: Dictionary = rows[index]
		var id := int(row.id)
		if not buttons.has(id):
			var control := HudButton.new()
			control.hit = _pick
			control.set_meta("effect_serial", active[id])
			control.pressed.connect(_select.bind(id, active[id], control))
			buttons[id] = control
			add_child(control)
			tooltips.register_control(control)
		var button: HudButton = buttons[id]
		button.slot = index
		button.tooltip_text = str(row.label)

func _select(id: int, serial: int, button: HudButton) -> void:
	if not _current() or _dirty or native_view < 0 or not is_visible_in_tree() or buttons.get(id) != button: return
	var state: Dictionary = desktop.actor().get("playerState", {})
	var icons: Dictionary = state.get("effectIcons", {})
	var serials: Dictionary = state.get("effectIconSerials", {})
	if not icons.has(str(id)) and not icons.has(id): return
	if int(serials.get(str(id), serials.get(id, -1))) != serial: return
	desktop.command({"kind":"native-panel", "panel":"effect", "open":true, "effectId":id,
		"effectSerial":serial, "clientKnownLifetime":_scope[4]})

func release(generation: int) -> String:
	_published_owner = []
	return _release_view(generation)

func sync(generation: int) -> String:
	if not _failure.is_empty(): return _failure
	if rows.is_empty() or not _current(): return release(generation)
	if desktop.generation != generation: return "Stale effect generation"
	if native_view >= 0 and _published_owner != _scope:
		var error := release(generation)
		if not error.is_empty(): return error
	var extent := Vector2i(get_viewport().get_visible_rect().size.round())
	if not _dirty and native_view >= 0 and extent == _logical_size: return ""
	_publication += 1
	var result: String = ClassDB.class_call_static(BACKEND, &"effect_open", generation,
		desktop.actor_id, _publication, extent.x, extent.y, rows.size())
	if not result.is_empty(): return result
	native_owner = desktop.actor_id
	native_generation = generation
	native_view = _publication
	_published_owner = _scope.duplicate()
	_logical_size = extent
	_pixel = Callable()
	for index in rows.size():
		var row: Dictionary = rows[index]
		result = ClassDB.class_call_static(BACKEND, &"effect_button", generation, native_owner, native_view,
			index, int(row.id), int(row.serial), str(row.resource), int(row.state))
		if not result.is_empty(): return result
	_dirty = false
	return ""
