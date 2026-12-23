extends VBoxContainer

signal request(message: Dictionary)

const DebugData := preload("res://systems/native_debug_data.gd")
const MAX_PASSWORD_LENGTH := DebugData.MAX_PASSWORD_LENGTH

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
	return DebugData.dm_scope(_read_scope) if is_visible_in_tree() else []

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
	var password := _password.text
	_clear_password()
	if captured == _scope:
		DebugData.send_dm(captured, _current_scope(), password, request.emit)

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
