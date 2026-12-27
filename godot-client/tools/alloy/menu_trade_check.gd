extends RefCounted

# Use the same installed menu records in the headless and device checks.
const Policy := preload("res://systems/native_data/item_radial.gd")

static func facts(record: Dictionary) -> PackedInt32Array:
	var objects := {}
	if record.has("headSlot"):
		objects[int(record.worn["1"])] = {"inventoryEquipmentSlot":record.headSlot}
	return Policy.store_input(record.store, {"clientEquipmentSlots":record.worn}, objects)

static func slots(policy, item: Dictionary) -> Array:
	var rows := []
	for entry in policy.root(item, item):
		entry.submenu = entry.action == "spells"
		rows.append(Policy.menu_slot(entry, rows.size() + 1, true, false))
	return rows