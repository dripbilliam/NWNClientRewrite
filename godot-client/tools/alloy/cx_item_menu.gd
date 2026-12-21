extends Node

# The gameplay owner supplies the actual action slots to CX. Both sources use
# the current player session. Selection and all submenu state live in CX.
const BACKEND := &"NwnAlloy"
const Icons := preload("res://tools/alloy/quickbar_icons.gd")
var active := false
var _commands
var _cx
var _failure := ""

func setup(commands, player_view = null) -> void:
	_commands = commands
	_cx = player_view if player_view != null else commands.inventory.alloy_inventory

func open_at(point: Vector2, item_id: int) -> void:
	if active or not _commands.is_current():
		_failure = "Stale or duplicate CX item menu request"
		return
	var merchant_view := -1
	var channel: String = _commands.current_row().get("channel", "")
	if channel in ["A", "B"]:
		# Both sides of the trade already have a live CX inventory icon.
		if not _cx._published.has(item_id):
			_failure = "Missing CX inventory item for barter menu"
			return
	elif channel == "M":
		# The stock scene already owns the exact resource names and palette.
		merchant_view = _cx.inventory.store_skin.view
		if merchant_view < 0:
			_failure = "Expired merchant menu source"
			return
	elif not _cx._published.has(item_id):
		# A shortcut can disclose an item outside the player's repositories.
		var player: Dictionary = _cx.inventory.objects.get(_cx.player, {})
		var gender := int(player.get("appearance", {}).get("gender", 0))
		_failure = Icons.publish_item(_cx.ui, _cx.generation, _cx.player, _cx.view,
				item_id, _commands.item(), gender, true)
		if not _failure.is_empty(): return
	_open(point, item_id, 6, true, _commands.item_title(), merchant_view)

func open_target(point: Vector2, target_id: int, kind: int, title: String, _keyboard: bool) -> void:
	if active or not _commands.is_current():
		_failure = "Stale or duplicate CX action menu request"
		return
	_open(point, target_id, kind, false, title)

func _open(point: Vector2, target_id: int, kind: int, inventory_item: bool, title: String, merchant_view: int = -1) -> void:
	var at: Vector2i = _cx._pixel(point)
	_failure = ClassDB.class_call_static(BACKEND, &"cx_menu_open", _cx.generation, _cx.player, _cx.view,
			target_id, _commands, at.x, at.y, title, _cx.server_address, kind, int(inventory_item), merchant_view)
	active = _failure.is_empty()

func cancel() -> void:
	if not active: return
	_close()
	if is_instance_valid(_cx.ui.desktop): _cx.ui.desktop.clear_self_action()

func _close() -> void:
	active = false
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_menu_close",
			_cx.generation, _cx.player, _cx.view, _commands)
	if not error.is_empty(): _failure = error

func blocks_pointer(point: Vector2) -> bool:
	if not active: return false
	var at: Vector2i = _cx._pixel(point)
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_menu_hit",
			_cx.generation, _cx.player, _cx.view, _commands, at.x, at.y)
	if hit is int: return hit != 0
	_failure = str(hit)
	return false

func receive() -> String:
	if not _failure.is_empty() or not active: return _failure
	if not _commands.is_current():
		_commands.cancel()
		return _failure
	var action: Variant = ClassDB.class_call_static(BACKEND, &"cx_menu_event",
			_cx.generation, _cx.player, _cx.view, _commands)
	if not action is int: return str(action)
	if action == -2:
		# CX resolved the player action while the original menu was held.
		# Leave the CX input callback before calling any gameplay controls.
		_close()
		var desktop = _cx.ui.desktop
		var accepted: bool = _failure.is_empty() and desktop.dispatch_self_action()
		desktop.clear_self_action()
		_commands.cancel()
		if not accepted and _failure.is_empty(): return "Rejected CX self action after menu release"
	elif action < 0:
		_commands.cancel()
	elif action > 0:
		cancel()
		if _failure.is_empty() and not _commands.dispatch_leaf(action):
			return "CX returned an unavailable menu action"
	return _failure
