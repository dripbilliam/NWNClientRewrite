extends RefCounted
# Ordinary Ctrl-creature and Ctrl-portrait selection share the module's DWORD list.
# Recipients are filtered against the current area and commandability on send.

const OBJECT_INVALID := 0x7f000000
var _connection := -1
var _generation := -1
var _selected: Array[int] = []

static func valid_object_id(id: int) -> bool:
	return id >= 0 and id <= 0xffffffff and id != OBJECT_INVALID

static func eligible(row: Dictionary, area_id: int, dm: bool=false) -> bool:
	if row.get("objectType") != 5 or row.get("areaId") != area_id or row.get("replicationRemoved",false) or row.get("destroyed",false):
		return false
	var takes_commands: Variant = row.get("replicated",{}).get("takesCommands")
	return takes_commands == true or takes_commands == null and dm

func sync_scope(connection: Variant, generation: int, area_id: int) -> bool:
	if not (connection is int or connection is float) or not is_finite(float(connection)) or connection < 0 or connection != floor(connection) or generation < 0 or area_id < 0 or area_id > 0xffffffff:
		return false
	var current := int(connection)
	if current < _connection or current == _connection and generation < _generation:
		return false
	if current != _connection:
		_selected.clear()
		_connection = current
	_generation = generation
	return true

func toggle(id: int) -> bool:
	if _connection < 0 or not valid_object_id(id):
		return false
	_apply_id(id,"toggle")
	return true

func apply(operation: String, object_ids: Array) -> bool:
	if _connection < 0 or operation not in ["add","remove","toggle","clear"]:
		return false
	if operation == "clear":
		_selected.clear()
		return true
	for id in object_ids:
		if not (id is int or id is float) or not is_finite(float(id)) or id < 0 or id > 0xffffffff or id != floor(id):
			return false
	for id in object_ids:
		_apply_id(int(id),operation)
	return true

func _apply_id(id: int, operation: String) -> void:
	var index := _selected.find(id)
	if index < 0:
		if operation != "remove":
			_selected.append(id)
	elif operation != "add":
		_selected.remove_at(index)

func has_members() -> bool:
	return not _selected.is_empty()

func is_selected(id: int) -> bool:
	return _selected.has(id)

func raw_ids() -> Array[int]:
	return _selected.duplicate()

func clear() -> void:
	_selected.clear()
