extends Node

# The gameplay owner supplies the actual item slots to CX. Keep only the
# owning inventory lifetime here. Selection and all submenu state live in CX.
const BACKEND := &"NwnAlloy"
const Icons := preload("res://tools/alloy/quickbar_icons.gd")
var active := false
var _commands
var _cx
var _failure := ""

func setup(commands) -> void:
	_commands = commands
	_cx = commands.inventory.alloy_inventory

func open_at(point: Vector2, item_id: int) -> void:
	if active or not _commands.is_current():
		_failure = "Stale or duplicate CX item menu request"
		return
	if not _cx._published.has(item_id):
		# A store or shortcut can disclose an item outside the player's repositories.
		var player: Dictionary = _cx.inventory.objects.get(_cx.player, {})
		var gender := int(player.get("appearance", {}).get("gender", 0))
		_failure = Icons.publish_item(_cx.ui, _cx.generation, _cx.player, _cx.view,
				item_id, _commands.item(), gender, true)
		if not _failure.is_empty(): return
	var at: Vector2i = _cx._pixel(point)
	_failure = ClassDB.class_call_static(BACKEND, &"cx_item_menu_open", _cx.generation, _cx.player, _cx.view,
			item_id, _commands, at.x, at.y, _commands.item_title(), _cx.server_address)
	active = _failure.is_empty()

func cancel() -> void:
	if not active: return
	active = false
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_item_menu_close",
			_cx.generation, _cx.player, _cx.view, _commands)
	if not error.is_empty(): _failure = error

func blocks_pointer(point: Vector2) -> bool:
	if not active: return false
	var at: Vector2i = _cx._pixel(point)
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_item_menu_hit",
			_cx.generation, _cx.player, _cx.view, _commands, at.x, at.y)
	if hit is int: return hit != 0
	_failure = str(hit)
	return false

func receive() -> String:
	if not _failure.is_empty() or not active: return _failure
	if not _commands.is_current():
		_commands.cancel()
		return _failure
	var action: Variant = ClassDB.class_call_static(BACKEND, &"cx_item_menu_event",
			_cx.generation, _cx.player, _cx.view, _commands)
	if not action is int: return str(action)
	if action < 0:
		_commands.cancel()
	elif action > 0:
		cancel()
		if _failure.is_empty() and not _commands.dispatch_leaf(action):
			return "CX returned an unavailable item action"
	return _failure
