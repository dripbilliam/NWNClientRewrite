extends RefCounted

# The installed item has two actual sub-spells. Request its action rows
# through the same on-demand item_slots callback as a shortcut.
const Policy := preload("res://systems/native_data/item_radial.gd")
const Check := preload("res://tools/alloy/quickbar_spell_check.gd")
var policy := Policy.new()
var item := {}
var commands := {}
var serial := 0
const Trade := preload("res://tools/alloy/menu_trade_check.gd")
var trade_rows := []
var player_inventory := {}
var trade_index := 0
var trade_record := {}

func install(catalog, root: String) -> bool:
	var text := preload("res://systems/native_data/talk_text.gd").new()
	if not text.base.open_file(root.path_join("lang/en/data/dialog.tlk")): return false
	var parser := preload("res://systems/native_data/two_da.gd").new()
	for name in ["baseitems", "iprp_spells", "spells"]:
		text.publish_table(name, parser.parse(catalog.get_resource(name, 2017).get_string_from_ascii()))
		if not parser.failure.is_empty(): return false
	policy.rules = Policy.Rules.new()
	policy.rules.text = text
	var sample: Array = Check.CASES[2]
	var raw: Variant = Check.read_item(catalog.get_resource(sample[0], 2025), sample)
	if raw is String: return false
	var prop: Dictionary = raw.PropertiesList[0]
	item = {"baseItem":raw.BaseItem, "properties":[{"type":prop.PropertyName, "subtype":prop.Subtype,
			"costValue":prop.CostValue}]}
	var players: Array = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	for player in players:
		if player.has("trade"):
			trade_rows = player.trade.items
			player_inventory = player.trade.inventory
	return trade_rows.size() == 9

# During the two Vulkan visits the managed check writes the actual CX
# releases into the same extension array used by cx_inv_event.
func inventory_actions(events: Array) -> int:
	if events.size() != 20 * 18: return 1
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	var inventory = preload("res://systems/native_inventory.gd").new()
	var panel = preload("res://tools/alloy/cx_inventory.gd").new()
	inventory.add_child(panel)
	var actor := int(player_inventory.player)
	inventory.controlled_id = actor
	panel.inventory = inventory
	panel.player = actor
	panel.ui = {"desktop":desktop}
	desktop.actor_id = actor
	desktop.generation = 1
	desktop.area_id = int(player_inventory.areaId)
	desktop.objects[actor] = {"id":actor}
	desktop.rules.text = policy.rules.text
	inventory.containers["C"] = int(player_inventory.owned.items[0].id)
	inventory.inventories["C"] = {"receipt":int(player_inventory.owned.receipt)}
	for row in player_inventory.items + player_inventory.owned.items:
		if row.channel not in ["R", "C", "I"]: continue
		var id := int(row.id)
		inventory.objects[id] = row
		desktop.objects[id] = row
		panel._published[id] = [[row.get("nativeLifetime"), row.clientKnownLifetime, row.inventoryAdmission],
				row.item, row.owner, row.channel, row.get("x"), row.get("y"), 0, 0, inventory._action_cell(id)]
	var requests := []
	desktop.request.connect(func(request): requests.append(request.duplicate(true)))
	for offset in range(0, events.size(), 18):
		var event := events.slice(offset, offset + 18)
		if event[0] != "quickbar" or not panel._action(event).is_empty(): break
	panel.ui = null
	inventory.free()
	desktop.free()
	if requests.size() != 20: return 1
	print("CX inventory shortcut requests=", JSON.stringify(requests))
	return 0

# Each order check borrows the facts and actions of one installed item.
func menu_store_input() -> PackedInt32Array:
	if not trade_record.is_empty(): return PackedInt32Array()
	trade_record = trade_rows[trade_index]
	trade_index = (trade_index + 1) % trade_rows.size()
	return Trade.facts(trade_record)

func get_slots(parent: int) -> Array:
	if not trade_record.is_empty():
		if parent != 0: return []
		var rows := Trade.slots(policy, trade_record)
		trade_record = {}
		return rows
	var values: Array
	if parent == 0:
		commands.clear()
		values = policy.powers(item)
	else:
		var creator: Dictionary = commands.get(parent, {})
		if creator.get("action") != "variants": return []
		values = policy.variants(item, creator.index)
	var slots := []
	for action in values:
		serial += 1
		action.submenu = action.action == "variants"
		commands[serial] = action
		slots.append(Policy.menu_slot(action, serial, true, false))
	return slots