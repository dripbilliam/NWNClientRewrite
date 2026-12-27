extends RefCounted

# The creature's private array can outlive a helmet unequip receipt.
# Send both facts, including absence of a disclosed inventory slot.
static func read(actor: Dictionary, objects: Dictionary) -> PackedInt32Array:
	var worn: Dictionary = actor.get("clientEquipmentSlots", {})
	var head := int(worn.get(1, worn.get("1", 0x7f000000)))
	var item: Dictionary = objects.get(head, {})
	var result := PackedInt32Array([int(item.has("inventoryEquipmentSlot")), int(item.get("inventoryEquipmentSlot", 0))])
	for i in 18:
		var mask := 1 << i
		result.append(int(worn.get(mask, worn.get(str(mask), 0x7f000000))))
	return result