extends Node
## Replicated trade state and requests. CX owns the barter window and its contents.
const View = preload("res://tools/alloy/cx_barter.gd")
const Items = preload("res://systems/native_data/item_icon.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const INVALID:=2130706432

var owner_ui
var view
var objects: Dictionary={}
var state: Dictionary={"open":false}
var own_rows: Dictionary={}
var all_rows: Dictionary={}
var pending: Dictionary={}
var receipts: Dictionary={}
var epoch:=-1
var area:=-1
var actor:=-1
var signature:=""
var window_serial:=-1
# Keep request IDs distinct across retries and trade replacements.
var _request_serial:=0
var closed:=false
var stats:={"views":0,"commands":0,"stale_input":0,"rejected":0,"native_only":true}

func configure(ui,storage: String) -> void:
	owner_ui=ui
	view=View.new()
	ui.controls.add_child(view)
	view.setup(self,storage)

func active() -> bool:
	return not closed and bool(state.get("open",false)) and int(state.get("actorId",-1))==actor and int(state.get("areaId",-1))==area

func set_world(generation: int,area_id: int,actor_id: int,source: Dictionary,header: Dictionary) -> void:
	if closed: return
	var changed: bool=epoch!=generation or actor!=actor_id or area!=area_id
	if changed:
		_cancel_owned_drag(int(state.get("serial",-1)))
		state={"open":false}; pending.clear(); receipts.clear(); window_serial=-1; signature=""; view.examine_mode=false
		view.invalidate()
	epoch=generation; area=area_id; actor=actor_id; objects=source
	if int(header.get("serial",0))==int(state.get("serial",0)) and int(header.get("revision",0))<int(state.get("revision",0)): return
	var was_active:=active(); var old_serial:=int(state.get("serial",-1)); state=header.duplicate(true)
	var replaced:=int(state.get("serial",-1))!=old_serial
	var is_active:=active()
	if was_active and (replaced or not is_active):
		_cancel_owned_drag(old_serial)
	if replaced: pending.clear(); receipts.clear(); signature=""; view.examine_mode=false
	if not is_active:
		pending.clear(); receipts.clear(); own_rows.clear(); all_rows.clear()
		view.invalidate()
		if was_active and not changed and int(state.get("serial",-1))==old_serial: emit_command("window",{"value":false})
		window_serial=-1; return
	for key in receipts.keys():
		if int(state.get("revision",0))>=int(receipts[key]): pending.erase(key); receipts.erase(key)
	for key in pending.keys():
		if not str(key).begins_with("item:"): continue
		var item_id:=int(str(key).substr(5)); var current: Dictionary=objects.get(item_id,{})
		if Cache.digest(var_to_bytes([current.get("item"),current.get("inventoryLocation")]))!=str(pending[key].signature): pending.erase(key)
	refresh()

func refresh() -> void:
	if not active() or not owner_ui.tables_ready: return
	var sources: Array=[]; var own: Dictionary={}; var all: Dictionary={}
	var inventory=owner_ui.inventory
	for channel in ["B","A"]:
		for entry in inventory.inventories.get(channel,{}).get("entries",[]):
			var id:=int(entry.id); var object: Dictionary=objects.get(id,{})
			if object.get("replicationRemoved",false) or not object.get("item") is Dictionary: continue
			var location: Variant=object.get("inventoryLocation")
			if not location is Dictionary or location.get("channel")!=channel or object.get("inventoryLocationStatus")=="last-disclosed": continue
			var item: Dictionary=object.item
			var base:=Items.row(owner_ui.text.tables,"baseitems",int(item.get("baseItem",-1)))
			var row:={"entryId":id,"itemId":id,"channel":channel,"x":int(entry.x),"y":int(entry.y),
					"width":maxi(1,Items.number(base.get("InvSlotWidth"))),
					"height":maxi(1,Items.number(base.get("InvSlotHeight"))),
					"stack":int(item.get("stackSize",item.get("field454",1))),
					"name":owner_ui.text.resolve(item.get("name",{}),actor),"pending":pending.has("item:"+str(id)),
					"signature":Cache.digest(var_to_bytes([item,location])),
					"receipt":[object.get("nativeLifetime"),object.get("clientKnownLifetime"),
							object.get("inventoryAdmission"),location.get("addSerial")]}
			sources.append(row.receipt)
			sources.append([channel,entry,item,location])
			all[id]=row
			if channel=="B": own[id]=row
	var identities: Dictionary={}; var identity_signature: Array=[]
	for id in [actor,int(state.partnerId)]:
		identities[id]=owner_ui.desktop.rules.presentation_object(objects,id,owner_ui.desktop.state.get("players",[]))
		var replicated: Dictionary=identities[id].replicated
		identity_signature.append([replicated.get("name"),replicated.get("portraitRef"),replicated.get("portrait")])
	var scene_source:=[owner_ui.text.revision,objects.get(actor,{}).get("appearance",{}).get("gender",0),inventory.alloy_inventory.view]
	var next:=Cache.digest(var_to_bytes([epoch,actor,area,state,sources,pending,identity_signature,scene_source]))
	if signature==next: return
	signature=next; own_rows=own; all_rows=all; stats.views+=1
	view.observe(identities)

func _pending_key(operation: String, data: Dictionary) -> String:
	if operation in ["add","move","remove"]: return "item:"+str(int(data.get("itemId",-1)))
	return operation

func emit_command(operation: String,extra: Dictionary={}) -> void:
	var value:={"kind":"native-barter","operation":operation,"serial":int(state.get("serial",-1)),"targetId":int(state.get("partnerId",INVALID))}; value.merge(extra,true)
	if operation=="accept" and bool(value.get("value",false)) and state.has("offerLockRevision"):
		value.offerLockRevision=int(state.offerLockRevision)
	var key:=_pending_key(operation,value)
	if pending.has(key):
		_request_serial+=1
		pending[key].requestId=_request_serial
		pending[key].operation=operation
		value.requestId=_request_serial
	stats.commands+=1; owner_ui.desktop.command(value)
func command(operation: String,extra: Dictionary={}) -> void:
	if not active() or pending.has("close"): stats.stale_input+=1; return
	if operation=="accept" and (not bool(state.ownLocked) or not bool(state.otherLocked) or pending.has("lock") or pending.has("accept")): stats.stale_input+=1; refresh(); return
	if operation=="lock" and pending.has("lock"): stats.stale_input+=1; refresh(); return
	if operation not in ["accept","lock","close"]: return
	pending[operation]={}
	if operation=="close":
		_cancel_owned_drag(int(state.serial))
	signature=""; emit_command(operation,extra); refresh()
func payload(id: int) -> Dictionary:
	if not active() or bool(state.ownLocked) or pending.has("close") or not own_rows.has(id) or pending.has("item:"+str(id)): return {}
	return {"kind":"native-barter-item","dragOwner":get_instance_id(),"generation":epoch,"actorId":actor,"serial":int(state.serial),"itemId":id,
			"partnerId":int(state.partnerId),"receipt":own_rows[id].receipt.duplicate(),"signature":own_rows[id].signature}
func _owns_item_drag(data: Variant,serial: int) -> bool:
	return (data is Dictionary and data.get("kind")=="native-barter-item"
		and int(data.get("dragOwner",-1))==get_instance_id()
		and int(data.get("generation",-1))==epoch
		and int(data.get("actorId",-1))==actor
		and int(data.get("serial",-1))==serial)
func _cancel_owned_drag(serial: int) -> void:
	if not is_instance_valid(view) or not view.is_inside_tree(): return
	var viewport: Viewport=view.get_viewport()
	if _owns_item_drag(viewport.gui_get_drag_data(),serial):
		viewport.gui_cancel_drag()
func can_remove(data: Variant) -> bool:
	if not active() or bool(state.ownLocked) or pending.has("close") or pending.has("lock") or not _owns_item_drag(data,int(state.serial)): return false
	var id:=int(data.get("itemId",-1))
	if not own_rows.has(id) or pending.has("item:"+str(id)) or data.get("partnerId")!=state.partnerId: return false
	var source: Dictionary=objects.get(id,{})
	var cell: Variant=source.get("inventoryLocation")
	if not cell is Dictionary or cell.get("channel")!="B" or cell.get("ownerId")!=actor or source.get("replicationRemoved",false) \
			or source.get("inventoryLocationStatus")!="current": return false
	var receipt:=[source.get("nativeLifetime"),source.get("clientKnownLifetime"),source.get("inventoryAdmission"),cell.get("addSerial")]
	return data.get("receipt")==receipt and own_rows[id].receipt==receipt and data.get("signature")==own_rows[id].signature
func item_command(operation: String,id: int,x: int=255,y: int=255,source_cell: Dictionary={}) -> void:
	var object: Dictionary=objects.get(id,{})
	if object.is_empty() or pending.has("item:"+str(id)): return
	var command := {"itemId":id,"x":x,"y":y}
	if operation=="add":
		if source_cell.get("channel")!="R" or source_cell.get("ownerId")!=actor or source_cell.get("inventoryAdmission")==null: return
		command.sourceCell=source_cell
	elif operation in ["remove","move"]:
		if not own_rows.has(id): return
		var row: Dictionary=own_rows[id]
		command.sourceCell={"channel":"B","ownerId":actor,"x":row.x,"y":row.y,"stack":row.stack,
				"inventoryAdmission":row.receipt[2],"addSerial":row.receipt[3]}
	pending["item:"+str(id)]={"signature":Cache.digest(var_to_bytes([object.get("item"),object.get("inventoryLocation")]))}
	signature=""
	emit_command(operation,command)
	refresh()
func remove_to(data: Dictionary,x: int,y: int) -> void:
	if not can_remove(data): stats.stale_input+=1; return
	item_command("remove",int(data.itemId),x,y)
func remove_item(id: int) -> void:
	var data:=payload(id)
	if not data.is_empty(): remove_to(data,255,255)
func examine(id: int) -> void:
	if active() and all_rows.has(id): owner_ui.desktop.command({"kind":"examine","targetId":id})
func item_menu(id: int,point: Vector2) -> void:
	if active() and all_rows.has(id): owner_ui.desktop.barter_item_menu(id,point,own_rows.has(id) and not bool(state.ownLocked))
func receive(message: Dictionary) -> void:
	if closed: return
	if message.kind=="native-action-result" and message.get("action","")=="native-barter" and not message.get("accepted",false):
		var operation:=str(message.get("operation",""))
		if operation in ["add","move","remove","lock","accept","close"]:
			if not active() or int(message.get("nativeBarterSerial",-1))!=int(state.serial) or int(message.get("actorId",-1))!=actor: return
			var key:=_pending_key(operation,message)
			var request: Dictionary=pending.get(key,{})
			if request.get("operation")!=operation or int(message.get("requestId",-1))!=request.get("requestId"): return
			pending.erase(key)
			receipts.erase(key)
		stats.rejected+=1; signature=""
		var reason := str(message.get("text","Barter request was rejected."))
		owner_ui.chat.append_message({"system":true,"text":reason})
		refresh()
	elif message.kind=="barter-reject" and int(message.get("nativeBarterSerial",-1))==int(state.get("serial",-2)):
		if int(message.operation) in [5,6,13]: pending.erase("item:"+str(int(message.targetId)))
		if int(message.operation) in [7,9]: pending.erase("lock" if int(message.operation)==7 else "accept")
		signature=""; refresh()
	elif message.kind in ["barter-lock","barter-accept"] and active() and int(message.get("nativeBarterSerial",-1))==int(state.serial) and bool(message.initiator)==bool(state.initiator):
		var key: String="lock" if message.kind=="barter-lock" else "accept"; receipts[key]=int(message.get("nativeBarterRevision",0))
		if int(state.get("revision",0))>=int(receipts[key]): pending.erase(key); receipts.erase(key)
		signature=""; refresh()

func blocks_pointer(point: Vector2) -> bool:
	return view.blocks_pointer(point)

func snapshot() -> Dictionary:
	return {"ready":is_instance_valid(view) and view.view>=0,"failure":view._failure if is_instance_valid(view) else "",
			"active":active(),"own_items":own_rows.size(),"items":all_rows.size(),"pending":pending.size(),
			"stats":stats.duplicate(),"full_barter_acceptance":false}

func close() -> void:
	if closed: return
	closed=true
	_cancel_owned_drag(int(state.get("serial",-1)))
	if is_instance_valid(view):
		view.close()
		view.queue_free()
	objects={}; pending.clear(); receipts.clear(); all_rows.clear(); own_rows.clear()

func _exit_tree() -> void: close()
