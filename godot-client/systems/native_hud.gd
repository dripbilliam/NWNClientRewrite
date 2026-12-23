extends Node
## Live Examine input only. CX presents the response in its own window.
signal examine_requested(id: int)

var registry
var current_id := -1

func configure(value) -> void:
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
		inspect_entity(current_id)
