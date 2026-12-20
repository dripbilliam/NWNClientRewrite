extends "res://systems/draggable_panel.gd"
## Placement, input and modal ownership for one disclosed Examine record.
## The CX skin admits the view after its native panel and controls are ready.

var native_skin
var alloy_inputs: Control
var view_id := -1
var state: Dictionary = {}
var admission_pending := false
var admission_failure := ""
var _saved_position := Vector2.ZERO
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
	if information(): position = _saved_position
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
	if information(): _saved_position = position
	view_id = state.revision
	if state.type == "item": state.item_identity = native_skin.item_identity(state.targetId)
	admission_pending = true
	if not state.has("cx_body"): _body()

func information() -> bool:
	return state.get("type") in ["shortcut", "spell"]

func _clamp() -> void:
	if information():
		position = ((get_viewport_rect().size - size) * 0.5).round().max(Vector2.ZERO)
	else:
		super._clamp()

# CSpellInfoPanel and the quickbar's read-only feat, skill and mode dialogs
# use the same installed GUI. Only the latter depend on a live quickslot.
func _present_information(record: Dictionary) -> void:
	var ui = native_skin.owner_ui
	ui.begin_examine_request(ui.desktop.INVALID)
	ui.examine_message.clear()
	ui.revision += 1
	record.revision = ui.revision
	record.text_revision = ui.text.revision
	present(record)

func present_shortcut(value: Dictionary, model: Dictionary) -> void:
	var desktop = native_skin.owner_ui.desktop
	if not model.get("ready", false) or not value.has("actionActor") or not desktop.shortcut_scope_valid(value): return
	_present_information({"kind":"examine", "type":"shortcut", "targetId":value.index, "shortcut":value,
			"cx_title":model.name, "cx_body":model.description,
			"cx_icon":desktop.shortcut_dialogs.information_icon(value, model)})

func present_spell(spell: int) -> void:
	var ui = native_skin.owner_ui
	var rules = ui.desktop.rules
	var caster: Dictionary = ui.desktop.world_action_target(ui.controlled_id)
	if caster.is_empty(): return
	_present_information({"kind":"examine", "type":"spell", "targetId":spell,
			"caster":caster, "owner":ui.controlled_id, "generation":ui.generation,
			"cx_title":rules.title("spells", spell), "cx_icon":rules.icon("spells", spell),
			"cx_body":ui.text.resolve(rules._description_source("spells", spell), -1)})

func _owner_current() -> bool:
	var ui = native_skin.owner_ui
	var desktop = ui.desktop
	if ui.closed or not is_instance_valid(desktop) or desktop.closed or desktop.actor_id != ui.controlled_id: return false
	if state.type == "shortcut": return desktop.shortcut_scope_valid(state.shortcut)
	return state.owner == ui.controlled_id and state.generation == ui.generation \
			and state.caster == desktop.world_action_target(state.owner)

func current_information() -> bool:
	return not information() or (_owner_current() and state.text_revision == native_skin.owner_ui.text.revision)

func refresh_information() -> void:
	if not information(): return
	# Owner withdrawal takes precedence over a simultaneous language refresh.
	if not _owner_current():
		reset()
		return
	var ui = native_skin.owner_ui
	if state.text_revision == ui.text.revision: return
	if state.type == "spell":
		present_spell(state.targetId)
	else:
		var scope: Dictionary = state.shortcut
		var model: Dictionary = ui.desktop.shortcut_rules.information(scope.binding)
		reset()
		present_shortcut(scope, model)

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
