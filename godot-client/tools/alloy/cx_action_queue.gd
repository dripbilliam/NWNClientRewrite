extends Control
# Only window input and server requests live here. CX supplies every drawable,
# the model attachment bounds and the identity of the control under the pointer.
const BACKEND := &"NwnAlloy"

class ActionButton extends Button:
	var slot := -1
	var hit: Callable

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())

	func _has_point(at: Vector2) -> bool:
		return is_visible_in_tree() and hit.is_valid() and hit.call(get_global_transform_with_canvas() * at) == slot

	func _get_tooltip(_point: Vector2) -> String:
		return ""

	func native_tooltip_content() -> Dictionary:
		return preload("res://systems/native_item_tooltip.gd").label_content(self)

var desktop
var tooltips
var rows: Array = []
var buttons: Dictionary = {}
var pending: Dictionary = {}
var cancel_request_serial := 0
var native_generation := -1
var native_owner := -1
var native_view := -1
var hud_owner := -1
var _art_revision := -1
var _publication := 0
var _scope: Array = []
var _pixel: Callable
var _logical_size := Vector2i.ZERO
var _dirty := true
var _failure := ""
var _closed := false

func setup(owner_ui) -> void:
	desktop = owner_ui
	tooltips = desktop.owner_ui.inventory.item_tooltips
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()

func _owner() -> Array:
	var player: Dictionary = desktop.actor()
	return [desktop.generation, desktop.area_id, desktop.actor_id, player.get("nativeLifetime"), player.get("clientKnownLifetime")]

func _current() -> bool:
	return not _closed and is_instance_valid(desktop) and not desktop.closed and _scope == _owner() \
		and not desktop.actor().get("replicationRemoved", false)

func _retire(serial: int) -> void:
	var button: Button = buttons[serial]
	buttons.erase(serial)
	pending.erase(serial)
	if is_instance_valid(tooltips): tooltips.unregister_control(button)
	remove_child(button)
	button.queue_free()

func reset() -> void:
	hide()
	_dirty = true
	for serial in buttons.keys(): _retire(serial)
	rows.clear()
	_scope.clear()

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
			var control := ActionButton.new()
			control.hit = _pick
			control.set_meta("action_identity", active[serial])
			control.pressed.connect(_cancel.bind(serial, control))
			buttons[serial] = control
			add_child(control)
			tooltips.register_control(control)
		var button: ActionButton = buttons[serial]
		button.slot = index
		button.tooltip_text = str(row.get("label", ""))

func _cancel(serial: int, button: ActionButton) -> void:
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

func _pick(point: Vector2) -> int:
	if _dirty or native_view < 0 or not _pixel.is_valid() or not is_visible_in_tree() or not _current(): return -1
	var pixel: Vector2i = _pixel.call(point)
	if pixel.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"action_queue_pick", native_generation, native_owner, native_view, pixel.x, pixel.y)
	if result is int: return result
	_failure = "CX action queue pick failed: " + str(result)
	return -1

func blocks_pointer(point: Vector2) -> bool:
	return _pick(point) >= 0

func release(generation: int) -> String:
	hud_owner = -1
	_art_revision = -1
	return _release_view(generation)

func _release_view(generation: int) -> String:
	if native_view < 0: return ""
	if generation != native_generation: return "Stale action queue generation on release"
	var result: String = ClassDB.class_call_static(BACKEND, &"action_queue_close", generation, native_owner, native_view)
	if not result.is_empty(): return result
	hide()
	_pixel = Callable()
	native_generation = -1
	native_owner = -1
	native_view = -1
	return ""

func sync(generation: int) -> String:
	if not _failure.is_empty(): return _failure
	if _closed: return _release_view(generation)
	# Supply the active HUD's static icon names when it opens. A later
	# server action can still refer to a spell or feat icon of its own.
	var text = desktop.rules.text
	if hud_owner != desktop.actor_id or _art_revision != text.revision:
		var icons := {}
		for row: Dictionary in text.tables.get("actions", {}).get("orderedRows", []):
			var icon: String = desktop.rules.action_icon(row)
			if not icon.is_empty(): icons[icon] = true
		var reply: String = ClassDB.class_call_static(BACKEND, &"action_queue_art", generation, desktop.actor_id, icons.keys())
		if not reply.is_empty(): return reply
		hud_owner = desktop.actor_id
		_art_revision = text.revision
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
		var button: Button = buttons[serial]
		var clip := "down" if button.is_pressed() else ("hilite" if button.is_hovered() else "up")
		result = ClassDB.class_call_static(BACKEND, &"action_queue_button", generation, native_owner, native_view,
			index, serial, clip, str(row.get("icon", "")), int(pending.has(serial)))
		if not result.is_empty(): return result
	return ""

func presented(generation: int, pixel: Callable) -> String:
	if native_view < 0 or _pixel.is_valid(): return ""
	if not _current() or native_generation != generation: return "Action queue changed during presentation"
	var local := get_global_transform_with_canvas().affine_inverse()
	for button: ActionButton in buttons.values():
		var bounds: Variant = ClassDB.class_call_static(BACKEND, &"action_queue_bounds", generation, native_owner, native_view, button.slot)
		if not bounds is Rect2: return str(bounds)
		button.position = local * bounds.position
		button.size = bounds.size
	_pixel = pixel
	show()
	return ""

func close() -> void:
	if _closed: return
	_closed = true
	reset()
	desktop = null
	tooltips = null
