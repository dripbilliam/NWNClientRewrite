extends Node

# CX owns the windows, item layout, selection, pending actions and page requests.
# Only authoritative repository rows, inputs and server command callbacks cross here.
const BACKEND := &"NwnAlloy"
const INVALID := 0x7f000000
const Icons := preload("res://tools/alloy/quickbar_icons.gd")
const Items := preload("res://systems/native_data/item_icon.gd")
const WireText := preload("res://systems/native_data/native_text_encoding.gd")
const WornSlots := preload("res://systems/native_data/worn_slots.gd")
const Character := preload("res://systems/native_data/character_record_values.gd")
const WORDS := [3731, 7260, 6685, 6759, 6758, 6757, 1518, 123, 335, 1520, 2220, 67, 553]
const KEYS := [KEY_ESCAPE, KEY_ENTER, KEY_BACKSPACE, KEY_PAGEUP, KEY_PAGEDOWN, KEY_F,
	KEY_KP_ENTER, KEY_DELETE, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END, KEY_KP_0, KEY_KP_1,
	KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8, KEY_KP_9]
const STORE_TAG := 0x53746f72
const BARTER_TAG := 0x42617274

static var _next_view := 0
var inventory
var ui
var generation := -1
var server_address := ""
var player := INVALID
var view := 0
var keyboard := false
var dragging := false
var opened := false
var _dirty := true
var _failure := ""
var _player_lifetime := []
var _world_target := []
var _published := {}
var _adds := {}
var _equipment := []
var _loot := []
var _labels := []
var _revision := -1
var _associate := false
var _window_serial := 0

func setup(source, gameplay) -> void:
	inventory = source
	ui = gameplay
	_associate = source.window_role == "alternate"

func _other():
	if _associate or not is_instance_valid(ui) or not is_instance_valid(ui.inventory_windows): return null
	var other = ui.inventory_windows.alternate
	return other.alloy_inventory if is_instance_valid(other) and not other.closed else null

func _disclosed(id: int) -> bool:
	var record: Dictionary = ui.inventory_windows.metadata.get("alternate", {})
	return id != ui.controlled_id and record.get("ownerId") == id and record.get("receivedOpen") == true \
		and record.get("open") == true and record.get("actorId") == ui.controlled_id \
		and record.get("areaId") == inventory.area_id and record.get("serial") == inventory.window_serial \
		and record.get("receiptSerial") == inventory.window_receipt and inventory.window_receipt > 0 \
		and inventory.window_serial > 0 and ui.inventory_windows.handled.alternate == inventory.window_receipt

func observe_inventory() -> void:
	_dirty = true

func _current() -> bool:
	return is_inside_tree() and get_window().mode != Window.MODE_MINIMIZED and _owns_view()

func _owns_view() -> bool:
	if generation < 0 or not is_instance_valid(inventory) or inventory.closed \
			or not is_instance_valid(ui) or ui.closed or ui.generation != generation \
			or inventory.generation != generation or inventory.controlled_id != ui.controlled_id \
			or inventory.displayed_owner() != player or inventory.ui.wanted != opened: return false
	if _associate and (inventory.window_serial != _window_serial or not _disclosed(player)): return false
	var actor: Dictionary = inventory.objects.get(player, {})
	return actor.get("objectType") == 5 and not actor.get("replicationRemoved", false) \
		and _player_lifetime == [actor.get("nativeLifetime"), actor.get("clientKnownLifetime")]

func revealed() -> bool:
	return is_instance_valid(ui) and not ui.closed and ui.presentation_admitted and ui.gui_suspended \
		and ui.inventory_revealed() and not ui.playing_options_active

func _begin(epoch: int, id: int, lifetime: Array) -> String:
	var words: Array[String] = []
	for ref in WORDS:
		var entry: Dictionary = ui.text.fetch_reference(ref)
		if not entry.get("found", false): return "Missing CX inventory language reference %d" % ref
		words.append(str(entry.text))
	_next_view += 1
	view = _next_view
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_inv_begin", epoch, id, view,
			PackedInt32Array(KEYS), words, ui.controlled_id, inventory.window_serial if _associate else 0,
			inventory.window_receipt if _associate else 0)
	if not error.is_empty(): return error
	generation = epoch
	player = id
	_window_serial = inventory.window_serial if _associate else 0
	_player_lifetime = lifetime
	if not _associate:
		ui.modal_order.changed.connect(refresh_coverage)
	_dirty = true
	return ""

func retire() -> String:
	var other = _other()
	if is_instance_valid(other):
		var release: String = other.retire()
		if not release.is_empty(): return release
	if generation < 0: return ""
	if not _associate and is_instance_valid(ui) and is_instance_valid(ui.modal_order) \
			and ui.modal_order.changed.is_connected(refresh_coverage):
		ui.modal_order.changed.disconnect(refresh_coverage)
	var menu_error := ""
	if not _associate and is_instance_valid(ui) and is_instance_valid(ui.desktop) and is_instance_valid(ui.desktop.alloy_menu):
		if ui.desktop.alloy_menu.active: ui.desktop.cancel()
		menu_error = ui.desktop.alloy_menu.receive()
	if not _associate and is_instance_valid(inventory.item_context):
		inventory.item_context.cancel()
		if menu_error.is_empty(): menu_error = inventory.item_context.alloy_menu.receive()
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_inv_end", generation, player, view)
	if error.is_empty(): error = menu_error
	generation = -1
	player = INVALID
	opened = false
	dragging = false
	keyboard = false
	_player_lifetime.clear()
	_world_target.clear()
	_published.clear()
	_adds.clear()
	_equipment.clear()
	_loot.clear()
	_labels.clear()
	_revision = -1
	return error

func close() -> void:
	var error := retire()
	if not error.is_empty(): push_error("CX inventory release: " + error)
	ui = null
	inventory = null

func _exit_tree() -> void:
	close()

# A minimized surface cannot admit a new panel or send input. Keep publishing
# repository changes to the exact same CX views, including item withdrawals.
func _retain(epoch: int, owner: int, area: int) -> String:
	if not _failure.is_empty(): return _failure
	if generation < 0: return ""
	if not _can_retain(epoch, owner, area): return retire()
	return _publish_changes(inventory.objects[player])

func _can_retain(epoch: int, owner: int, area: int) -> bool:
	if epoch != generation or not _owns_view() or owner != inventory.controlled_id \
			or area != inventory.area_id or area != ui.area_id: return false
	var actor: Dictionary = inventory.objects[player]
	return actor.get("id") == player and not actor.get("destroyed", false) and not _player_lifetime.has(null)

func suspend(epoch: int, owner: int, area: int) -> String:
	var error := _retain(epoch, owner, area)
	if not error.is_empty() or generation < 0: return error
	var other = _other()
	return other._retain(epoch, owner, area) if is_instance_valid(other) else ""

func _publish_changes(actor: Dictionary) -> String:
	if _dirty or _revision != ui.text.revision:
		var error := _publish(actor)
		if not error.is_empty(): return error
		_dirty = false
		_revision = ui.text.revision
	return ""

func sync(epoch: int) -> String:
	var error := _sync_view(epoch)
	if not error.is_empty() or generation < 0: return error
	var other = _other()
	if is_instance_valid(other):
		error = other._sync_view(epoch)
		if not error.is_empty(): return error
	return _receive_menus()

func _receive_menus() -> String:
	var error: String = inventory.item_context.alloy_menu.receive()
	if not error.is_empty() or not is_instance_valid(ui.desktop) or not is_instance_valid(ui.desktop.alloy_menu):
		return error
	return ui.desktop.alloy_menu.receive()

func _sync_view(epoch: int) -> String:
	if not _failure.is_empty(): return _failure
	if _associate and generation < 0 and not inventory.ui.wanted: return ""
	if not is_instance_valid(ui) or ui.closed or inventory.closed or epoch != ui.generation \
			or epoch != inventory.generation: return "Stale CX inventory session"
	var id: int = inventory.displayed_owner() if _associate else inventory.controlled_id
	var actor: Dictionary = inventory.objects.get(id, {})
	var lifetime := [actor.get("nativeLifetime"), actor.get("clientKnownLifetime")]
	var eligible: bool = id >= 0 and id != INVALID and inventory.controlled_id == ui.controlled_id \
		and actor.get("objectType") == 5 and not actor.get("replicationRemoved", false)
	var error := ""
	if _associate:
		if not eligible or not _disclosed(id):
			if inventory.ui.wanted: inventory.ui.present_received(false)
			return retire()
		if generation >= 0 and _window_serial != inventory.window_serial:
			error = retire()
			if not error.is_empty(): return error
		if generation < 0 and not inventory.ui.wanted: return ""
	if generation >= 0 and (epoch != generation or id != player or not eligible or lifetime != _player_lifetime):
		error = retire()
		if not error.is_empty(): return error
	if not eligible or actor.get("id") != id or inventory.displayed_owner() != id:
		return "CX inventory has no current controlled player"
	if not inventory.icon_tables_ready() or ui.text.base.count == 0: return ""
	if generation < 0:
		error = _begin(epoch, id, lifetime)
		if not error.is_empty(): return error
	error = _publish_changes(actor)
	if not error.is_empty(): return error
	if not _associate:
		error = _state(get_viewport().get_mouse_position())
		if not error.is_empty(): return error
	if inventory.ui.wanted != opened:
		error = ClassDB.class_call_static(BACKEND, &"cx_inv_show", generation, player, view,
				int(inventory.ui.wanted), int(inventory.ui.alloy_notify))
		if not error.is_empty(): return error
		inventory.ui.alloy_notify = false
	return _receive_view(true)

func _stats(actor: Dictionary) -> String:
	var combat: Dictionary = actor.get("playerState", {}).get("combat", {})
	var stats: Dictionary = actor.get("inventoryStats", {})
	var weight: Variant = stats.get("field28c", combat.get("field978"))
	var ac: Variant = combat.get("armorClass", stats.get("field8c"))
	var facts: Dictionary = inventory.summary(actor)
	var next := [facts.gold, weight, ac, facts.capacity]
	if next == _labels: return ""
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_inv_stats", generation, player, view,
			int(facts.gold) if facts.gold != null else 0, int(weight) if weight != null else 0,
			str(int(ac)) if ac != null else "", str(int(facts.capacity)) if facts.capacity != null else "")
	if error.is_empty(): _labels = next
	return error

# PackedInt32Array keeps the exact bits of unsigned high object ids.
static func _packed(id: int) -> int:
	return id - 0x100000000 if id > 0x7fffffff else id

# Literal server names arrive as wire bytes projected through decodeGffText.
# Resolve TLK references normally. CX needs the display name for search and
# the original engine bytes (including colour payloads) for the tooltip.
static func _item_text(text, item: Dictionary, owner: int) -> Dictionary:
	var source: Variant = item.get("name", {})
	if source is Dictionary and source.has("text"):
		source = WireText.display_transport_text(source.text)
	var label: String = text.resolve(source, owner)
	var encoded := WireText.encode(label, 0, true, true)
	var raw := WireText.encode(item.get("field2c0", ""), 0)
	if not encoded.ready or not raw.ready: return {}
	return {"name":label, "nameBytes":"" if encoded.bytes.is_empty() else Marshalls.raw_to_base64(encoded.bytes),
			"field2b8":int(item.get("field2b8", 0)), "field2c0":"" if raw.bytes.is_empty() else Marshalls.raw_to_base64(raw.bytes)}

func _item(id: int, source: Dictionary, cell: Dictionary, possessor: int, gender: int) -> String:
	if not source.get("item") is Dictionary or source.get("id") != id or source.get("objectType") != 6:
		return "Invalid CX inventory object %d" % id
	var item: Dictionary = source.item
	if not item.has_all(["baseItem", "identified", "canUse", "properties"]) or not item.properties is Array:
		return "Incomplete received inventory data for %d" % id
	var identity := [source.get("nativeLifetime"), source.get("clientKnownLifetime"), source.get("inventoryAdmission")]
	var key := [identity, item, possessor, cell.get("channel"), cell.get("x"), cell.get("y"), gender, ui.text.revision,
			inventory._action_cell(id), item.get("field2b8", 0), item.get("field2c0", "")]
	var previous: Array = _published.get(id, [])
	if previous == key: return ""
	var error := ""
	if not previous.is_empty() and previous[0] != identity:
		error = _remove(id)
		if not error.is_empty(): return error
	if not _published.has(id) or previous[1] != item or previous[6] != gender:
		error = Icons.publish_item(ui, generation, player, view, id, item, 0 if gender == -1 else gender, true)
		if not error.is_empty(): return "CX inventory item %d: %s" % [id, error]
	var base := Items.row(ui.text.tables, "baseitems", int(item.baseItem))
	var properties := PackedInt32Array()
	for property in item.get("properties", []): properties.append(int(property.type))
	# Keep the exact model and colour counts disclosed on this item. The
	# inventory appearance record has no colour bytes on simple/composite items.
	var models := PackedInt32Array(item.get("parts", []))
	var colors := PackedInt32Array(item.get("colors", []))
	var name: String
	if ClassDB.class_has_integer_constant(BACKEND, &"CX_INVENTORY_WORN"):
		var fields := _item_text(ui.text, item, player)
		if fields.is_empty(): return "Invalid item text bytes for %d" % id
		name = JSON.stringify(fields)
	else:
		name = ui.text.resolve(item.get("name", {}), player)
	error = ClassDB.class_call_static(BACKEND, &"cx_inv_item", generation, player, view, id, possessor,
			int(cell.get("x", -1)), int(cell.get("y", -1)), int(item.baseItem),
			int(item.get("stackSize", item.get("field454", 1))), int(item.get("ghost", false)),
			int(item.canUse), int(item.identified), int(cell.get("channel") in ["C", "c"]),
			Items.number(base.get("EquipableSlots")) & 0xffffffff, Items.number(base.get("Stacking")) & 0xffff,
			int(Items.number(base.get("Container")) != 0), properties, name,
			int(item.get("gender", gender)), models, colors)
	if error.is_empty(): _published[id] = key
	return error

func _remove(id: int) -> String:
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_inv_remove", generation, player, view, id)
	if error.is_empty():
		_published.erase(id)
		_adds.erase(id)
		# A fresh object can occupy the same slot with the same numeric ID.
		_equipment.clear()
	return error

func _publish(actor: Dictionary) -> String:
	var error := _stats(actor)
	if not error.is_empty(): return error
	var items := {}
	var boxes := PackedInt32Array()
	var full_slots := ClassDB.class_has_integer_constant(BACKEND, &"CX_INVENTORY_WORN")
	var worn := WornSlots.read(actor, inventory.objects) if full_slots else PackedInt32Array()
	var grid := PackedInt32Array()
	grid.resize(7 * 5)
	grid.fill(INVALID)
	var gender := int(actor.get("appearance", {}).get("gender", -1))
	var container_id := int(inventory.containers.get("C", INVALID))
	var container: Dictionary = inventory.inventories.get("c" if _associate else "C", {})
	inventory.container_page = int(container.get("panel", 0))
	# The requested panel advances before its reply. A late add still updates
	# the last grid the server sent. Keep passing the requested page separately.
	var grid_page := int(container.get("arrivalPanel", inventory.container_page))
	var channels := ["i", "r", "c"] if _associate else ["I", "R", "C", "A", "B"]
	for channel in channels:
		for cell in inventory.inventories.get(channel, {}).get("entries", []):
			var id := int(cell.id)
			var source: Dictionary = inventory.objects.get(id, {})
			var where: Variant = source.get("inventoryLocation")
			if source.get("replicationRemoved", false) or not source.has("item") or not where is Dictionary \
					or where.get("channel") != channel or source.get("inventoryLocationStatus") == "last-disclosed": continue
			if channel in ["R", "I", "B", "r", "i"] and where.get("ownerId") != player: continue
			if channel in ["C", "c"] and (container_id == INVALID or where.get("ownerId") != container_id): continue
			if where.get("ownerId") == null: continue
			error = _item(id, source, where, int(where.ownerId), gender)
			if not error.is_empty(): return error
			items[id] = true
			match channel:
				"I", "i":
					boxes.append(int(where.slot))
					boxes.append(_packed(id))
				"C", "c":
					# Each server add supplies one cell in the disclosed 7x5 repository.
					var row := int(where.y) - 5 * grid_page
					if row >= 0 and row < 5:
						var column := int(where.x)
						if column < 0 or column >= 7: return "Invalid CX loot column"
						grid[row * 7 + column] = _packed(id)
				"R", "r", "A", "B":
					var receipt := [channel, where.get("addSerial")]
					if _adds.get(id) != receipt:
						if channel in ["R", "r"]:
							error = ClassDB.class_call_static(BACKEND, &"cx_inv_add", generation, player, view, id, int(where.y))
						else:
							error = ClassDB.class_call_static(BACKEND, &"cx_inv_barter", generation, player, view, id)
						if not error.is_empty(): return error
						_adds[id] = receipt
	# GI boxes and the private creature slots have distinct lifetimes. CX.WornIds
	# owns precedence, including the equipped appearance before the first GI.
	for mask in actor.get("clientEquipmentSlots", {}):
		var id := int(actor.clientEquipmentSlots[mask])
		if not full_slots:
			worn.append(int(mask))
			worn.append(_packed(id))
		if id == INVALID or items.has(id): continue
		var source: Dictionary = inventory.objects.get(id, {})
		if source.get("replicationRemoved", false) or not source.has("item") \
				or source.get("equipmentOwnerId") != player: continue
		error = _item(id, source, {}, player, gender)
		if not error.is_empty(): return error
		items[id] = true
	for id in _published.keys():
		if items.has(id): continue
		error = _remove(id)
		if not error.is_empty(): return error
	var equipped := [boxes, worn, inventory.inventories.get("i" if _associate else "I", {}).get("addSerial")]
	if _equipment != equipped:
		error = ClassDB.class_call_static(BACKEND, &"cx_inv_equipment", generation, player, view, boxes, worn)
		if not error.is_empty(): return error
		_equipment = equipped
	return _container(container_id, grid)

func _container(id: int, grid: PackedInt32Array) -> String:
	var source: Dictionary = inventory.objects.get(id, {})
	var record: Dictionary = inventory.inventories.get("c" if _associate else "C", {})
	var serial := int(record.get("pageSerial", 0))
	var title: Variant = source.get("item", {}).get("name", source.get("replicated", {}).get("name", {}))
	var name_text: String = ui.text.resolve(title, player) if id != INVALID else ""
	var page := int(inventory.container_page)
	var pages := int(record.get("pageCount", 1)) if id != INVALID else 0
	var next := [id, record.get("receipt"), serial, page, pages, name_text, grid, source.get("objectType")]
	if next == _loot: return ""
	var arrived: bool = id != INVALID and serial > 0 and (_loot.is_empty() or _loot[0] != id or _loot[1] != next[1] or _loot[2] != serial)
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_inv_loot", generation, player, view,
			id, int(source.get("objectType") == 6), pages, name_text, page, grid,
			int(record.arrivalPanel) if arrived else -1, int(record.get("receipt", -1)) if id != INVALID else -1)
	if error.is_empty(): _loot = next
	return error

func _pixel(point: Vector2) -> Vector2i:
	return Vector2i((get_viewport().get_final_transform() * point).floor())

func blocks_pointer(point: Vector2) -> bool:
	if (not opened and not keyboard) or not _current(): return false
	var at := _pixel(point)
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_hit", generation, player, view, at.x, at.y)
	if hit is int: return hit != 0
	_failure = str(hit)
	return false

func _state(point: Vector2, event: InputEventMouse = null) -> String:
	var modal: bool = not ui.presentation_admitted or ui.playing_options_active or ui.modal_order.has_live_top()
	var clicks := 2 if event is InputEventMouseButton and event.double_click else 1
	var actor: Dictionary = inventory.objects.get(player, {})
	var associate_type := int(actor.get("replicated", {}).get("field908", 0))
	var can_interact := Character.cfg(ui.text.tables, "ALL_ASSOCIATES_CAN_INTERACT", 0)
	# StoreDrag is live pointer state. It can end on focus loss, withdrawal
	# or a GUI cancellation without a second left button event.
	var store = inventory.store_skin
	var stock := {}
	if is_instance_valid(store) and store.is_visible_in_tree():
		var delivered: Vector2 = store.drag_pointer(event)
		stock = store.active_drag()
		if not stock.is_empty(): point = delivered
	var at := _pixel(point)
	return ClassDB.class_call_static(BACKEND, &"cx_inv_state", generation, player, view, int(modal),
			int(event.shift_pressed if event != null else Input.is_key_pressed(KEY_SHIFT)),
			int(event.ctrl_pressed if event != null else Input.is_key_pressed(KEY_CTRL)),
			int(event.alt_pressed if event != null else Input.is_key_pressed(KEY_ALT)),
			at.x, at.y, int(not ui.desktop.target.is_empty()), int(get_viewport().gui_is_dragging()), clicks,
			int(inventory.ui.wanted), int(ui.presentation_enabled), associate_type, can_interact, int(revealed()),
			int(stock.get("itemId", 0)), int(stock.get("width", 0)), int(stock.get("height", 0)))

# A modal can take the release and close again between two frames. Publish
# both edges without draining commands from inside a window activation.
func refresh_coverage() -> void:
	if _associate or not _failure.is_empty() or not _current(): return
	_failure = _state(get_viewport().get_mouse_position())
	if not _failure.is_empty(): return
	var flags: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_flags", generation, player, view)
	if not flags is int:
		_failure = str(flags)
		return
	keyboard = bool(flags & 2)
	dragging = bool(flags & 4)

# Ask UiHost at the key edge, including the first event after opening a menu.
func suppress_chords() -> bool:
	if generation < 0 or not _current(): return false
	var flags: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_flags", generation, player, view)
	if flags is int: return bool(flags & 8)
	_failure = str(flags)
	return true

func key_input(key: int, shift: bool, ctrl: bool, alt: bool, text: String) -> bool:
	var other = _other()
	if not _current() or (not opened and not (is_instance_valid(other) and other.opened) \
			and not keyboard and not inventory.item_context.active() and not ui.desktop.radial_active()): return false
	if not _failure.is_empty(): return true
	_failure = _state(get_viewport().get_mouse_position())
	if not _failure.is_empty(): return true
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_key", generation, player, view,
			key, int(shift), int(ctrl), int(alt), text)
	if not result is int:
		_failure = str(result)
		return true
	keyboard = bool(result & 2)
	_failure = receive()
	return bool(result & 1) or keyboard or not _failure.is_empty()

# CX closes the player inventory before SendPossessFamiliar. Dispatch its
# status on this same input, without reentering the radial or associate menu.
func before_possession(epoch: int, actor: int, area: int) -> bool:
	if _associate or not _failure.is_empty() or not _current() or not _can_retain(epoch, actor, area): return false
	var admitted := view
	_failure = ClassDB.class_call_static(BACKEND, &"cx_inv_possess", generation, player, view)
	if not _failure.is_empty(): return false
	_failure = _receive_view(false)
	return _failure.is_empty() and view == admitted and _current() and _can_retain(epoch, actor, area)

func toggle() -> bool:
	if not _current(): return false
	_failure = _state(get_viewport().get_mouse_position())
	if not _failure.is_empty(): return false
	# Request an ordinary show when the panel is already open beneath GUI suspension.
	var show: bool = opened and ui.gui_suspended and not ui.inventory_revealed()
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_toggle", generation, player, view, int(not show))
	if not result is int:
		_failure = str(result)
		return false
	var accepted: bool = result != 0
	_failure = receive()
	if not accepted: ui.chat.append_message({"system":true, "text":ui.text.raw({"strRef":68708})})
	return accepted and _failure.is_empty()

func split_stack(item: int, amount: int) -> String:
	if _associate or not _current() or not opened: return "Retired CX inventory split"
	# Drain earlier page and visibility callbacks before dispatching the approved
	# quantity. Recheck the same opening and disclosure after those callbacks.
	var opening: int = inventory.view_serial
	var owner_view := view
	var cell: Dictionary = inventory._action_cell(item)
	var error := _receive_view(false)
	if not error.is_empty(): return error
	if not _current() or not opened or view != owner_view or inventory.view_serial != opening \
			or inventory.pending.has(item) or cell.get("channel") not in ["R", "C"] \
			or cell.get("inventoryAdmission") == null or cell != inventory._action_cell(item):
		return "The selected inventory stack changed"
	if _dirty:
		error = _publish(inventory.objects[player])
		if not error.is_empty(): return error
		_dirty = false
	if not _published.has(item): return "The selected stack left the CX inventory"
	error = ClassDB.class_call_static(BACKEND, &"inventory_split", generation, player, view, item, amount)
	if not error.is_empty(): return error
	# The installed action posts synchronously. Consume it before any refresh.
	return _receive_view(false)

func cycle_backpack_tab(direction: int) -> void:
	key_input(KEY_PAGEUP if direction < 0 else KEY_PAGEDOWN, Input.is_key_pressed(KEY_SHIFT),
			Input.is_key_pressed(KEY_CTRL), Input.is_key_pressed(KEY_ALT), "")

func pointer_input(event: InputEventMouse) -> String:
	_world_target.clear()
	if not _current(): return ""
	if _dirty:
		var published := _publish(inventory.objects[player])
		if not published.is_empty(): return published
		_dirty = false
	var error := _state(event.position, event)
	if not error.is_empty(): return error
	# Refresh the held source after cx_inv_state, including a release in the
	# same frame as the first motion. CX receives this pointer only once.
	if not _associate and is_instance_valid(ui.barter) and ui.barter.active() and get_viewport().gui_is_dragging():
		error = ui.barter.view.sync_drag(event.position)
		if not error.is_empty(): return error
	if (opened or keyboard) and (get_viewport().gui_is_dragging() or (event is InputEventMouseButton and \
			event.button_index == MOUSE_BUTTON_LEFT)):
		return _target(event.position)
	return ""

func _target(point: Vector2) -> String:
	var skin = ui.desktop.quickbar_frame
	var slot := -1
	if skin.alloy_pick.is_valid() and skin.layout_ready:
		var hit: int = skin.alloy_pick.call(point)
		if hit >= 0 and not ui.desktop.quickbar_covered(point): slot = hit
	var tag := 0
	var store = inventory.store_skin
	if not _associate and is_instance_valid(store) and store.is_visible_in_tree():
		var picked: int = store.pick(point)
		if picked == 9 or picked >= 32: tag = STORE_TAG
	if not _associate and is_instance_valid(ui.barter) and ui.barter.active() and ui.barter.view.own_hit(point):
		tag = BARTER_TAG
	var kind := 0
	var id := INVALID
	var object_type := 0
	var position := Vector3.ZERO
	var associate_type := 0
	var master := INVALID
	var container := false
	if slot < 0 and tag == 0 and not ui.blocks_pointer(point) \
			and is_instance_valid(ui.world_registry) and is_instance_valid(ui.world_camera):
		var segment: PackedVector3Array = ui.world_registry.alloy_segment(ui.world_camera, point)
		var hit: Dictionary = ui.world_registry.pick_native_from_segment(segment, -1)
		if not hit.is_empty() and int(hit.id) >= 0:
			var picked: Dictionary = inventory.objects.get(int(hit.id), {})
			if picked.get("clientKnownLifetime") == null or not is_instance_valid(ui.alloy_interact) \
					or not ui.alloy_interact.inventory_target_current(int(hit.id), picked):
				hit = {}
			else:
				_world_target = [int(hit.id), picked.get("nativeLifetime"), picked.clientKnownLifetime]
		if not hit.is_empty():
			position = hit.position
			if int(hit.id) < 0:
				kind = 1
			else:
				kind = 2
				id = int(hit.id)
				var source: Dictionary = inventory.objects.get(id, {})
				object_type = int(source.get("objectType", 0))
				var facts: Dictionary = source.get("replicated", {})
				associate_type = int(facts.get("field908", 0))
				master = int(facts.get("master", INVALID))
				if object_type == 6 and source.get("item", {}).has("baseItem"):
					var base := Items.row(ui.text.tables, "baseitems", int(source.item.baseItem))
					container = Items.number(base.get("Container")) != 0
	return ClassDB.class_call_static(BACKEND, &"cx_inv_target", generation, player, view, slot, tag,
			kind, id, object_type, position.x, position.y, position.z, associate_type, master, int(container))

# DrawFrame can emit a status while the window is closed. Dispatch it
# against this presentation's owner before the next disclosure arrives.
func presented(epoch: int, owner: int, area: int) -> String:
	if _associate or not _current() or not _can_retain(epoch, owner, area): return ""
	return _receive_view(false)

func receive() -> String:
	if is_inside_tree() and get_window().mode == Window.MODE_MINIMIZED: return ""
	var error := _receive_view(false)
	if not error.is_empty(): return error
	var other = _other()
	if is_instance_valid(other):
		error = other._receive_view(false)
		if not error.is_empty(): return error
	return _receive_menus()

func _receive_view(sync_request: bool) -> String:
	if generation < 0 or (not sync_request and not _current()): return ""
	var closing := false
	while true:
		var event: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_event", generation, player, view)
		if not event is Array: return str(event)
		if event.is_empty(): break
		if event.size() == 18 and event[0] == "Status": closing = event[3] == 0
		var error := _action(event)
		if not error.is_empty(): return error
	var flags: Variant = ClassDB.class_call_static(BACKEND, &"cx_inv_flags", generation, player, view)
	if not flags is int: return str(flags)
	opened = bool(flags & 1)
	keyboard = bool(flags & 2)
	dragging = bool(flags & 4)
	if opened != inventory.ui.wanted:
		# A refresh or warm-up can send Status(false) without closing the player window.
		if not opened and closing and inventory.store.get("open", false):
			inventory.send_command({"kind":"native-store", "operation":"close", "storeGeneration":int(inventory.store.generation)})
		var restore := not _associate and not opened and revealed()
		inventory.ui.present_received(opened)
		if restore:
			ui.restore_inventory_parent()
			ui.project_inventory_visibility()
	if _associate and not opened: return retire()
	return ""

# Match the exact publication CX used, including equipment slots and bag receipts.
func _released_cell(id: int) -> Dictionary:
	if not _published.has(id): return {}
	var shown: Array = _published[id]
	var source: Dictionary = inventory.objects.get(id, {})
	var cell: Dictionary = inventory._action_cell(id)
	if source.get("inventoryLocationStatus") != "current" or source.get("replicationRemoved", false) \
			or cell.get("inventoryAdmission") == null or cell != shown[8] \
			or shown[0] != [source.get("nativeLifetime"), source.get("clientKnownLifetime"), cell.inventoryAdmission]: return {}
	return cell

func _action(event: Array) -> String:
	if event.size() != 18: return "Incomplete CX inventory event"
	var kind: String = event[0]
	var id: int = event[1]
	var x: int = event[3]
	var y: int = event[4]
	var other: int = event[5]
	var target: int = event[9]
	if _associate and (not _disclosed(player) or inventory.window_serial != _window_serial or kind not in ["Status", "SelectPanel"]):
		return "Invalid CX associate inventory callback " + kind
	var world_drop := {}
	if kind in ["drop", "use", "barter", "gold"]:
		if _associate or _player_lifetime.size() != 2: return ""
		world_drop = {"actorId":player, "actorLifetime":_player_lifetime[1]}
		if target != INVALID and (kind != "gold" or id != INVALID):
			var source: Dictionary = inventory.objects.get(target, {})
			if _world_target != [target, source.get("nativeLifetime"), source.get("clientKnownLifetime")]: return ""
			world_drop.targetLifetime = _world_target[2]
		_world_target.clear()
		if kind != "gold" and inventory._action_cell(id).get("inventoryAdmission") == null: return ""
	if not event[7].is_empty(): ui.gui_sound_requested.emit(event[7])
	match kind:
		"Status":
			var status := {"kind":"inventory-open" if x != 0 else "inventory-close", "ownerId":player}
			if x != 0: status.windowOnly = true
			if not _associate: status.actorLifetime = _player_lifetime[1]
			inventory.send_command(status)
		"SelectPanel":
			inventory.page = x
			inventory.send_command({"kind":"inventory-page", "page":x, "retainBackpackRows":true})
		"CloseLoot", "CloseContainer", "LootStep":
			var container_id := int(inventory.containers.get("C", INVALID))
			if container_id == INVALID or (kind == "CloseLoot" and container_id != other): return ""
			var receipt := int(inventory.inventories.get("C", {}).get("receipt", -1))
			if kind != "CloseLoot" and (id != container_id or y != receipt): return ""
			var op := "use" if kind == "CloseLoot" else "close"
			if kind == "LootStep":
				op = "next" if x else "previous"
			inventory.send_command({"kind":"inventory-container", "operation":op, "targetId":container_id,
					"containerReceipt":receipt})
		"MoveWindow":
			# CX already persisted the player window position in its own knobs.
			pass
		"HoverItem":
			if inventory.store.get("open", false): inventory.merchant_hover(id)
		"Refused":
			if not event[6].is_empty(): ui.chat.append_message({"text":event[6], "system":true})
		"Target":
			if ui.desktop.target.is_empty(): return ""
			if int(ui.desktop.target.get("type", 0)) in [2, 44] and not ui.desktop.target_cursor(id).get("valid", false): return ""
			ui.desktop.cast_target(id, Vector3.ZERO)
		"Aim":
			inventory.ability_requested.emit(id)
		"Radial":
			inventory.item_menu(id, get_viewport().get_final_transform().affine_inverse() * Vector2(x, y), event[15])
		"Use":
			inventory.send_command({"kind":"item-use", "itemId":id})
		"Equip":
			if _released_cell(id).is_empty(): return ""
			inventory.send_command({"kind":"item-action", "itemId":id, "operation":"equip", "slot":event[2]})
		"Split":
			inventory.send_command({"kind":"item-action", "itemId":id, "operation":"split", "amount":x})
		"Merge":
			if _released_cell(id).is_empty() or _released_cell(other).is_empty(): return ""
			inventory.send_command({"kind":"item-action", "itemId":other, "operation":"merge", "targetItemId":id})
		"Move", "Take", "Unequip", "Put":
			var destination: int = event[14]
			var command := {"kind":"item-action", "itemId":id, "operation":"unequip" if kind == "Unequip" else "move",
					"x":x, "y":y, "destinationId":destination}
			var released := _released_cell(id)
			if released.is_empty(): return ""
			# CX sends Move, Take and Put through the same native sender.
			if released.channel == "C" and destination in [player, INVALID]:
				command.containerReceipt = released.receipt
			if destination != player and destination != INVALID and destination != inventory.active_container_id():
				command.destinationCell = _released_cell(destination)
				if command.destinationCell.is_empty(): return ""
			inventory.send_command(command)
		"Buy", "sell":
			if not inventory.store.get("open", false): return ""
			if other != 0 and other != inventory.store_skin.view: return ""
			if kind == "sell" and _released_cell(id).is_empty(): return ""
			if _associate or not inventory.store_skin.accepts_drop(kind, id): return ""
			var request := {"kind":"native-store", "operation":"buy" if kind == "Buy" else "sell",
					"itemId":id, "storeGeneration":int(inventory.store.generation)}
			if kind == "Buy" and x != 255:
				request.x = x
				request.y = y
			inventory.send_command(request)
		"quickbar":
			var cell := _released_cell(id)
			if not cell.is_empty(): ui.desktop.assign(x, {"type":1, "itemId":id, "intParam":y}, cell)
		"offer":
			if not ui.barter.active() or ui.barter.state.serial != event[16] or ui.barter.state.partnerId != other \
					or ui.barter.state.ownLocked or ui.barter.pending.has("lock") or ui.barter.pending.has("close"):
				return ""
			if id == INVALID:
				inventory.send_command({"kind":"inventory-gold", "actorId":player, "amount":event[17], "targetId":other,
						"placement":true, "x":x, "y":y, "barterSerial":event[16]})
			else:
				var cell := _released_cell(id)
				if cell.get("channel") == "R": ui.barter.item_command("add", id, x, y, cell)
		"drop":
			inventory.send_command({"kind":"item-action", "operation":"drop", "itemId":id,
					"position":event.slice(11, 14), "worldDrop":world_drop})
		"use":
			inventory.send_command({"kind":"item-use", "itemId":id, "targetId":target, "worldDrop":world_drop})
		"barter":
			ui.desktop.command({"kind":"native-barter", "operation":"start", "targetId":target, "itemId":id,
					"sourceCell":inventory._action_cell(id), "worldDrop":world_drop})
		"gold":
			var payment := {"kind":"inventory-gold", "actorId":player, "amount":x, "targetId":id, "worldDrop":world_drop}
			if id == INVALID: payment.position = event.slice(11, 14)
			inventory.send_command(payment)
		_:
			return "Unknown CX inventory event " + kind
	return ""
