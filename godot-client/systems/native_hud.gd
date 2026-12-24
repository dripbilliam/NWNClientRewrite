extends Node
## Live Examine input only. CX presents the response in its own window.
signal examine_requested(id: int)

var registry
var _creature_scope: Callable
var _selected_scope: Dictionary = {}
var current_id := -1:
	set(id):
		current_id = id
		_selected_scope = {}
		if id >= 0 and is_instance_valid(registry) and registry.entities.get(id, {}).get("type") == 5:
			if _creature_scope.is_valid(): _selected_scope = _creature_scope.call(id)
			if _selected_scope.is_empty(): current_id = -1

var _shortcut_allowed: Callable

func configure(value, shortcut_allowed: Callable, creature_scope: Callable) -> void:
	_creature_scope = creature_scope
	_shortcut_allowed = shortcut_allowed
	registry = value
	registry.entity_withdrawn.connect(_withdraw)

func _withdraw(id: int) -> void:
	if id == current_id: current_id = -1

func inspect_entity(id: int) -> void:
	if not is_instance_valid(registry) or not registry.entities.has(id): return
	current_id = id
	if current_id == id: examine_requested.emit(id)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_X:
		# Hidden editors deliberately release input. Don't turn that same
		# event into a world request while the window or HUD is unavailable.
		if not _shortcut_allowed.is_valid() or not _shortcut_allowed.call() or current_id < 0: return
		# A retained proxy may have been admitted again since the click.
		if not _selected_scope.is_empty() and (not _creature_scope.is_valid() or _creature_scope.call(current_id) != _selected_scope):
			current_id = -1
			return
		inspect_entity(current_id)
