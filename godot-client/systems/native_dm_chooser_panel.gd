extends "res://systems/draggable_panel.gd"

signal areas_requested(request_id: int)

const Identity := preload("res://systems/native_data/player_identity.gd")
const MAX_SERIAL := 9007199254740991
const MAX_OBJECT_ID := 4294967295

var _scope_query := Callable()
var _input_query := Callable()
var _scope: Array = []
var _serial := 0
var _waiting := false
var _fragments := PackedStringArray()
var _status: Label
var tree: Tree

func setup(scope_query: Callable, input_query: Callable, storage: String = "user://native-menu-layout.cfg") -> void:
	_scope_query = scope_query
	_input_query = input_query
	configure("DM Chooser", "dm_chooser", Vector2(128, 90), storage)
	custom_minimum_size = Vector2(340, 365)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	close_hides = false
	close_requested.connect(dismiss)
	_status = Label.new()
	content.add_child(_status)
	tree = Tree.new()
	tree.hide_root = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size.y = 280
	content.add_child(tree)
	dismiss()

func toggle() -> bool:
	if not input_allowed() or not _scope_query.is_valid():
		return false
	var current: Array = _scope_query.call()
	if current.size() != 3:
		return false
	if same_owner():
		dismiss()
		return true
	dismiss()
	_serial += 1
	_scope = current.duplicate()
	_waiting = true
	_status.text = "Loading areas…"
	_status.show()
	tree.hide()
	show()
	move_to_front()
	observe_scope()
	areas_requested.emit(_serial)
	return true

func input_allowed() -> bool:
	return _input_query.is_valid() and bool(_input_query.call())

func same_owner() -> bool:
	return not _scope.is_empty() and _scope_query.is_valid() and _scope_query.call() == _scope

func observe_scope() -> void:
	if _scope.is_empty():
		return
	if not same_owner():
		dismiss()
		return
	var admitted := input_allowed()
	if not admitted:
		dragging = false
	set_process_input(admitted)
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED if admitted else Control.MOUSE_BEHAVIOR_DISABLED
	focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED if admitted else Control.FOCUS_BEHAVIOR_DISABLED
	close_button.disabled = not admitted

func dismiss() -> void:
	_scope.clear()
	_waiting = false
	_fragments.clear()
	dragging = false
	hide()
	set_process_input(false)
	if is_instance_valid(tree):
		tree.clear()

func _title_input(event: InputEvent) -> void:
	if same_owner() and input_allowed():
		super._title_input(event)

func blocks_pointer(point: Vector2) -> bool:
	return is_visible_in_tree() and same_owner() and get_global_rect().has_point(point)

func receive(reply: Dictionary) -> void:
	if not _waiting or not same_owner() or reply.get("kind") != "native-action-result" or reply.get("action") != "native-dm-chooser-areas":
		return
	if not _matches(reply.get("requestId"), _serial, MAX_SERIAL) or not _matches(reply.get("generation"), _scope[0], MAX_SERIAL):
		return
	if not _matches(reply.get("areaId"), _scope[1], MAX_OBJECT_ID) or not _matches(reply.get("actorId"), _scope[2], MAX_OBJECT_ID):
		return
	if reply.get("accepted") != true or not reply.get("lastFragment") is bool or not reply.get("fragment") is String \
		or not _matches(reply.get("fragmentIndex"), _fragments.size(), MAX_SERIAL):
		_finish_unavailable()
		return
	_fragments.append(reply.fragment)
	if not reply.lastFragment:
		return
	var rows: Variant = JSON.parse_string("".join(_fragments))
	_fragments.clear()
	if not rows is Array or not rows.all(_valid_area):
		_finish_unavailable()
		return
	_waiting = false
	if rows.is_empty():
		_status.text = "No areas available."
		return
	var root := tree.create_item()
	for row: Dictionary in rows:
		var item := tree.create_item(root)
		item.set_text(0, row.name)
		item.set_metadata(0, int(row.id))
	tree.show()
	_status.hide()

func _finish_unavailable() -> void:
	_waiting = false
	_fragments.clear()
	_status.text = "Area list unavailable."

static func _valid_area(value: Variant) -> bool:
	return value is Dictionary and Identity.integer(value.get("id"), MAX_OBJECT_ID) \
		and value.get("name") is String and not value.name.is_empty() and value.get("tag") is String

static func _matches(value: Variant, expected: int, maximum: int) -> bool:
	return Identity.integer(value, maximum) and int(value) == expected