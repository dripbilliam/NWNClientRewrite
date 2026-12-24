extends Node
## Live Examine input only. CX presents the response in its own window.
signal examine_requested(id: int)

var registry
var current_id := -1

var _shortcut_allowed: Callable

func configure(value, shortcut_allowed: Callable) -> void:
	_shortcut_allowed = shortcut_allowed
	registry = value
	registry.entity_withdrawn.connect(_withdraw)

func _withdraw(id: int) -> void:
	if id == current_id: current_id = -1

func inspect_entity(id: int) -> void:
	if not is_instance_valid(registry) or not registry.entities.has(id): return
	current_id = id
	examine_requested.emit(id)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_X:
		# Hidden editors deliberately release input. Don't turn that same
		# event into a world request while the window or HUD is unavailable.
		if _shortcut_allowed.is_valid() and _shortcut_allowed.call(): inspect_entity(current_id)
