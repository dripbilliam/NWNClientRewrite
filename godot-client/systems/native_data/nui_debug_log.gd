extends RefCounted

# A process-local diagnostic uses Godot's existing per-run engine log.
static var _enabled := false
static var _current: WeakRef

static func set_enabled(value: bool) -> void:
	_enabled = value

static func enabled() -> bool:
	return _enabled

static func attach(owner: Node) -> void:
	_current = weakref(owner)

static func retire(owner: Node) -> void:
	if _current != null and _current.get_ref() == owner:
		_current = null

static func record_unknown_bind(owner: Node) -> void:
	if _enabled and _current != null and _current.get_ref() == owner:
		print("Debug Nui: unknown-bind")
