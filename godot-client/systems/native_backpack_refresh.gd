extends RefCounted

# One request owns the player's backpack stream. Remember what needs a
# second look separately from the rows the player can already see.
const ALL := 0x3f
const DWELL_MS := 300
var visible_mask := 0
var stale := 0
var priority := 0
var selected := -1
var waiting := -1
var resting_since := 0
var action_at := -DWELL_MS
var previous: Array = []

static func first(mask: int) -> int:
	for i in 6:
		if mask & (1 << i): return i
	return -1

func start(mask: int, request_id: int, now: int) -> int:
	visible_mask = mask & ALL
	if visible_mask == 0: visible_mask = 1
	stale = ALL
	priority = 0
	previous = []
	resting_since = now
	action_at = now - DWELL_MS
	var target := first(visible_mask)
	claim(target, request_id)
	return target

func claim(target: int, request_id: int) -> void:
	selected = target
	waiting = request_id
	priority &= ~(1 << target)
	stale &= ~(1 << target)

func release(request_id: int) -> bool:
	if waiting < 0 or waiting != request_id: return false
	waiting = -1
	return true

func touch(page: int, now: int, unknown_placement: bool) -> void:
	if unknown_placement: stale = ALL
	if page >= 0 and page < 6:
		priority |= 1 << page
		stale |= 1 << page
	# A move or a use can change the server's page independently.
	selected = -1
	action_at = now

func observe(actor: Dictionary, inventories: Dictionary, container_id: int, objects: Dictionary) -> void:
	var combat: Dictionary = actor.get("playerState", {}).get("combat", {})
	var equipment := {}
	for cell in inventories.get("I", {}).get("entries", []):
		equipment[int(cell.slot)] = int(cell.id)
	var loot := {}
	var container: Dictionary = inventories.get("C", {})
	for cell in container.get("entries", []):
		var item: Dictionary = objects.get(int(cell.id), {}).get("item", {})
		loot[int(cell.id)] = [cell.x, cell.y, item.get("stackSize", item.get("field454"))]
	var state := [combat.get("field898"), actor.get("inventoryStats", {}).get("field28c", combat.get("field978")),
		equipment, container_id, container.get("receipt"), container.get("pageCount"), loot]
	if state == previous: return
	if not previous.is_empty():
		# An equipment swap can also return an item to the streamed page.
		var worn_changed: bool = equipment != previous[2]
		stale |= ALL if selected < 0 or worn_changed else ALL & ~(1 << selected)
	previous = state

func want(mask: int, now: int, search: bool) -> int:
	mask &= ALL
	if mask != 0 and visible_mask != mask:
		# Keep the intersection of overlapping views. Renew returning pages
		# even when there has been no change in weight, gold or equipment.
		var entered := mask & ~visible_mask
		if selected >= 0: entered &= ~(1 << selected)
		stale |= entered
		visible_mask = mask
		resting_since = now
	if waiting >= 0 or now - action_at < DWELL_MS: return -1
	if priority: return first(priority)
	if now - resting_since < DWELL_MS: return -1
	var visible := stale & visible_mask
	if visible: return first(visible)
	# NWNAnalog's explicit search includes offscreen pages.
	return first(stale) if search else -1
