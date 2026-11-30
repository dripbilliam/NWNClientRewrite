extends RefCounted

# The ordinary JSON frame is authoritative for shape and nonnumeric values.
# The private sender supplies only paths to integral UBJSON scalars and true -0.
static func apply(message: Dictionary) -> Dictionary:
	var sidecar: Variant = message.get("stockNuiNumbers")
	if not sidecar is Array or sidecar.size() != 2 or sidecar[0] != 1:
		return message
	var remaining := [8192]
	var patch: Variant = sidecar[1]
	var restored: Array
	var result := message.duplicate()
	match message.get("kind"):
		"nui-create", "nui-layout":
			if not message.has("layout") or (message.kind == "nui-create" and message.get("format") != 1):
				return message
			restored = _restore(message.layout, patch, remaining, 0)
			if restored.is_empty():
				return message
			result.layout = restored[0]
		"nui-binds":
			var updates: Variant = message.get("updates")
			if not updates is Array or not patch is Array:
				return message
			var next: Array = updates.duplicate()
			var claimed := {}
			for entry in patch:
				if not _pair(entry) or not _index(entry[0], updates.size()):
					return message
				var index := int(entry[0])
				var update: Variant = updates[index]
				if claimed.has(index) or not update is Dictionary or not update.has("value"):
					return message
				restored = _restore(update.value, entry[1], remaining, 0)
				if restored.is_empty():
					return message
				claimed[index] = true
				next[index] = update.duplicate()
				next[index].value = restored[0]
			result.updates = next
			result.stockNuiEchoComplete = true
		_:
			return message
	return result

static func _restore(value: Variant, patch: Variant, remaining: Array, depth: int) -> Array:
	if depth > 64:
		return []
	if patch is String:
		remaining[0] -= 1
		if remaining[0] < 0:
			return []
		if patch == "-0":
			return [-0.0] if (value is float or value is int) and value == 0 else []
		if patch.begins_with("f:") and patch.length() == 18 and (value is float or value is int):
			var bytes: PackedByteArray = patch.substr(2).hex_decode()
			if bytes.size() != 8: return []
			var real: float = bytes.decode_double(0)
			return [real] if is_finite(real) else []
		if not patch.begins_with("i:") or patch.length() > 22:
			return []
		var spelling: String = patch.substr(2)
		var integer := spelling.to_int()
		if str(integer) != spelling:
			return []
		if value is float:
			return [integer] if absf(value) <= 9007199254740991.0 and value == float(integer) else []
		if value is int:
			return [integer] if value == integer else []
		return [integer] if value is Dictionary and value.size() == 1 and value.get("native64") == spelling else []
	if not patch is Array or patch.is_empty() or not (value is Array or value is Dictionary):
		return []
	var next: Variant = value.duplicate()
	var claimed := {}
	for entry in patch:
		if not _pair(entry):
			return []
		var key: Variant = entry[0]
		if value is Array:
			if not _index(key, value.size()):
				return []
			key = int(key)
		elif not key is String or not value.has(key):
			return []
		if claimed.has(key):
			return []
		var child := _restore(value[key], entry[1], remaining, depth + 1)
		if child.is_empty():
			return []
		claimed[key] = true
		next[key] = child[0]
	return [next]

static func _pair(entry: Variant) -> bool:
	return entry is Array and entry.size() == 2

static func _index(value: Variant, size: int) -> bool:
	return (value is int or value is float) and value >= 0 and value < size and value == int(value)
