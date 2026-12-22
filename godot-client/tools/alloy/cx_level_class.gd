extends "res://tools/alloy/cx_creation_class.gd"
## CG_CLASS in level-up mode uses the server's class bitmap and current class
## slots. The request lifetime also covers the wait before a token arrives.
const LevelState = preload("res://systems/native_data/level_up_class_state.gd")
var waiting_message := ""
var _connection := -1
var _entry := -1
var _identity: Array = []

func _init() -> void:
	state = LevelState.new()

func set_context(values: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	catalog = _creator.source_catalog()
	_connection = _session.session_connection
	_entry = _creator.ui.request_serial
	_identity = _creator.source_identity()
	waiting_message = ""
	help_prefix = ""
	state.reset(values)

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and catalog == _creator.source_catalog()

func art_ready() -> bool:
	return not _closed and is_inside_tree() and failure.is_empty() and is_instance_valid(_renderer) \
			and is_instance_valid(_front) and not _front.closed and _front.text == text_owner \
			and is_instance_valid(text_owner) and is_instance_valid(data_text) and _catalog_current()

func _owns_ticket() -> bool:
	if not art_ready() or get_tree() != _session or _session.closing or _session._alloy_renderer != _renderer \
			or _connection != _session.session_connection or _connection == _session.cancelled_connection \
			or not _front.owns(scope) or _front.stage != "class" or _front.panes.get("class") != self \
			or not is_instance_valid(_creator.source_runtime) or _creator.source_runtime.frontend != _front: return false
	var ui = _session.gameplay_ui
	var world = _session.world
	return is_instance_valid(ui) and not ui.closed and ui.alloy_party and ui.desktop == _creator.desktop \
			and ui.desktop.level_owner == _creator and ui.desktop.level_up == _creator.ui and _creator.ui.wanted \
			and is_instance_valid(world) and _identity == [world.generation, world.area_id, world.controlled_id] \
			and _entry == _creator.ui.request_serial and _creator.reply_scope.current(_creator.reply_context(), _entry)

func _lease() -> Array:
	return [scope, view, revision, _connection, _entry, _identity, _front.serial,
			modal_lease.lifetime, text_owner.revision, data_text.revision]

func _covered() -> bool:
	return super._covered() or not modal_lease.active or not _session.gameplay_ui.presentation_enabled

func set_waiting(message: String) -> void:
	waiting_message = message
	set_problem(message)

func set_problem(message: String) -> void:
	help_prefix = message
	_shown_help.clear()
	presented = false

func _help_sources() -> Array:
	return super._help_sources() if help_prefix.is_empty() else [-1, -1]

func refresh() -> void:
	# The level-up owner may restore an earlier physical class after a
	# rules result. Re-publish the selection before accepting another hit.
	_rows_dirty = true
	presented = false

func _is_button(slot: int) -> bool:
	if not waiting_message.is_empty() or not state.resources_ready: return slot == 1
	return super._is_button(slot)

func select_entry(slot: int) -> void:
	help_prefix = ""
	super.select_entry(slot)
