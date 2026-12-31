extends RefCounted
## Owner-thread markers only. Never send message bodies, player names or paths.
## Concentrate on the live Alloy client. An uninstrumented host stays off.
static var active := false
static var _available := false
static func tick(in_world: bool, generation: int) -> void:
	# The first menu tick can precede extension registration.
	if not _available:
		if not in_world or not ClassDB.class_exists(&"NwnAlloy"): return
		_available = ClassDB.class_has_method(&"NwnAlloy", &"work_trace")
	active = _available and ClassDB.class_call_static(&"NwnAlloy", &"work_trace",
			0, "", generation if in_world else -1, -1, -1, -1, "", "", "", 0, 0) == 1

static func begin(op: String, entity: int = -1, life: int = -1, source: int = -1, source_life: int = -1,
		resource: String = "", site: String = "", parent: int = 0) -> int:
	if not active: return 0
	return ClassDB.class_call_static(&"NwnAlloy", &"work_trace", 1, op, entity, life,
			source, source_life, resource, site, "", 0, parent)

static func end(token: int, result: String = "", bytes: int = 0) -> void:
	if token != 0:
		ClassDB.class_call_static(&"NwnAlloy", &"work_trace", 2, "", -1, -1, -1, -1,
				"", "", result, bytes, token)

static func event(op: String, entity: int = -1, life: int = -1, source: int = -1, source_life: int = -1,
		resource: String = "", site: String = "", result: String = "", bytes: int = 0, parent: int = 0) -> void:
	if active:
		ClassDB.class_call_static(&"NwnAlloy", &"work_trace", 3, op, entity, life,
				source, source_life, resource, site, result, bytes, parent)

static func current() -> int:
	if not active: return 0
	return ClassDB.class_call_static(&"NwnAlloy", &"work_trace", 4, "", -1, -1, -1, -1, "", "", "", 0, 0)
