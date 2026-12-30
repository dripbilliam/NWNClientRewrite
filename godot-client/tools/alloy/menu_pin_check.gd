extends SceneTree

# This private run asks the actual creature command producer for its rows
# and accepts receipts locally. It never sends a party or chat message.
const Policy := preload("res://systems/native_data/item_radial.gd")
const Creature := preload("res://systems/native_data/creature_radial.gd")
var creature := Creature.new()
var player := 0
var receipts := []
var probes := 0
var spell_menu := preload("res://systems/native_data/spell_radial.gd").new()
var spell_rows := []
var spell_receipts := []
var openings := 0
const Trade := preload("res://tools/alloy/menu_trade_check.gd")
var trade := {}
var policy := Policy.new()

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not run(args[0]):
		push_error("CX installed menu input check failed")
		quit(1)
		return
	quit(0)

func run(root: String) -> bool:
	var players: Array = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	for record in players:
		if record.has("withdrawn"): player = int(record.facts.playerOid)
		if record.has("trade"): trade = record.trade
	if not player or trade.is_empty(): return false
	var text := preload("res://systems/native_data/talk_text.gd").new()
	var catalog := preload("res://systems/native_data/resource_catalog.gd").new()
	if not catalog.mount_install(root) or not text.base.open_file(root.path_join("lang/en/data/dialog.tlk")): return false
	creature.rules = Policy.Rules.new()
	creature.rules.text = text
	spell_menu.rules = creature.rules
	policy.rules = creature.rules
	var parser := preload("res://systems/native_data/two_da.gd").new()
	text.publish_table("spells", parser.parse(catalog.get_resource("spells", 2017).get_string_from_ascii()))
	if not parser.failure.is_empty(): return false
	for record in players:
		if record.has("withdrawn"): _read_spells(record.facts)
	if spell_rows.size() != 2: return false
	# The window reads facts before requesting a root. Test the same nine
	# admissions twice, including the boundary between option settings.
	var actions := preload("res://tools/alloy/menu_action_check.gd").new()
	if not actions.install(catalog, root): return false
	for pass_index in 2:
		for record in trade.items:
			if actions.menu_store_input() != Trade.facts(record): return false
			if actions.get_slots(0) != Trade.slots(policy, record): return false
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension):
		if GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK: return false
	var error: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog_menu", catalog, self)
	if not error is String or not error.is_empty():
		push_error(str(error))
		return false
	print("CX commands player=", player, " probes=", probes, " receipts=", receipts.size())
	var expected := []
	for command in creature.commands(): expected.append(int(command.binding.intParam))
	return receipts == expected and probes == 17 and spell_receipts == [int(spell_rows[0].binding.intParam)]

# The extension uses its ordinary event writer. Run those commands through
# the player inventory and capture the request before any network send.
func _offer(panel, event: Array) -> bool:
	var state: Dictionary = trade.inventory.barter
	var actor := int(state.actorId)
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	var barter = preload("res://systems/native_barter.gd").new()
	var sent := []
	desktop.actor_id = actor
	desktop.area_id = int(state.areaId)
	desktop.generation = 1
	desktop.objects[actor] = {"id":actor}
	desktop.request.connect(func(message): sent.append(message))
	barter.owner_ui = {"tables_ready":false, "desktop":desktop}
	barter.actor = actor
	barter.epoch = desktop.generation
	barter.area = desktop.area_id
	barter.state = state
	barter.objects = panel.inventory.objects
	panel.ui = {"barter":barter}
	var err: String = panel._action(event)
	panel.ui = null
	barter.free()
	desktop.free()
	if not err.is_empty() or sent.size() != 1: return false
	print("CX inventory offer request=", JSON.stringify(sent[0]))
	return true

func inventory_actions(events: Array) -> int:
	var offers := 6 if trade.inventory.has("barter") else 0
	if events.size() != (39 + offers) * 18: return 1
	var inventory := preload("res://systems/native_inventory.gd").new()
	var panel := preload("res://tools/alloy/cx_inventory.gd").new()
	inventory.add_child(panel)
	var player_id := int(trade.inventory.player)
	inventory.controlled_id = player_id
	panel.inventory = inventory
	panel.player = player_id
	panel._player_lifetime = [null, int(trade.inventory.actorLifetime)]
	for item in trade.inventory.items:
		inventory.objects[int(item.id)] = item
		# Include the actual worn admissions used by positioned unequip.
		if item.channel in ["R", "I"]:
			panel._published[int(item.id)] = [[item.get("nativeLifetime"), item.clientKnownLifetime, item.inventoryAdmission],
					item.item, item.owner, item.channel, item.get("x", -1), item.get("y", -1), 0, 0, inventory._action_cell(int(item.id))]
	var sent := []
	inventory.request.connect(func(message): sent.append(message))
	var receipt := int(trade.inventory.loot.receipt)
	inventory.containers["C"] = int(trade.inventory.container)
	inventory.inventories["C"] = {"receipt":receipt}
	var i := 0
	var normal := 0
	var sales := 0
	for raw in 39 + offers:
		var event := events.slice(raw * 18, (raw + 1) * 18)
		if event[0] == "sell":
			var bag: Dictionary = trade.items[1]
			if event[1] != int(bag.id) or event[5] != int(bag.storeGeneration) or panel._released_cell(event[1]).is_empty() \
					or not panel._action(event).is_empty() or sent.size() != i:
				inventory.free()
				return 1
			print("CX inventory merchant output=", JSON.stringify({"kind":event[0], "itemId":event[1], "view":event[5]}))
			sales += 1
			continue
		if event[0] == "offer":
			if not trade.inventory.has("barter") or not _offer(panel, event):
				inventory.free()
				return 1
			continue
		var role := normal % 12
		normal += 1
		if role == 9:
			if event[0] != "drop" or event[8] != 1 or not inventory.objects.has(event[1]) or inventory.objects[event[1]].channel != "R":
				inventory.free()
				return 1
			if not panel._action(event).is_empty() or sent.size() != i + 1:
				inventory.free()
				return 1
			print("CX inventory world request=", JSON.stringify(sent[i]))
			i += 1
			continue
		if role in [6, 7, 8]:
			if role == 8:
				if event[0] != "Target" or not inventory.objects.has(event[1]) or inventory.objects[event[1]].channel != "I":
					inventory.free()
					return 1
			elif event[0] != "Buy" or not panel._action(event).is_empty() or sent.size() != i:
				inventory.free()
				return 1
			print("CX inventory merchant output=", JSON.stringify({"kind":event[0], "itemId":event[1],
					"x":event[3], "y":event[4], "view":event[5]}))
			continue
		var column := i % 9
		var valid: bool
		if column in [2, 3, 4]:
			valid = event[0] == ("CloseContainer" if column == 4 else "LootStep")
			inventory.inventories.C.receipt = receipt + 1
			if not panel._action(event).is_empty() or sent.size() != i:
				inventory.free()
				return 1
			inventory.inventories.C.receipt = receipt
		elif column in [0, 1, 5]:
			valid = event[0] == "Status" and event[3] == int(column == 0)
		else:
			valid = event[0] == "Unequip" and event[14] == player_id
		if not valid or not panel._action(event).is_empty() or sent.size() != i + 1:
			inventory.free()
			return 1
		var label := "CX inventory possession status=" if column == 5 else "CX inventory command="
		if column in [2, 3, 4]: label = "CX inventory container request="
		print("CX inventory warmup status=" if column < 2 else label, JSON.stringify(sent[i]))
		i += 1
	inventory.free()
	return 0 if normal == 36 and sales == 3 else 1

# Use a prepared spell that can target its caster and one that cannot.
func _read_spells(actor: Dictionary) -> void:
	var prepared: Array = actor.classes[0].memorized
	var ctx := {"actor":actor, "targetBit":1, "assignment":false}
	for allowed in [true, false]:
		for level in prepared.size():
			var found := false
			for slot in prepared[level]:
				if not slot is Dictionary or not slot.readied or slot.isDomain: continue
				var id := int(slot.spellId)
				if spell_menu.target_allowed(ctx, id) != allowed: continue
				var binding := {"type":2, "intParam":id, "classIndex":0, "metamagic":int(slot.metaType), "domainLevel":0}
				var uses: int = prepared[level].count(slot)
				var entry: Dictionary = spell_menu.spell_entry(ctx, spell_rows.size(), id, binding, uses, level)
				if entry.submenu or entry.icon.is_empty() or entry.label.is_empty(): continue
				spell_rows.append(entry)
				found = true
				break
			if found: break

func menu_store_input() -> PackedInt32Array:
	if openings < 3 or openings - 3 >= trade.items.size(): return PackedInt32Array()
	return Trade.facts(trade.items[openings - 3])

func get_slots(parent: int) -> Array:
	if parent != 0: return []
	openings += 1
	var rows := []
	if openings > 2:
		return Trade.slots(policy, trade.items[openings - 3])
	for entry in creature.commands() if openings == 1 else spell_rows:
		rows.append(Policy.menu_slot(entry, rows.size() + 1, false, false))
	return rows

func self_action(actor: int, key: String, param: int, spell: int, cls: int, domain: int, meta: int, spontaneous: int, activate: int) -> int:
	if actor != player: return -1
	probes += 1
	if key == "cast":
		if (param & 65535) != spell: return -1
		for entry in spell_rows:
			var binding: Dictionary = entry.binding
			if int(binding.intParam) != spell: continue
			if [cls,domain,meta,spontaneous] != [binding.classIndex,binding.domainLevel,binding.metamagic,binding.spontaneous]: return -1
			if not spell_menu.target_allowed({"targetBit":1}, spell): return 0
			if activate: spell_receipts.append(spell)
			return 1
		return -1
	if key != "chat" or [spell,cls,domain,meta,spontaneous] != [0,0,0,0,0]: return -1
	if creature.common.command(param).is_empty(): return 0
	if activate: receipts.append(param)
	return 1