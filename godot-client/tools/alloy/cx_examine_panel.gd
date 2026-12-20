extends "res://systems/draggable_panel.gd"
## Placement, input and modal ownership for one disclosed Examine record.
## The CX skin admits the view after its native panel and controls are ready.

var native_skin
var alloy_inputs: Control
var view_id := -1
var state: Dictionary = {}
var admission_pending := false
var admission_failure := ""
var modal_lease = preload("res://systems/native_data/modal_lease.gd").new()
var button_capture = preload("res://systems/native_data/modal_button_capture.gd").new()

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement("Examine", "local-examine", Vector2(90, 90), storage)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	alloy_inputs = Control.new()
	alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(alloy_inputs)
	close_hides = false
	close_requested.connect(reset)
	hide()
	visibility_changed.connect(_visibility_changed)

func set_modal_order(order, surfaces = null, canvas: CanvasLayer = null) -> void:
	modal_lease.configure(self, order, surfaces, canvas)
	modal_lease.bind_input(self)
	if not modal_lease.admission_changed.is_connected(_admission_changed):
		modal_lease.admission_changed.connect(_admission_changed)

func _visibility_changed() -> void:
	if not visible:
		_retire()
	elif not is_visible_in_tree():
		reset_pointer_capture()

func _admission_changed(admitted: bool) -> void:
	if not admitted: reset_pointer_capture()

func _notification(what: int) -> void:
	super(what)
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		reset_pointer_capture()

func _has_point(point: Vector2) -> bool:
	return blocks_pointer(get_global_transform_with_canvas() * point)

func blocks_pointer(point: Vector2) -> bool:
	return allows_pointer_capture() and is_instance_valid(native_skin) and native_skin.pick(point) >= 0

func bind_pointer_button(button: BaseButton) -> void:
	button_capture.bind(button, allows_pointer_capture)

func allows_pointer_capture() -> bool:
	return view_id >= 0 and not admission_pending and is_visible_in_tree() and modal_lease.active and modal_lease.admits()

func has_pointer_capture() -> bool:
	return allows_pointer_capture() and (dragging or button_capture.active() \
			or is_instance_valid(native_skin) and native_skin.has_scrollbar_pointer_capture())

func reset_pointer_capture() -> void:
	dragging = false
	button_capture.cancel()
	if is_instance_valid(native_skin): native_skin.cancel_input()

func superseded_modal_owner(_ticket: Dictionary) -> void:
	reset()

func close_modal_owner() -> void:
	reset()
	modal_lease.close()

func _exit_tree() -> void:
	close_modal_owner()

func _retire() -> void:
	view_id = -1
	admission_pending = false
	admission_failure = ""
	state.clear()
	reset_pointer_capture()
	modal_lease.retire()

func reset() -> void:
	# A suspended parent canvas can already have hidden the control in-tree.
	hide()
	if view_id >= 0 or modal_lease.active or not admission_failure.is_empty(): _retire()

func present(message: Dictionary) -> void:
	reset()
	if message.get("close", false): return
	state = message.duplicate(true)
	view_id = state.revision
	if state.type == "item": state.item_identity = native_skin.item_identity(state.targetId)
	admission_pending = true
	if not state.has("cx_body"): _body()

func admit_ready() -> void:
	if not admission_pending or state.is_empty(): return
	admission_pending = false
	show()
	move_to_front()
	modal_lease.activate([], "other", superseded_modal_owner)
	if is_instance_valid(native_skin): native_skin.owner_ui.request_examine_tables()

func admit_failure(reason: String) -> void:
	if not admission_pending: return
	reset()
	admission_failure = reason

func refresh_properties(properties: Array, warnings: Array, target_id: int, revision: int) -> bool:
	if view_id != revision or state.get("targetId") != target_id or state.get("type") != "item": return false
	state.properties = properties
	state.warnings = warnings
	_body()
	return true

func _body() -> void:
	var lines: Array[String] = []
	if state.has("nativeBody"):
		lines.append(state.nativeBody)
	else:
		for key in ["condition", "reaction", "description"]:
			if state.has(key): lines.append(state[key])
		for fact in state.facts:
			lines.append(fact.name + ":")
			lines.append(fact.rich)
	if not state.properties.is_empty() or state.get("propertyCount", 0) > 0:
		lines.append(state.propertyHeading)
		for property in state.properties: lines.append(property.rich)
	if not state.effects.is_empty():
		lines.append("Effects")
		for effect in state.effects: lines.append(effect)
	for warning in state.warnings: lines.append(warning)
	state.cx_body = "\n".join(lines)
