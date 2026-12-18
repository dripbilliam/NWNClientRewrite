extends RefCounted
## One instance per world. Only the private GPU copy replaces lamp IDs.
const CAPACITY := 4
const ROW_BYTES := 48
const TOKEN := 40

var positions: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var radii: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _owners: Array[int] = [0, 0, 0, 0]

func _clear_slot(slot: int) -> void:
	_owners[slot] = 0
	positions[slot] = Vector3.ZERO
	radii[slot] = 0.0

func _reject(reason: String) -> Dictionary:
	for slot in CAPACITY:
		_clear_slot(slot)
	var empty: Array[int] = []
	return {"lights": PackedByteArray(), "active": empty, "dirty": 0, "error": reason}

func update(lights: PackedByteArray) -> Dictionary:
	if lights.size() < ROW_BYTES or lights.size() % ROW_BYTES != 0:
		return _reject("Incomplete lighting header or lamp row")
	var count := lights.size() / ROW_BYTES - 1
	if lights.decode_float(44) != float(count):
		return _reject("Lamp count does not match the lighting buffer")
	var selected := lights.decode_float(28)
	if not is_finite(selected) or selected < 0.0 or selected > CAPACITY or selected != floorf(selected):
		return _reject("Expected zero to four shadow lamps")
	var rows := {}
	for row in range(ROW_BYTES, lights.size(), ROW_BYTES):
		var token := lights.decode_u64(row + TOKEN)
		if token == 0:
			continue
		if rows.has(token):
			return _reject("Duplicate shadow lamp identity")
		var center := Vector3(lights.decode_float(row), lights.decode_float(row + 4), lights.decode_float(row + 8))
		var radius := lights.decode_float(row + 12)
		if not center.is_finite() or not is_finite(radius) or radius <= 0.0:
			return _reject("Invalid shadow lamp position or range")
		rows[token] = [row, center, radius]
	if float(rows.size()) != selected:
		return _reject("Shadow lamp count does not match the selected identities")

	# Reserve every survivor before newcomers can claim a vacant slot.
	for slot in CAPACITY:
		if _owners[slot] != 0 and not rows.has(_owners[slot]):
			_clear_slot(slot)
	var remapped := lights.duplicate()
	var dirty := 0
	var causes := Vector3i.ZERO
	for token: int in rows:
		var slot := _owners.find(token)
		var entry: Array = rows[token]
		if slot == -1:
			slot = _owners.find(0)
			_owners[slot] = token
			dirty |= 1 << slot
			causes.x += 1
		elif positions[slot] != entry[1]:
			causes.y += 1
		elif radii[slot] != entry[2]:
			causes.z += 1
		if positions[slot] != entry[1] or radii[slot] != entry[2]:
			positions[slot] = entry[1]
			radii[slot] = entry[2]
			dirty |= 1 << slot
		remapped.encode_u64(int(entry[0]) + TOKEN, slot + 1)
	var active: Array[int] = []
	for slot in CAPACITY:
		if _owners[slot] != 0:
			active.append(slot)
	return {"lights": remapped, "active": active, "dirty": dirty, "causes": causes, "error": ""}
