extends Node

const WindowPanel = preload("res://systems/draggable_panel.gd")
const REGULAR_PRIORITY := 0x20
const MEMORIZATION_PRIORITY := 0x10
const DIALOGUE_PRIORITY := 0x40
const THREE_SLOT_WIDTH := 1160.0
const SLOT_WIDTH := 440.0

var host: Control
var enabled := false
var windows: Dictionary = {}
var admission_order: Array[int] = []
var opening: Array[int] = []
var map_id := 0
var restore_map: Callable
var map_displaced := false
var manual_minimap := false
var shop_id := 0
var shop_inventory := 0
var dialogue_id := 0
var dialogue_close: Array[int] = []
var deferred_closes: Array[int] = []
var can_evict: Callable
var chat_bounds: Callable
var _right_first := false
var refresh_queued := false

func configure(desktop: Control, safe_to_close: Callable) -> void:
	host = desktop
	can_evict = safe_to_close
	set_process_input(false)
	host.resized.connect(request_refresh)

func watch(panel: WindowPanel, priority: int = REGULAR_PRIORITY, logical_open: Callable = Callable(), close_slot: Callable = Callable(), protected: WindowPanel = null, lifetime: Callable = Callable()) -> void:
	var id := panel.get_instance_id()
	if windows.has(id): return
	windows[id] = {"panel": panel, "rank": priority, "is_open": logical_open,
		"close": close_slot if close_slot.is_valid() else panel.request_window_close,
		"protected_id": protected.get_instance_id() if is_instance_valid(protected) else 0,
		"lifetime": lifetime, "token": null, "slot": -1, "closing": false, "shop_closes": 0, "waiting_for": 0}
	panel.visibility_changed.connect(_visibility_changed.bind(id))
	panel.close_requested.connect(request_refresh)
	panel.tree_exited.connect(request_refresh)
	request_refresh()

func set_map(panel: WindowPanel, reopen: Callable) -> void:
	map_id = panel.get_instance_id()
	restore_map = reopen

func set_manual_minimap(value: bool) -> void:
	if manual_minimap == value: return
	manual_minimap = value
	map_displaced = false
	if map_id == 0: return
	_capture_window(map_id)
	# Preference changes only rearrange open windows. Map exclusion must not
	# evict a live occupant or participate in the temporary map reopen rule.
	opening.erase(map_id)
	request_refresh()

func set_shop(panel: WindowPanel, inventory: WindowPanel) -> void:
	shop_id = panel.get_instance_id()
	shop_inventory = inventory.get_instance_id()

func set_dialogue(panel: WindowPanel, inventory: WindowPanel, sheet: WindowPanel) -> void:
	dialogue_id = panel.get_instance_id()
	dialogue_close = [inventory.get_instance_id(), sheet.get_instance_id()]

func end_gameplay_scope() -> void:
	map_displaced = false
	opening.clear()
	deferred_closes.clear()
	for id in admission_order:
		var row: Dictionary = windows[id]
		row.waiting_for = 0
		row.closing = false
	set_process_input(false)

func set_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	map_displaced = false
	set_process_input(false)
	opening.clear()
	deferred_closes.clear()
	for id in admission_order:
		var row: Dictionary = windows[id]
		row.slot = -1
		if is_instance_valid(row.panel): row.panel.restore_manual_window_position()
	# Previewing the option arranges open windows without closing their owners.
	_capture()
	opening.clear()
	request_refresh()

func request_refresh() -> void:
	if refresh_queued or not is_instance_valid(host) or is_queued_for_deletion(): return
	refresh_queued = true
	_refresh.call_deferred()

func resume_pending_placement() -> void:
	if not opening.is_empty() or not deferred_closes.is_empty(): request_refresh()

func _visibility_changed(id: int) -> void:
	if windows.has(id): _capture_window(id)
	request_refresh()

func _capture() -> void:
	for id: int in windows.keys(): _capture_window(id)

func _capture_window(id: int) -> void:
	if not windows.has(id): return
	var row: Dictionary = windows[id]
	var panel: WindowPanel = row.panel
	var admitted := admission_order.has(id)
	if not is_instance_valid(panel) or panel.is_queued_for_deletion():
		if admitted: _retire(id)
		windows.erase(id)
		return
	var is_open: Callable = row.is_open
	var owner_open: bool = is_open.call() if is_open.is_valid() else panel.visible
	if id == map_id and manual_minimap: owner_open = false
	panel.set_stock_window_drag_locked(enabled and owner_open)
	var lifetime: Callable = row.lifetime
	var token: Variant = lifetime.call() if owner_open and lifetime.is_valid() else null
	if admitted and (not owner_open or token != row.token):
		_retire(id)
		admitted = false
	if not admitted and owner_open and panel.visible:
		row.token = token
		admission_order.append(id)
		if id == map_id: map_displaced = false
		if enabled:
			var paired := opening.find(shop_inventory) if id == shop_id else -1
			if paired >= 0: opening.insert(paired, id)
			else: opening.append(id)
			if id == shop_id: row.shop_closes = 2

func _retire(id: int) -> void:
	admission_order.erase(id)
	opening.erase(id)
	if id == dialogue_id: deferred_closes.clear()
	else: deferred_closes.erase(id)
	var row: Dictionary = windows[id]
	row.closing = false
	row.waiting_for = 0
	_release_slot(row)

func _release_slot(row: Dictionary) -> void:
	var slot: int = row.slot
	row.slot = -1
	if is_instance_valid(row.panel): row.panel.restore_manual_window_position()
	if slot < 0: return
	# Stock fills the closing anchor with the furthest surviving anchor above it.
	# Packed registration order stays independent of anchor order.
	var next: Dictionary = {}
	var largest := slot
	for survivor in admission_order:
		var candidate: Dictionary = windows[survivor]
		if candidate.slot <= largest: continue
		largest = candidate.slot
		next = candidate
	if not next.is_empty(): next.slot = slot

func _refresh() -> void:
	refresh_queued = false
	if not is_instance_valid(host): return
	_capture()
	if not enabled: return
	var width := host.size.x
	if width <= 0.0: return
	set_process_input(false)
	var capacity := 3 if width >= THREE_SLOT_WIDTH else 2
	_drain_openings(capacity)
	while not deferred_closes.is_empty():
		var next := deferred_closes[0]
		if admission_order.has(next) and not _request_close(next): break
		deferred_closes.erase(next)
	for id in admission_order:
		var row: Dictionary = windows[id]
		if row.slot < 0 and not opening.has(id):
			var slot := _free_slot()
			if slot >= 0 and slot < capacity: row.slot = slot
		if row.slot >= 0:
			# Keep the stock slot order and eviction rules. When opening the
			# first panel, put it on the side with less overlap with CX chat.
			if row.slot == 0 and not row.panel.stock_window_position and chat_bounds.is_valid():
				var chat: Rect2 = chat_bounds.call()
				var panel := Rect2(Vector2.ZERO, row.panel.size)
				var left := panel.intersection(chat).get_area()
				panel.position.x = _anchor_x(1, width)
				_right_first = panel.intersection(chat).get_area() < left
			var anchor: int = 1 - row.slot if _right_first and row.slot < 2 else row.slot
			row.panel.apply_stock_window_position(Vector2(_anchor_x(anchor, width), 0.0))
	if map_displaced and admission_order.is_empty() and restore_map.is_valid() and (not can_evict.is_valid() or can_evict.call()):
		map_displaced = false
		restore_map.call()

func _drain_openings(capacity: int) -> void:
	while not opening.is_empty():
		var id := opening[0]
		var row: Dictionary = windows[id]
		if id == shop_id and not _prepare_shop(row): return
		if id != map_id and admission_order.has(map_id) and windows[map_id].slot >= 0:
			if not _request_close(map_id): return
			map_displaced = true
			_capture_window(map_id)
			if admission_order.has(map_id): return
		var slot := _free_slot()
		if (slot < 0 or slot >= capacity) and row.waiting_for == 0:
			var victim := _lowest_priority_member(row.protected_id)
			if victim == 0 or not _request_close(victim): return
			row.waiting_for = victim
			_capture_window(victim)
			slot = _free_slot()
		if admission_order.has(row.waiting_for): return
		row.waiting_for = 0
		if not admission_order.has(id): continue
		if slot < 0: return
		row.slot = slot
		opening.pop_front()
		if id == dialogue_id: deferred_closes.assign(dialogue_close)

func _prepare_shop(row: Dictionary) -> bool:
	if admission_order.has(row.waiting_for): return false
	row.waiting_for = 0
	while row.shop_closes > 0:
		var victim := 0
		var highest := -1
		for id in admission_order:
			var candidate: Dictionary = windows[id]
			if candidate.slot <= highest: continue
			highest = candidate.slot
			victim = id
		if victim == 0 or (victim == map_id and highest == 0):
			row.shop_closes = 0
			break
		if victim == shop_inventory:
			if not _safe_to_close(): return false
			# The incoming shop shares the inventory session. Reassign its slot
			# after the shop without ending the newly admitted server session.
			var inventory: Dictionary = windows[victim]
			admission_order.erase(victim)
			_release_slot(inventory)
			admission_order.append(victim)
			opening.insert(1, victim)
		else:
			if not _request_close(victim): return false
			row.waiting_for = victim
			_capture_window(victim)
		row.shop_closes -= 1
		if admission_order.has(row.waiting_for): return false
		row.waiting_for = 0
	return true

func _request_close(id: int) -> bool:
	var row: Dictionary = windows[id]
	if row.closing: return false
	if not _safe_to_close(): return false
	row.closing = true
	row.close.call()
	return true

func _safe_to_close() -> bool:
	if can_evict.is_valid() and not can_evict.call():
		set_process_input(true)
		return false
	return true

func _input(event: InputEvent) -> void:
	if (event is InputEventMouseButton or event is InputEventKey) and not event.pressed:
		request_refresh()

func _lowest_priority_member(protected_id: int) -> int:
	var victim := 0
	var priority := 0x100
	for id in admission_order:
		var row: Dictionary = windows[id]
		if row.slot < 0: continue
		var rank: int = row.rank | (0x80 if id == protected_id else 0)
		if rank >= priority: continue
		priority = rank
		victim = id
	return victim

func _free_slot() -> int:
	var used := 0
	for id in admission_order:
		var slot: int = windows[id].slot
		if slot >= 0: used |= 1 << slot
	for slot in 3:
		if (used & (1 << slot)) == 0: return slot
	return -1

static func _anchor_x(slot: int, width: float) -> float:
	var remaining := maxf(0.0, floorf(width) - SLOT_WIDTH)
	match slot:
		1: return remaining
		2: return floorf(remaining * 0.5)
		_: return 0.0
