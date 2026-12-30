extends Node
# Native presentation of raw server inventory state. Sending an item request
# never moves an item locally; snapshots/result packets remain authoritative.
signal request(message: Dictionary)
signal ability_requested(item_id: int)
const Inventory=preload("res://systems/server_inventory.gd")
const IconPlan=preload("res://systems/native_data/item_icon.gd")
const INVALID:=2130706432
var ui
var alloy_inventory
var store_skin
var examine_owner
var stack_dialog
var item_context
var item_tooltips
var text_owner
var objects: Dictionary={}
var inventories: Dictionary={}
var containers: Dictionary={}
var store: Dictionary={}
var generation:=-1
var area_id:=-1
var controlled_id:=-1
var display_owner_id:=-1
var window_role:="primary"
var window_serial:=0
var window_receipt:=0
var page:=0
var container_page:=0
var container_serial:=0
var view_serial:=0
var request_serial:=0
var pending: Dictionary={}
var _container_steps: Array[Dictionary] = []
var closed:=false
var notice_text:=""
var stats:={"commands":0,"rejected_results":0,"errors":[],"native_only":true}

func configure(parent: Control,_catalog,_cache_path: String,text,layout_storage: String="user://native-menu-layout.cfg",role: String="primary") -> void:
	window_role=role; text_owner=text
	ui=Inventory.new()
	ui.layout_storage=layout_storage
	alloy_inventory=preload("res://tools/alloy/cx_inventory.gd").new()
	add_child(alloy_inventory)
	alloy_inventory.setup(self, get_parent() if role=="primary" else get_parent().owner_ui)
	set_process(false)
	ui.presentation_status.connect(_alloy_visibility)
	if role=="alternate": return
	item_tooltips=preload("res://systems/native_item_tooltip.gd").new()
	add_child(item_tooltips)
	item_tooltips.configure()
	store_skin=preload("res://tools/alloy/cx_store.gd").new()
	parent.add_child(store_skin)
	store_skin.setup(self,get_parent())
	stack_dialog=preload("res://tools/alloy/cx_stack_popup.gd").new()
	stack_dialog.setup(self,get_parent())
	item_context=preload("res://systems/native_item_context.gd").new(); add_child(item_context); item_context.configure(self)

func _alloy_visibility(phase: StringName) -> void:
	alloy_inventory.observe_inventory()
	if window_role=="alternate": return
	if phase in [&"open",&"server-open"]:
		view_serial+=1
		_update_merchant()
	elif phase in [&"close",&"server-close"]:
		if store.get("open",false):
			ui.blocked_store_generation=int(store.generation)
			if phase==&"close": send_command({"kind":"native-store","operation":"close","storeGeneration":int(store.generation)})
		_container_steps.clear()
		item_context.cancel()
		stack_dialog.cancel()
		_update_merchant()

func displayed_owner() -> int:return controlled_id if display_owner_id<0 else display_owner_id
func set_displayed_owner(id: int,serial: int,receipt: int) -> void:
	window_serial=serial;window_receipt=receipt
	if display_owner_id==id:return
	display_owner_id=id
	alloy_inventory.observe_inventory()

func _reset_session() -> void:
	ui.reset()
	item_context.cancel()
	stack_dialog.cancel()
	pending.clear()
	_container_steps.clear()
	page=0
	container_page=0
	notice_text=""

func set_world(epoch: int,area: int,controlled: int,source: Array,raw: Dictionary) -> void:
	if generation!=epoch or area_id!=area or controlled_id!=controlled:
		_reset_session()
	generation=epoch; area_id=area; controlled_id=controlled; objects={}
	for object in source: objects[int(object.id)]=object
	update_inventory(raw)
func update_world(epoch: int,area: int,controlled: int,source: Array,removed: Array,raw: Dictionary) -> void:
	if generation!=epoch or area_id!=area: return
	if controlled_id!=controlled:
		_reset_session()
	controlled_id=controlled
	for id in removed: objects.erase(int(id))
	for object in source: objects[int(object.id)]=object
	update_inventory(raw)

func update_inventory(raw: Dictionary) -> void:
	var old_container:=int(containers.get("C",INVALID)); var old_inventories:=inventories; inventories={}; containers={}; store=raw.get("store",{}) if raw.get("store") is Dictionary else {}
	for row in raw.get("inventories",[]):
		var channel:=str(row[0])
		if window_role=="primary" and channel in ["I","R","C","M","A","B"]:inventories[channel]=row[1]
		elif window_role=="alternate" and channel in ["i","r","c"]:inventories[channel]=row[1]
	for row in raw.get("containers",[]):
		if str(row[0])==("C" if window_role=="primary" else "c"):containers["C"]=int(row[1])
	if window_role=="alternate":
		store={}
		alloy_inventory.observe_inventory()
		return
	var changed_container: bool=int(containers.get("C",INVALID))!=old_container or inventories.get("C",{}).get("receipt")!=old_inventories.get("C",{}).get("receipt")
	if changed_container:
		container_serial+=1
		_container_steps.clear()
	if int(containers.get("C",INVALID))!=old_container: container_page=0
	if not ui.wanted and ((store.get("open",false) and int(store.generation)>ui.blocked_store_generation) or (changed_container and int(containers.get("C",INVALID))!=INVALID)):
		ui.open()
	_update_merchant()
	alloy_inventory.observe_inventory()

func rules_ready() -> bool:
	return text_owner!=null and text_owner.tables.has("baseitems") and text_owner.tables.has("encumbrance")
func icon_tables_ready() -> bool:
	if not rules_ready(): return false
	for name in ["capart","parts_robe","cloakmodel","iprp_spells"]:
		if not text_owner.tables.has(name): return false
	return true
func store_price(item: Dictionary,buy: bool) -> int:
	if not store.get("open",false) or not item.has("cost"): return -1
	var cost:=int(item.cost)&4294967295
	var rate:=int(store.get("sellRate",0)) if buy else int(store.get("blackMarketRate",0) if item.get("field458",false) else store.get("buyRate",0))
	var value:=maxi(1,int(float(cost)*rate/100.0)) if cost!=0 else 0
	if not buy and int(store.get("maxBuyPrice",-1))!=-1: value=mini(value,int(store.maxBuyPrice))
	return value
func store_view() -> Dictionary:
	if not store.get("open",false): return {}
	var result:=store.duplicate(true); result.pageCount=int(inventories.get("M",{}).get("pageCount",1)); result.page=int(store.get("page",0)); result.labels=[]
	for index in 5: result.labels.append(text_owner.raw({"strRef":0xf85c+index}))
	return result
func store_command(message: Dictionary) -> void:
	if int(message.get("viewId",-1))!=view_serial or not store.get("open",false): return
	var operation:=str(message.operation); var value:={"kind":"native-store","operation":operation,"storeGeneration":int(store.generation)}
	if operation in ["buy","sell","identify"]:
		var row:=valid_item(message)
		if row.is_empty() or row.pending or pending.has(int(row.itemId)) or int(row.get("price",-1))<0: return
		if not (row.channel=="M" if operation=="buy" else row.channel in ["R","I"]): return
		if message.has("destination") or message.has("x") or message.has("y"):
			# Only CX's StoreCell can issue a positioned purchase.
			return
		value.itemId=int(row.itemId)
	elif operation=="page": value.page=int(message.page)
	elif operation=="panel": value.panel=int(message.panel)
	elif operation!="close": return
	send_command(value)
func gold_balance() -> int:
	var value: Variant=summary(objects.get(controlled_id,{})).gold
	return int(value) if value!=null else -1
func summary(actor: Dictionary) -> Dictionary:
	var combat: Dictionary=actor.get("playerState",{}).get("combat",{}); var state: Dictionary=actor.get("inventoryStats",{})
	var weight: Variant=state.get("field28c",combat.get("field978")); var abilities: Array=actor.get("playerState",{}).get("abilities",{}).get("current",[])
	var strength: Variant=state.get("field70",state.get("fields70",[null])[0] if not state.get("fields70",[]).is_empty() else (abilities[0] if not abilities.is_empty() else null))
	var capacity: Variant=IconPlan.row(text_owner.tables,"encumbrance",int(strength) if strength!=null else -1).get("Normal")
	return {"gold":combat.get("field898"),"weight":floorf(Vector3(float(weight)/10,0,0).x+0.5) if weight!=null else null,"capacity":int(Vector3(float(capacity)/10,0,0).x+0.5) if capacity!=null and str(capacity).is_valid_float() else null}
func _update_merchant() -> void:
	store_skin.observe_inventory()
	set_process(not pending.is_empty() or not _container_steps.is_empty())

func merchant_hover(id: int) -> void:
	if window_role=="primary" and store.get("open",false):
		store_skin.hover_item(id if id!=INVALID else -1)

func _process(_delta: float) -> void:
	if closed: return
	_settle_pending_items()
	set_process(not pending.is_empty() or not _container_steps.is_empty())

# A turn changes which repository the server publishes. Keep CX's ordered
# turns behind an outstanding deposit into this opening until its reply and
# source update. CX still chooses every turn, including wrap and refresh.
func _deposit_in_flight(receipt: int) -> bool:
	for action in pending.values():
		if action.get("deposit") == receipt: return true
	return false

func _settle_pending_items() -> void:
	for id in pending.keys():
		if pending[id].get("accepted", false) and _source_departed(id, pending[id].departing):
			pending.erase(id)
			continue
		if pending[id].operation == "split":
			var object: Dictionary = objects.get(id, {})
			var item: Dictionary = object.get("item", {})
			var stack_changed := int(item.get("stackSize", item.get("field454", 0))) != int(pending[id].previous_stack)
			if object.get("replicationRemoved", false) or stack_changed:
				pending.erase(id)
				continue
		if pending[id].operation=="equip-pickup":
			# A C delete and an R add need not arrive together.
			var location: Variant = objects.get(id, {}).get("inventoryLocation")
			if location is Dictionary and location.get("channel") == "R" and int(location.get("ownerId", -1)) == controlled_id:
				pending[id].operation="equip"; pending[id].at=Time.get_ticks_msec(); send_command({"kind":"item-action","itemId":id,"operation":"equip","slot":int(pending[id].slot)})
		if Time.get_ticks_msec()-int(pending[id].at)>6000:
			pending.erase(id); notice_text="The server has not confirmed that item action."

	if _container_steps.is_empty() or _deposit_in_flight(_container_steps[0].containerReceipt): return
	var turns := _container_steps
	_container_steps = []
	for turn in turns:
		if turn.targetId == active_container_id() and turn.containerReceipt == inventories.get("C", {}).get("receipt"):
			send_command(turn)

func _source_departed(id: int, source: Dictionary) -> bool:
	var item: Dictionary = objects.get(id, {})
	var where: Variant = item.get("inventoryLocation")
	if item.get("replicationRemoved", false) or not where is Dictionary: return true
	if where.get("channel") != source.channel or where.get("ownerId") != source.ownerId: return true
	if source.channel == "I": return where.get("slot") != source.slot
	if source.channel == "C" and inventories.get("C", {}).get("receipt") != source.receipt: return true
	return where.get("x") != source.x or where.get("y") != source.y


func cycle_backpack_tab(direction: int) -> void:
	if ui.wanted: alloy_inventory.cycle_backpack_tab(direction)

func active_container_id() -> int:
	return int(containers.get("C",INVALID)) if ui.wanted else INVALID

func activate_open_container(id: int) -> void:
	# Stock Inventory toggle while container mode is active uses the container
	# again through 0x1407c07c0, leaving the window change to the server.
	if closed or controlled_id<0 or id==INVALID or id!=active_container_id(): return
	send_command({"kind":"inventory-container","operation":"use","viewId":view_serial,"targetId":id})

func _action_cell(id: int) -> Dictionary:
	var object: Dictionary = objects.get(id, {})
	var raw: Variant = object.get("inventoryLocation")
	if not raw is Dictionary: return {}
	if raw.get("channel")=="M":
		var stock: Dictionary=object.get("item",{})
		if not stock.has("cost") or not object.has("inventoryAdmission"): return {}
		return {"channel":"M","x":raw.x,"y":raw.y,"inventoryAdmission":object.inventoryAdmission,
			"stack":int(stock.get("stackSize",stock.get("field454",1))),"cost":int(stock.cost)}
	if raw.get("channel") not in ["R","C","I"]: return {}
	var cell := {"channel":raw.channel, "ownerId":raw.get("ownerId", INVALID)}
	if raw.channel == "I": cell.slot = raw.get("slot", -1)
	else:
		cell.x = raw.get("x", -1)
		cell.y = raw.get("y", -1)
	var item: Dictionary = object.get("item", {})
	cell.stack = int(item.get("stackSize", item.get("field454", 1)))
	if object.has("inventoryAdmission"): cell.inventoryAdmission = object.inventoryAdmission
	if raw.channel == "C": cell.receipt = inventories.get("C", {}).get("receipt", -1)
	return cell

func current_bag_source(cell: Dictionary) -> bool:
	var owner := int(cell.get("ownerId", INVALID))
	var bag: Dictionary = objects.get(owner, {})
	var open: Dictionary = inventories.get("C", {})
	var location: Variant = bag.get("inventoryLocation")
	return owner != INVALID and owner == int(containers.get("C", INVALID)) \
			and cell.get("channel") == "C" and cell.get("receipt", -1) > 0 and cell.receipt == open.get("receipt") \
			and bag.get("objectType") == 6 and not bag.get("replicationRemoved", false) \
			and bag.get("inventoryLocationStatus") == "current" and location is Dictionary \
			and location.get("channel") in ["R", "I"] and location.get("ownerId") == controlled_id \
			and bag.get("inventoryAdmission", 0) > 0 and bag.inventoryAdmission == open.get("ownerAdmission")

func send_command(value: Dictionary) -> void:
	if value.kind == "inventory-container":
		if value.operation in ["close", "use"]:
			_container_steps.clear()
		elif value.operation in ["next", "previous"] and value.has("containerReceipt") \
				and (not _container_steps.is_empty() or _deposit_in_flight(value.containerReceipt)):
			_container_steps.append(value)
			set_process(true)
			return
	# Confirmation, radial commands and CX drops share the same pending item.
	# A positioned CX purchase already has its server coordinates from StoreCell.
	var transaction: bool = value.get("kind") == "native-store" and value.get("operation") in ["buy", "sell", "identify"]
	if transaction:
		if pending.has(int(value.itemId)): return
		if not store.get("open", false) or value.storeGeneration != store.generation: return
		value.sourceCell = _action_cell(int(value.itemId))
		if value.sourceCell.get("inventoryAdmission") == null: return
		if value.operation == "buy":
			if value.sourceCell.channel != "M": return
		elif value.operation == "sell" and value.sourceCell.channel == "C":
			if not current_bag_source(value.sourceCell): return
		elif value.sourceCell.channel not in ["R", "I"]: return
		if value.operation == "identify": value.identifyPrice = int(store.get("identifyPrice", -1))
	if window_role == "primary" and value.get("kind") in ["item-action", "item-use"]:
		var source := _action_cell(int(value.get("itemId", -1)))
		if not source.is_empty(): value.sourceCell = source
		if value.has("targetItemId"): value.targetCell = _action_cell(int(value.targetItemId))
		if value.has("destinationId") and int(value.destinationId) == int(containers.get("C", INVALID)) and int(value.destinationId) != INVALID:
			value.destinationReceipt = inventories.get("C", {}).get("receipt", -1)
			if value.destinationReceipt > 0 and value.get("operation") in ["move", "unequip"] and source.get("channel") in ["R", "I"]:
				var deposit_id := int(value.itemId)
				if pending.get(deposit_id, {}).has("request_id"): return
				if not pending.has(deposit_id):
					pending[deposit_id] = {"at":Time.get_ticks_msec(), "operation":value.operation}
				pending[deposit_id].deposit = value.destinationReceipt
	if window_role=="alternate":
		if value.get("kind","") not in ["inventory-open","inventory-close","inventory-page"]:stats["rejected_alternate_commands"]=int(stats.get("rejected_alternate_commands",0))+1;return
		value.merge({"inventoryRole":"alternate","ownerId":displayed_owner(),"windowSerial":window_serial,"inventoryReceipt":window_receipt},true)
	request_serial += 1
	value.requestId = request_serial
	if transaction:
		pending[int(value.itemId)] = {"at":Time.get_ticks_msec(), "operation":"store-" + str(value.operation), "request_id":request_serial}
	if value.kind == "item-action" and pending.has(int(value.itemId)):
		var action: Dictionary = pending[int(value.itemId)]
		action.request_id = request_serial
		var cell: Dictionary = value.get("sourceCell", {})
		# The server can accept a transfer before it publishes the changed
		# repository row. Keep the old source disabled until both arrive.
		if not cell.is_empty() and (action.operation == "drop" or
				action.operation in ["move", "unequip"] and (value.get("destinationId", controlled_id) != cell.ownerId or
				value.get("y", 255) != 255 and (value.y != cell.y or value.get("x", 255) != cell.x))):
			action.departing = cell
	if not pending.is_empty(): set_process(true)
	stats.commands += 1
	request.emit(value)
func _disclosed_item(id: int) -> Dictionary:
	var source: Dictionary=objects.get(id,{})
	var location: Variant=source.get("inventoryLocation")
	if source.get("replicationRemoved",false) or int(source.get("objectType",-1))!=6 or not source.get("item") is Dictionary or not location is Dictionary: return {}
	if source.get("inventoryLocationStatus")=="last-disclosed": return {}
	var channel:=str(location.get("channel",""))
	if channel=="M":
		if not store.get("open",false) or not source.has("inventoryAdmission"): return {}
	else:
		if channel not in ["R","I","C"] or channel=="R" and source.get("equipmentOwnerId")!=null: return {}
		var possessor:=active_container_id() if channel=="C" else controlled_id
		if possessor==INVALID or location.get("ownerId")!=possessor: return {}
	for cell in inventories.get(channel,{}).get("entries",[]):
		if int(cell.id)!=id: continue
		if channel=="I":
			if cell.get("slot")!=location.get("slot"): continue
		elif cell.get("x")!=location.get("x") or cell.get("y")!=location.get("y"): continue
		var item: Dictionary=source.item
		var base:=IconPlan.row(text_owner.tables,"baseitems",int(item.get("baseItem",-1)))
		if base.is_empty(): return {}
		return {"entryId":id,"itemId":id,"channel":channel,"slot":int(cell.get("slot",0)),
			"x":int(cell.get("x",0)),"y":int(cell.get("y",0)),
			"width":IconPlan.number(base.get("InvSlotWidth"))&255,"height":IconPlan.number(base.get("InvSlotHeight"))&255,
			"slotMask":IconPlan.number(base.get("EquipableSlots"))&4294967295,
			"stack":item.get("stackSize",item.get("field454",1)),
			"name":text_owner.resolve(item.get("name",{}),controlled_id),"pending":pending.has(id),
			"price":store_price(item,channel=="M")}
	return {}

func valid_item(message: Dictionary) -> Dictionary:
	var id:=int(message.get("entryId",-1))
	if closed or window_role!="primary" or not ui.wanted or int(message.get("viewId",-1))!=view_serial or displayed_owner()!=controlled_id: return {}
	return _disclosed_item(id)

func input_request(message: Dictionary) -> void:
	if closed or controlled_id<0 or window_role!="primary": return
	match str(message.kind):
		"inventory-action": item_action(message)
		"inventory-store": store_command(message)
func _show_notice(value: String) -> void:
	notice_text=value

func item_action(message: Dictionary) -> void:
	var row:=valid_item(message)
	if row.is_empty(): _show_notice("That inventory selection is stale."); return
	var id:=int(row.itemId); var operation:=str(message.get("operation","activate"))
	notice_text=""
	if operation=="power": ability_requested.emit(id); return
	if operation=="examine":
		var request_item := {"kind":"examine","targetId":id}
		if row.channel == "M":
			request_item.merchantAdmission = objects[id].inventoryAdmission
		else:
			# Keep the cell selected by CX through the local command queue.
			request_item.sourceCell = _action_cell(id)
			request_item.actorId = controlled_id
			request_item.actorLifetime = objects.get(controlled_id, {}).get("clientKnownLifetime")
		send_command(request_item)
		return
	if pending.has(id): return
	if operation=="open": _send_item_use(id); return
	if operation in ["split","learn"]:
		var parent_owned: bool=int(objects.get(int(containers.get("C",INVALID)),{}).get("inventoryLocation",{}).get("ownerId",-1))==controlled_id
		if row.channel not in ["R","I"] and not (operation=="split" and row.channel=="C" and parent_owned) or operation=="split" and (int(message.get("amount",0))<=0 or int(message.amount)>mini(65535,int(row.stack))): return
		pending[id]={"at":Time.get_ticks_msec(),"operation":operation,"previous_stack":int(row.stack)}
		var request:={"kind":"item-action","itemId":id,"operation":operation}
		if operation=="split": request.amount=int(message.amount)
		send_command(request); return
	if operation=="pickup" and row.channel=="C": operation="move"; message.destination="backpack"
	if operation=="activate":
		var base:=IconPlan.row(text_owner.tables,"baseitems",int(objects[id].item.baseItem))
		if row.channel=="C": operation="move"; message.destination="backpack"
		elif IconPlan.number(base.get("Container"))!=0: _send_item_use(id); return
		elif int(row.slotMask)!=0: operation="toggle"
		else: ability_requested.emit(id); return
	if operation not in ["equip","unequip","toggle","move","drop"]: return
	var value:={"kind":"item-action","itemId":id,"operation":operation}
	if operation=="equip":
		var slot:=int(message.get("slot",0))
		if slot<=0 or slot&(slot-1) or (int(row.slotMask)&slot)==0: _show_notice("That slot does not accept this item."); return
		value.slot=slot
		if row.channel=="C":
			pending[id]={"at":Time.get_ticks_msec(),"operation":"equip-pickup","slot":slot}; send_command({"kind":"item-action","itemId":id,"operation":"pickup"}); return
	if message.has("destination"):
		if str(message.destination) not in ["container","backpack"]: return
		value.destinationId=int(containers.get("C",INVALID)) if message.destination=="container" else controlled_id
		if value.destinationId==INVALID: return
	for field in ["x","y"]:
		if message.has(field): value[field]=int(message[field])
	if operation == "move" and row.channel == "C" and int(value.get("destinationId", controlled_id)) == controlled_id:
		var receipt := int(inventories.get("C", {}).get("receipt", -1))
		if receipt > 0: value.containerReceipt = receipt
	_queue_item_action(id, value)
func _send_item_use(id: int) -> void:
	var command := {"kind":"item-use","itemId":id}
	send_command(command)

func _queue_item_action(id: int, value: Dictionary) -> void:
	pending[id] = {"at":Time.get_ticks_msec(), "operation":value.operation}
	send_command(value)
func item_menu(id: int,point: Vector2,radial_flags: int=-1) -> void:
	item_context.open_inventory(id,point,false,radial_flags)
func blocks_pointer(point: Vector2) -> bool:
	var hit: bool=alloy_inventory.blocks_pointer(point)
	if hit or window_role=="alternate": return hit
	if store_skin.blocks_pointer(point): return true
	return stack_dialog.blocks_pointer(point) or item_context.blocks_pointer(point)
func receive(message: Dictionary) -> void:
	if message.kind=="inventory-ack" and message.get("operation","")=="learn":
		if not bool(message.get("alternate",false)):
			if pending.get(int(message.itemId),{}).get("operation","")=="learn": pending.erase(int(message.itemId))
			stats.learn_acks=int(stats.get("learn_acks",0))+1
		return
	if message.kind=="examine" and message.get("type","")=="item":
		var id:=int(message.get("targetId",-1))
		if pending.get(id,{}).get("operation","")=="store-identify": pending.erase(id)
	if message.kind=="store-transaction":
		# The server only supplies an item ID and the new store balance.
		var id := int(message.itemId)
		if str(pending.get(id, {}).get("operation", "")).begins_with("store-"):
			pending.erase(id)
		return
	if message.kind=="store-close" or message.kind=="native-action-result" and message.get("action","")=="native-store" and not message.get("accepted",false):
		for id in pending.keys():
			var action: Dictionary = pending[id]
			if not str(action.operation).begins_with("store-"): continue
			if message.kind == "native-action-result":
				if message.get("requestId") != action.get("request_id") or message.get("itemId", id) != id: continue
			pending.erase(id)
		return
	if message.kind=="inventory-result" and not bool(message.get("alternate",false)):
		var id := int(message.itemId)
		var action: Dictionary = pending.get(id, {})
		var operation := str(message.get("operation", ""))
		var expected := str(action.get("operation", ""))
		if expected == "equip-pickup": expected = "pickup"
		if not expected.is_empty() and not operation.is_empty() and expected != operation \
				and not (expected == "toggle" and operation in ["equip", "unequip"]): return
		if bool(message.success):
			if action.get("operation") == "equip-pickup": return
			if action.has("departing") and not _source_departed(id, action.departing):
				action.accepted = true
				return
		pending.erase(id)
		if not bool(message.success): stats.rejected_results+=1; notice_text="The server rejected that item action."
	elif message.kind=="inventory-command-result" and not bool(message.accepted):
		# A rejected selection or panel request cannot acknowledge other
		# in-flight transfers. Request IDs also separate retries of one item.
		var rejected := int(message.get("requestId", -1))
		for id in pending.keys():
			if rejected >= 0 and int(pending[id].get("request_id", -1)) == rejected:
				pending.erase(id)
				break
		notice_text = str(message.get("reason", "Inventory request was rejected."))
		stats.rejected_results += 1
func snapshot() -> Dictionary:
	var current:=stats.duplicate(true)
	current.merge({"owner":displayed_owner(), "role":window_role, "wanted":ui.wanted,
		"serial":window_serial, "receipt":window_receipt, "view":alloy_inventory.view,
		"open":alloy_inventory.opened, "pending":pending.size(), "notice":notice_text, "scope":"CX inventory"})
	return current

func close() -> void:
	if closed: return
	if is_instance_valid(alloy_inventory): alloy_inventory.close()
	closed=true
	for service in [item_tooltips,item_context,stack_dialog,store_skin]:
		if is_instance_valid(service): service.close()
	ui.reset()
	if window_role=="alternate": objects={}
	else: objects.clear()
	_container_steps.clear()
	inventories.clear(); containers.clear(); pending.clear()
func _exit_tree() -> void: close()
