extends SceneTree
## Detached command/lifetime checks. No native views, frame submissions or sockets.
const ACTOR := 0x80000001
const ASSOCIATE := 0x80000002
const ITEM := 0x80000031
const STOCK := 0x80000032
const BAG := 0x80000033
const LOOT := 0x80000034

var sent: Array[Dictionary] = []
var failures: Array[String] = []
var ui
var inventory

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, reason: String) -> void:
	if not ok: failures.append(reason)

func _capture(command: Dictionary) -> void:
	sent.append(command.duplicate(true))

func _bind() -> void:
	ui = preload("res://systems/native_gameplay_ui.gd").new()
	ui.presentation_enabled = false
	ui.generation = 3
	ui.area_id = 7
	ui.controlled_id = ACTOR
	ui.text.tables.baseitems = {"orderedRows":[{"InvSlotWidth":"1","InvSlotHeight":"1","EquipableSlots":"16"}]}
	ui.request.connect(_capture)
	inventory = preload("res://systems/native_inventory.gd").new()
	ui.inventory = inventory
	ui.add_child(inventory)
	# Bind the same owners without configuring a viewport, tooltip router or modal surfaces.
	inventory.text_owner = ui.text
	inventory.ui = preload("res://systems/server_inventory.gd").new()
	inventory.alloy_inventory = preload("res://tools/alloy/cx_inventory.gd").new()
	inventory.store_skin = preload("res://tools/alloy/cx_store.gd").new()
	inventory.stack_dialog = preload("res://tools/alloy/cx_stack_popup.gd").new()
	inventory.item_context = preload("res://systems/native_item_context.gd").new()
	for owner in [inventory.alloy_inventory, inventory.store_skin, inventory.stack_dialog, inventory.item_context]:
		inventory.add_child(owner)
	inventory.alloy_inventory.setup(inventory, ui)
	inventory.store_skin._inventory = inventory
	inventory.store_skin._ui = ui
	inventory.stack_dialog.setup(inventory, ui)
	inventory.item_context.configure(inventory)
	inventory.ui.presentation_status.connect(inventory._alloy_visibility)
	inventory.request.connect(ui.request.emit)
	ui.inventory_windows = preload("res://systems/native_inventory_windows.gd").new()
	ui.add_child(ui.inventory_windows)
	ui.inventory_windows.configure(ui, null, "", "")

func _item(id: int, channel: String, owner: int) -> Dictionary:
	return {"id":id,"objectType":6,"nativeLifetime":3,"clientKnownLifetime":5,
		"inventoryAdmission":12,"inventoryLocationStatus":"current",
		"inventoryLocation":{"channel":channel,"ownerId":owner,"x":2,"y":1},
		"item":{"baseItem":0,"cost":80,"stackSize":4,"name":{"text":"Inventory check"}}}

func _command(id: int, operation: String) -> Dictionary:
	return {"kind":"inventory-action","viewId":inventory.view_serial,"entryId":id,"operation":operation}

func _items(raw: Dictionary, item: Dictionary) -> void:
	var panel = inventory.ui
	panel.open()
	var first: int = inventory.view_serial
	panel.open()
	_check(panel.wanted and panel.alloy_notify and first > 0 and inventory.view_serial == first, "duplicate local open")
	panel.present_received(true)
	_check(not panel.alloy_notify and inventory.view_serial == first, "server visibility echoed or replaced current view")
	var stale := _command(ITEM, "examine")
	panel.close_inventory()
	inventory.input_request(stale)
	panel.present_received(true)
	inventory.input_request(stale)
	_check(sent.is_empty() and inventory.view_serial > first, "closed or superseded item command")
	var examine := _command(ITEM, "examine")
	item.inventoryLocation.x = 3
	inventory.input_request(examine)
	item.inventoryLocation.x = 2
	item.inventoryLocationStatus = "last-disclosed"
	inventory.input_request(examine)
	item.inventoryLocationStatus = "current"
	item.replicationRemoved = true
	inventory.input_request(examine)
	item.replicationRemoved = false
	inventory.input_request(_command(ITEM, "equip").merged({"slot":2}))
	inventory.input_request(_command(ITEM, "split").merged({"amount":5}))
	_check(sent.is_empty(), "stale or withdrawn cell, invalid equipment slot or oversized split")
	inventory.input_request(examine)
	_check(sent.size() == 1 and sent[0].kind == "examine" and sent[0].actorId == ACTOR and
		sent[0].actorLifetime == 8 and sent[0].sourceCell == inventory._action_cell(ITEM), "missing actor or cell on Examine")
	sent.clear()
	inventory.stack_dialog.open_item(examine)
	_check(inventory.stack_dialog._current(), "stack edit had no live source")
	item.inventoryAdmission += 1
	_check(not inventory.stack_dialog._current(), "reused item inherited old stack edit")
	inventory.stack_dialog.cancel()
	var drop := _command(ITEM, "drop")
	inventory.input_request(drop)
	inventory.input_request(drop)
	_check(sent.size() == 1 and sent[0].sourceCell.inventoryAdmission == 13 and inventory.pending.has(ITEM), "drop duplicate or lost new admission")
	if sent.is_empty(): return
	var old: int = sent[0].requestId
	inventory.receive({"kind":"inventory-command-result","accepted":false,"requestId":old})
	inventory.input_request(drop)
	inventory.receive({"kind":"inventory-command-result","accepted":false,"requestId":old})
	inventory.receive({"kind":"inventory-result","success":true,"itemId":ITEM,"operation":"equip"})
	inventory.receive({"kind":"inventory-result","success":true,"itemId":ITEM,"operation":"drop","alternate":true})
	_check(sent.size() == 2 and sent[1].requestId > old and inventory.pending.get(ITEM, {}).get("request_id") == sent[1].requestId,
		"retired, unrelated or alternate result settled retry")
	inventory.receive({"kind":"inventory-result","success":true,"itemId":ITEM,"operation":"drop"})
	_check(inventory.pending.get(ITEM, {}).get("accepted", false) and inventory.objects.has(ITEM), "accepted drop changed source before disclosure")
	inventory.update_world(2, 7, ACTOR, [], [ITEM], {})
	_check(inventory.objects.has(ITEM), "previous generation withdrew current item")
	raw.inventories[0][1].entries.clear()
	inventory.update_world(3, 7, ACTOR, [], [ITEM], raw)
	inventory._settle_pending_items()
	inventory.input_request(examine)
	_check(inventory.pending.is_empty() and sent.size() == 2 and not inventory.objects.has(ITEM), "item survived repository withdrawal")
	sent.clear()

func _container(raw: Dictionary) -> void:
	raw.containers = [["C",BAG]]
	raw.inventories.append(["C",{"receipt":31,"entries":[{"id":LOOT,"x":2,"y":1}]}])
	inventory.update_world(3, 7, ACTOR, [_item(LOOT, "C", BAG)], [], raw)
	inventory.input_request(_command(LOOT, "pickup"))
	_check(sent.size() == 1 and sent[0].operation == "move" and sent[0].destinationId == ACTOR and
		sent[0].sourceCell.receipt == 31 and sent[0].containerReceipt == 31, "container move lost server receipt")
	inventory.receive({"kind":"inventory-result","success":true,"itemId":LOOT,"operation":"move"})
	_check(inventory.pending.has(LOOT), "container transfer retired before receipt")
	raw.inventories[1][1].receipt = 32
	inventory.update_inventory(raw)
	inventory._settle_pending_items()
	_check(not inventory.pending.has(LOOT), "superseded container receipt stayed pending")
	# The server may acknowledge a move before sending its repository update.
	# A page turn between the two would change which chest rows it sends.
	sent.clear()
	var from_bag := _item(ITEM, "R", ACTOR)
	var into := {"kind":"item-action","operation":"move","itemId":ITEM,"destinationId":BAG,"x":0,"y":4}
	var turn := {"kind":"inventory-container","operation":"next","targetId":BAG,"containerReceipt":32}
	var reverse := turn.merged({"operation":"previous"}, true)
	inventory.update_world(3, 7, ACTOR, [from_bag], [], raw)
	inventory.send_command(into.duplicate())
	inventory.send_command(turn.duplicate())
	inventory.receive({"kind":"inventory-result","success":true,"itemId":ITEM,"operation":"move"})
	inventory._settle_pending_items()
	_check(sent.size() == 1 and inventory.pending.has(ITEM), "page changed before deposit publication")
	inventory.update_world(3, 7, ACTOR, [], [ITEM], raw)
	inventory.send_command(reverse.duplicate())
	inventory._settle_pending_items()
	_check(sent.size() == 3 and sent[1].operation == "next" and sent[2].operation == "previous"
			and not inventory.pending.has(ITEM), "CX page burst reordered or stranded")
	sent.clear()
	inventory.update_world(3, 7, ACTOR, [from_bag], [], raw)
	inventory.send_command(into.duplicate())
	inventory.send_command(turn.duplicate())
	inventory.update_world(3, 7, ACTOR, [], [ITEM], raw)
	inventory._settle_pending_items()
	_check(sent.size() == 1, "page changed before deposit acknowledgement")
	inventory.receive({"kind":"inventory-result","success":true,"itemId":ITEM,"operation":"move"})
	inventory.send_command(reverse.duplicate())
	inventory._settle_pending_items()
	_check(sent.size() == 3 and sent[1].operation == "next" and sent[2].operation == "previous",
			"page turn overtook the acknowledged deposit")
	sent.clear()
	inventory.update_world(3, 7, ACTOR, [from_bag], [], raw)
	inventory.send_command(into.duplicate())
	inventory.send_command(turn.duplicate())
	raw.inventories[1][1].receipt = 33
	inventory.update_inventory(raw)
	inventory.receive({"kind":"inventory-result","success":false,"itemId":ITEM,"operation":"move"})
	inventory._settle_pending_items()
	_check(sent.size() == 1 and inventory._container_steps.is_empty(), "deposit advanced a replacement opening")
	inventory.update_world(3, 7, ACTOR, [], [ITEM], raw)
	raw.containers.clear()
	raw.inventories.pop_back()
	inventory.update_world(3, 7, ACTOR, [], [LOOT], raw)
	sent.clear()

func _merchant(raw: Dictionary, item: Dictionary) -> void:
	raw.store = {"open":true,"generation":9,"sellRate":150,"buyRate":50,"identifyPrice":20,"panel":0,"page":0}
	raw.inventories[0][1].entries.append({"id":ITEM,"x":2,"y":1})
	raw.inventories.append(["M",{"entries":[{"id":STOCK,"x":2,"y":1}]}])
	inventory.update_world(3, 7, ACTOR, [item,_item(STOCK, "M", 0x7f000000)], [], raw)
	var buy := _command(STOCK, "buy")
	buy.kind = "inventory-store"
	inventory.input_request(buy.merged({"x":3}))
	inventory.input_request(buy.merged({"viewId":-1}, true))
	inventory.input_request(buy.merged({"entryId":ITEM}, true))
	inventory.input_request(buy.merged({"operation":"sell"}, true))
	inventory.send_command({"kind":"native-store","operation":"buy","storeGeneration":8,"itemId":STOCK})
	_check(sent.is_empty(), "invalid merchant view, coordinates, side or generation admitted")
	inventory.input_request(buy)
	inventory.input_request(buy)
	inventory.input_request(buy.merged({"operation":"identify","entryId":ITEM}, true))
	_check(sent.size() == 2 and sent[0].storeGeneration == 9 and sent[0].sourceCell == inventory._action_cell(STOCK) and
		sent[1].identifyPrice == 20 and sent[1].sourceCell == inventory._action_cell(ITEM), "merchant commands lost item identity or quote")
	if sent.size() != 2: return
	var rejected := {"kind":"native-action-result","action":"native-store","accepted":false,"itemId":STOCK,"requestId":sent[1].requestId}
	inventory.receive(rejected)
	_check(inventory.pending.size() == 2, "mismatched item and request cleared a transaction")
	rejected.requestId = sent[0].requestId
	inventory.receive(rejected)
	_check(not inventory.pending.has(STOCK) and inventory.pending.has(ITEM), "merchant rejection settled a different item")
	inventory.receive({"kind":"examine","type":"item","targetId":ITEM})
	_check(inventory.pending.is_empty(), "identify reply left item pending")
	inventory.ui.examine_mode = true
	inventory.ui.close_inventory()
	inventory.update_inventory(raw)
	_check(sent.size() == 3 and sent[2].operation == "close" and sent[2].storeGeneration == 9 and
		not inventory.ui.wanted and not inventory.ui.examine_mode and inventory.ui.blocked_store_generation == 9, "closed merchant reopened on unchanged generation")
	raw.store.generation = 10
	inventory.update_inventory(raw)
	_check(inventory.ui.wanted and inventory.store_skin._wanted(), "next merchant generation was blocked")
	inventory.input_request(buy)
	inventory.ui.present_received(false)
	_check(sent.size() == 3 and not inventory.ui.alloy_notify and inventory.ui.blocked_store_generation == 10, "expired quote accepted or server close echoed")
	raw.store = {}
	raw.inventories.pop_back()
	inventory.update_world(3, 7, ACTOR, [], [STOCK], raw)
	sent.clear()

func _associate(raw: Dictionary) -> void:
	var windows = ui.inventory_windows
	var other = windows.alternate
	var record := {"actorId":ACTOR,"areaId":7,"ownerId":ASSOCIATE,"rawOwnerId":ASSOCIATE,
		"receivedOpen":true,"open":true,"serial":4,"receiptSerial":11}
	raw.windows = {"alternate":record}
	raw.inventories.append(["r",{"entries":[]}])
	inventory.ui.present_received(true)
	windows.synchronize(3, 7, ACTOR, raw)
	_check(not other.ui.wanted and windows.handled.alternate == 0, "associate opened before owner disclosure")
	inventory.update_world(3, 7, ACTOR, [{"id":ASSOCIATE,"objectType":5,"nativeLifetime":9,"clientKnownLifetime":10}], [], raw)
	windows.synchronize(3, 7, ACTOR, raw)
	_check(other.ui.wanted and other.alloy_inventory._disclosed(ASSOCIATE) and not other.ui.alloy_notify and
		other.inventories.has("r") and not other.inventories.has("R") and not inventory.inventories.has("r"), "associate ownership or repository crossed roles")
	other.send_command({"kind":"item-action","operation":"drop","itemId":ITEM})
	other.input_request(_command(ITEM, "examine"))
	other.send_command({"kind":"inventory-page","page":1})
	record.receiptSerial = 12
	windows.observe(raw.windows)
	other.send_command({"kind":"inventory-page","page":2})
	_check(sent.size() == 2 and sent[0].inventoryRole == "alternate" and sent[0].ownerId == ASSOCIATE and
		sent[0].windowSerial == 4 and sent[0].inventoryReceipt == 11 and sent[1].windowSerial == 4 and
		sent[1].inventoryReceipt == 12, "alternate command escaped its window receipt")
	record.receivedOpen = false
	record.open = false
	record.receiptSerial = 13
	windows.observe(raw.windows)
	_check(not other.ui.wanted and not other.alloy_inventory._disclosed(ASSOCIATE) and inventory.ui.wanted and
		inventory.objects.has(ITEM) and sent.size() == 2, "associate withdrawal closed or modified player inventory")
	# A delete and a new admission of the same ID can both precede the
	# next update. Withdrawal does not invent a new 13/1 receipt.
	record.receivedOpen = true
	record.open = true
	record.serial = 6
	record.receiptSerial = 14
	windows.observe(raw.windows)
	_check(other.ui.wanted and other.alloy_inventory._disclosed(ASSOCIATE), "associate failed to reopen")
	record.open = false
	record.ownerId = windows.INVALID
	record.source = "owner-retired"
	record.serial = 7
	windows.observe(raw.windows)
	_check(not other.ui.wanted and not other.alloy_inventory._disclosed(ASSOCIATE) and
		inventory.ui.wanted and sent.size() == 2, "withdrawn owner kept the alternate window open")
	windows.synchronize(4, 7, ACTOR, raw)
	_check(not other.ui.wanted and windows.handled.alternate == 14, "retired receipt reopened after reentry")
	record.open = true
	record.ownerId = ASSOCIATE
	record.source = "server13/1"
	record.serial = 8
	record.receiptSerial = 15
	windows.observe(raw.windows)
	_check(other.ui.wanted and other.alloy_inventory._disclosed(ASSOCIATE) and
		other.window_serial == 8 and sent.size() == 2, "fresh disclosure failed after retirement")
	windows.close()
	_check(inventory.objects.has(ITEM), "associate shutdown erased shared primary objects")

class TradeNotices:
	var lines: Array[Dictionary] = []
	func append_message(value: Dictionary) -> void:
		lines.append(value)

func _trade() -> void:
	var trade = preload("res://systems/native_barter.gd").new()
	trade.actor = ACTOR
	trade.epoch = 3
	trade.area = 7
	trade.state = {"open":true,"actorId":ACTOR,"partnerId":ASSOCIATE,"areaId":7,"serial":12,"ownLocked":false}
	var offer := _item(ITEM, "B", ACTOR)
	offer.inventoryLocation.addSerial = 4
	trade.objects[ITEM] = offer
	trade.own_rows[ITEM] = {"signature":"same","receipt":[3,5,12,4],"x":2,"y":1,"stack":4}
	var held: Dictionary = trade.payload(ITEM)
	_check(trade.can_remove(held), "missing disclosed trade item")
	trade.pending.lock = {}
	_check(not trade.can_remove(held), "pending lock allowed a return")
	trade.pending.clear()
	offer.inventoryAdmission += 1
	_check(not trade.can_remove(held), "disclosed item replaced before trade publication")
	trade.own_rows[ITEM].receipt[2] = offer.inventoryAdmission
	_check(not trade.can_remove(held) and trade.can_remove(trade.payload(ITEM)), "old press followed a reused trade id")
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	desktop.actor_id = ACTOR
	desktop.generation = 3
	desktop.area_id = 7
	desktop.objects[ACTOR] = {"id":ACTOR}
	desktop.request.connect(_capture)
	var notices := TradeNotices.new()
	trade.owner_ui = {"tables_ready":false,"desktop":desktop,"chat":notices}
	var count := sent.size()
	trade.remove_to(held, 2, 4)
	_check(sent.size() == count, "stale offer reached the command sender")
	var fresh: Dictionary = trade.payload(ITEM)
	trade.remove_to(fresh, 2, 4)
	trade.remove_to(fresh, 2, 4)
	_check(sent.size() == count + 1 and sent.back() == {"actorId":ACTOR,"areaId":7,"generation":3,
			"kind":"native-barter","operation":"remove","serial":12,"requestId":1,"targetId":ASSOCIATE,"itemId":ITEM,
			"x":2,"y":4,"sourceCell":{"channel":"B","ownerId":ACTOR,"x":2,"y":1,"stack":4,
			"inventoryAdmission":13,"addSerial":4}}, "lost offer identity or sent more than once")
	_check(offer.inventoryLocation.channel == "B", "trade return predicted server membership")
	var key := "item:" + str(ITEM)
	trade.command("lock", {"value":true})
	trade.receipts.lock = 5
	var rejection := {"kind":"native-action-result","action":"native-barter","operation":"remove",
			"nativeBarterSerial":12,"actorId":ACTOR,"requestId":1,"itemId":ITEM,"accepted":false}
	for change in [{"nativeBarterSerial":11},{"requestId":0},{"operation":"move"},{"actorId":ASSOCIATE},
			{"itemId":STOCK},{"accepted":true}]:
		trade.receive(rejection.merged(change, true))
	_check(trade.pending.has(key) and trade.pending.has("lock") and trade.receipts.has("lock")
			and notices.lines.is_empty(), "unrelated transport reply released a trade request")
	trade.receive(rejection)
	_check(not trade.pending.has(key) and trade.pending.has("lock") and trade.receipts.has("lock")
			and notices.lines.size() == 1, "return failure released an unrelated lock")
	trade.receive(rejection.merged({"operation":"lock","requestId":2,"itemId":null}, true))
	_check(trade.pending.is_empty() and trade.receipts.is_empty(), "matching lock failure left stale state")
	trade.remove_to(fresh, 2, 4)
	trade.receive(rejection)
	_check(trade.pending.has(key) and notices.lines.size() == 2, "late rejection released a newer return")
	# A queued CX offer must not adopt a replacement in the same backpack cell.
	trade.pending.clear()
	var bag := _item(ITEM, "R", ACTOR)
	var prior: Dictionary = inventory.objects
	inventory.objects = {ITEM:bag}
	trade.objects = inventory.objects
	ui.barter = trade
	var panel = inventory.alloy_inventory
	panel._published[ITEM] = [[3,5,12],bag.item.duplicate(true),ACTOR,"R",2,1,0,0,inventory._action_cell(ITEM)]
	var action := ["offer",ITEM,0,2,7,ASSOCIATE,"","",0,0,0,0,0,0,0,0,12,0]
	var before := sent.size()
	bag.inventoryAdmission += 1
	_check(panel._action(action).is_empty() and sent.size() == before, "offer followed a reused bag id")
	panel._published[ITEM][0][2] = bag.inventoryAdmission
	panel._published[ITEM][8] = inventory._action_cell(ITEM)
	bag.item.stackSize += 1
	_check(panel._action(action).is_empty() and sent.size() == before, "offer followed a changed stack")
	bag.item.stackSize -= 1
	_check(panel._action(action).is_empty() and sent.size() == before + 1 and sent.back().operation == "add"
			and sent.back().sourceCell == inventory._action_cell(ITEM) and sent.back().x == 2 and sent.back().y == 7,
			"CX offer lost its admitted stack or cell")
	ui.desktop = desktop
	desktop.rules.text = ui.text
	desktop.objects[ITEM] = bag
	var shortcut := ["quickbar",ITEM,0,25,0xff00ff,0,"","",0,0,0,0,0,0,0,0,-1,0]
	before = sent.size()
	_check(panel._action(shortcut).is_empty() and sent.size() == before, "shortcut used an absent bar")
	for i in 36: desktop.quick_bindings.append({"type":0})
	desktop.state.quickbar = desktop.quick_bindings.duplicate(true)
	desktop.state.quickbar[25] = {"type":1,"itemId":ITEM,"intParam":0xff00ff}
	_check(panel._action(shortcut).is_empty() and sent.size() == before, "shortcut used a newer header")
	desktop.quick_bindings = desktop.state.quickbar.duplicate(true)
	bag.inventoryAdmission += 1
	_check(panel._action(shortcut).is_empty() and sent.size() == before, "shortcut followed a reused item id")
	bag.inventoryAdmission -= 1
	_check(panel._action(shortcut).is_empty() and sent.size() == before + 1 and sent.back().kind == "native-quickbar-assign"
			and sent.back().index == 25 and sent.back().sourceCell == inventory._action_cell(ITEM)
			and sent.back().displayed == desktop.quick_bindings[25] and sent.back().displayedAdmission == bag.inventoryAdmission
			and sent.back().button.itemId == ITEM and sent.back().button.intParam == 0xff00ff, "lost CX shortcut or source")
	before = sent.size()
	bag.inventoryLocation = {"channel":"I","ownerId":ACTOR,"slot":2}
	panel._published[ITEM][8] = inventory._action_cell(ITEM)
	bag.inventoryLocation.slot = 4
	_check(panel._action(shortcut).is_empty() and sent.size() == before, "shortcut followed a changed equipment slot")
	bag.inventoryLocation = {"channel":"C","ownerId":BAG,"x":2,"y":1}
	inventory.inventories["C"] = {"receipt":20}
	panel._published[ITEM][8] = inventory._action_cell(ITEM)
	inventory.inventories.C.receipt += 1
	_check(panel._action(shortcut).is_empty() and sent.size() == before, "shortcut followed a reopened bag")
	var take := ["Move",ITEM,0,255,255,0,"","",0,0,0,0,0,0,0x7f000000,0,-1,0]
	_check(panel._action(take).is_empty() and sent.size() == before, "CX take followed a reopened bag")
	panel._published[ITEM][8] = inventory._action_cell(ITEM)
	_check(panel._action(take).is_empty() and sent.size() == before + 1 and sent.back().operation == "move"
			and sent.back().containerReceipt == 21 and sent.back().sourceCell == inventory._action_cell(ITEM)
			and sent.back().destinationId == 0x7f000000 and sent.back().x == 255 and sent.back().y == 255,
			"CX automatic take lost the opening or native auto cell")
	inventory.inventories.erase("C")
	ui.desktop = null
	panel._published.erase(ITEM)
	inventory.objects = prior
	ui.barter = null
	sent.resize(count)
	desktop.free()
	trade.free()

func _check_item_text() -> void:
	const Codec = preload("res://systems/native_data/native_text_encoding.gd")
	const Inputs = preload("res://tools/alloy/cx_inventory.gd")
	var previous := Codec.legacy_codepage
	var bytes := PackedByteArray([60, 99, 153, 129, 255, 62, 192, 60, 47, 99, 62])
	var literal: String = Codec.decode(bytes, 0, true).text
	for cp in [1250, 1251, 1252]:
		Codec.legacy_codepage = cp
		var localized: String = Codec.decode(bytes, 0, true, true).text
		var row := Inputs._item_text(ui.text, {"name":{"text":literal}, "field2b8":2, "field2c0":literal}, ACTOR)
		_check(row.get("name") == localized and row.get("field2b8") == 2 and
				Marshalls.base64_to_raw(row.nameBytes) == bytes and Marshalls.base64_to_raw(row.field2c0) == bytes,
				"CP%d lost literal inventory text or RGB bytes" % cp)
		ui.text.overrides[123] = localized
		row = Inputs._item_text(ui.text, {"name":{"strRef":123}}, ACTOR)
		ui.text.overrides.erase(123)
		_check(row.get("name") == localized and Marshalls.base64_to_raw(row.nameBytes) == bytes and
				row.get("field2c0") == "", "CP%d lost TLK name bytes or empty override" % cp)
	_check(Inputs._item_text(ui.text, {}, ACTOR).get("nameBytes") == "", "Empty item name gained bytes")
	Codec.legacy_codepage = previous

func _run() -> void:
	_bind()
	_check_item_text()
	var actor := {"id":ACTOR,"objectType":5,"nativeLifetime":7,"clientKnownLifetime":8}
	var item := _item(ITEM, "R", ACTOR)
	var raw := {"inventories":[["R",{"entries":[{"id":ITEM,"x":2,"y":1}]}]]}
	inventory.set_world(3, 7, ACTOR, [actor,item], raw)
	_items(raw, item)
	_container(raw)
	_merchant(raw, item)
	_trade()
	_associate(raw)
	inventory.close()
	_check(not inventory.ui.wanted and inventory.ui.blocked_store_generation == -1 and inventory.pending.is_empty(), "inventory shutdown retained state")
	ui.free()
	for failure in failures: push_error(failure)
	if failures.is_empty(): print("CX_INVENTORY_SCOPE_OK")
	quit(0 if failures.is_empty() else 1)
