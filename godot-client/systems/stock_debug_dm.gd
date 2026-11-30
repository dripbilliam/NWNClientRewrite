extends VBoxContainer

signal request(message: Dictionary)

const Roles := preload("res://systems/native_data/player_identity.gd")
const MAX_PASSWORD_LENGTH := 254

var _read_scope: Callable
var _scope: Array
var _pressed_scope: Array
var _unavailable: Label
var _password: LineEdit
var _action: Button

func configure(read_scope: Callable) -> void:
	_read_scope = read_scope
	_unavailable = Label.new()
	_unavailable.text = "DM login not possible."
	add_child(_unavailable)
	_password = LineEdit.new()
	_password.name = "Password"
	_password.secret = true
	_password.secret_character = "*"
	_password.max_length = MAX_PASSWORD_LENGTH
	add_child(_password)
	_password.text_submitted.connect(func(_text: String): _submit(_scope))
	_action = Button.new()
	_action.name = "DmAction"
	add_child(_action)
	_action.button_down.connect(func(): _pressed_scope = _current_scope())
	_action.pressed.connect(_submit_pressed)
	visibility_changed.connect(_visibility_changed)
	_refresh()

func _ready() -> void:
	_visibility_changed()

func _visibility_changed() -> void:
	var active := is_visible_in_tree()
	if not active:
		_clear_password()
		_scope = []
		_pressed_scope = []
	set_process(active)
	set_process_input(active)
	_refresh()

func _process(_delta: float) -> void:
	_refresh()

func _current_scope() -> Array:
	if not is_visible_in_tree() or not _read_scope.is_valid(): return []
	var current: Variant = _read_scope.call()
	if not current is Dictionary: return []
	var role := Roles.permission(current.get("gameMasterPermission"))
	if not role.available: return []
	if not Roles.integer(current.get("connection"), 0x1fffffffffffff) or not Roles.integer(current.get("generation"), 0x1fffffffffffff): return []
	for id: String in ["areaId", "actorId"]:
		if not Roles.integer(current.get(id), 0xffffffff) or int(current[id]) == Roles.INVALID: return []
	return [int(current.connection), int(current.generation), int(current.areaId), int(current.actorId), role.permission]

func _refresh() -> void:
	var current := _current_scope()
	if _scope != current:
		_clear_password()
		_scope = current
		_pressed_scope = []
	var available := not _scope.is_empty()
	var is_dm: bool = available and _scope[4]
	_unavailable.visible = not available
	_password.visible = available and not is_dm
	_action.visible = available
	if available:
		_action.text = "Logout" if is_dm else "Login"

func _submit_pressed() -> void:
	var captured := _pressed_scope
	_pressed_scope = []
	_submit(captured)

func _submit(captured: Array) -> void:
	if captured.is_empty() or captured != _scope or captured != _current_scope():
		_clear_password()
		return
	var is_dm: bool = captured[4]
	var message := {
		"kind": "native-player-dm-logout" if is_dm else "native-player-dm-login",
		"connection": captured[0], "generation": captured[1], "areaId": captured[2], "actorId": captured[3],
	}
	if not is_dm:
		message.password = _password.text
	_clear_password()
	request.emit(message)
	message.erase("password")

func _input(event: InputEvent) -> void:
	if _password.has_focus() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_clear_password()
		get_viewport().set_input_as_handled()

func _clear_password() -> void:
	if is_instance_valid(_password):
		if _password.is_inside_tree() and _password.has_focus(): _password.release_focus()
		# LineEdit.clear() creates an undo entry. Assigning text clears that history.
		_password.text = ""

func _exit_tree() -> void:
	_clear_password()
	_scope = []
	_pressed_scope = []
