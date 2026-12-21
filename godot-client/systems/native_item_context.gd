extends Node
# Native item-wheel presentation. Every selection revalidates its original
# repository or trade lifetime before dispatch; received items are never edited.
signal opened
signal ability_selected(binding: Dictionary)
const Radial=preload("res://systems/server_radial.gd")
const Rules=preload("res://systems/native_data/game_ui_rules.gd")
const Policy=preload("res://systems/native_data/item_radial.gd")
var inventory
var wheel
var alloy_menu
var _commands: Dictionary={}
var _admission: Array=[]
var _powers_only:=false
var policy:=Policy.new()
var rules:=Rules.new()
var spell_entries: Callable
var spell_menu: Callable
var selection: Dictionary={}
var inventory_subject: Dictionary={}
var trade
var lifetime: Array=[]
var history: Array=[]
var entries: Dictionary={}
var serial:=0
var trade_lock: Array=[]
var closed:=false
var quickbar_valid:=Callable()
var quickbar_clear:=Callable()
var quickbar_owned:=false
var quickbar_binding: Dictionary={}
var quickbar_texture: Texture2D
func configure(owner) -> void:
	inventory=owner; rules.text=owner.text_owner; policy.rules=rules
	if is_instance_valid(inventory.alloy_inventory):
		set_process(false)
		alloy_menu=preload("res://tools/alloy/cx_item_menu.gd").new()
		add_child(alloy_menu)
		alloy_menu.setup(self)
		return
	wheel=Radial.new(); add_child(wheel); wheel.shortcut_kind="item-radial-entry"; wheel.configure_art(inventory.frame_skin.art); wheel.request.connect(input); wheel.preview_provider=preview
	wheel.configure_text(inventory.frame_skin.fonts)
	var view=inventory.get("ui")
	if is_instance_valid(view): wheel.configure_count_font(view.get("item_count_font_options"),inventory.frame_skin.fonts)
func cancel() -> void:
	_commands.clear(); _admission.clear(); _powers_only=false
	if is_instance_valid(alloy_menu): alloy_menu.cancel()
	if is_instance_valid(wheel): wheel.reset()
	inventory_subject.clear()
	selection.clear(); lifetime.clear(); history.clear(); entries.clear(); trade=null; trade_lock.clear()
	quickbar_valid=Callable();quickbar_clear=Callable();quickbar_owned=false;quickbar_binding.clear();quickbar_texture=null
func item() -> Dictionary: return inventory.objects.get(int(selection.get("entryId",-1)),{}).get("item",{})
func _membership(id: int) -> Array:
	var source: Dictionary=inventory.objects.get(id,{})
	if source.get("objectType")!=6 or source.get("replicationRemoved",false) or not source.get("item") is Dictionary or source.get("inventoryLocationStatus")=="last-disclosed": return []
	var raw: Variant=source.get("inventoryLocation")
	var location: Dictionary=raw.duplicate() if raw is Dictionary else {}
	var channel: String=location.get("channel","")
	if quickbar_owned:
		# applyQuickbar can disclose an item before any repository reply.
		# Only the matching live shortcut can use that disclosure. A ground
		# update, withdrawal or a different owner cannot borrow it.
		if quickbar_binding.get("type")!=1 or (id!=quickbar_binding.get("itemId") and id!=quickbar_binding.get("secondaryItemId")): return []
		var shortcut_only: bool=raw==null and source.get("equipmentOwnerId")==null and source.get("inventoryLocationStatus")==null and source.get("areaId")==2130706432
		if not shortcut_only and source.get("equipmentOwnerId")!=inventory.controlled_id and not (channel in ["I","R"] and location.get("ownerId")==inventory.controlled_id): return []
	elif channel.is_empty(): return []
	if channel in ["I","R","C","M","A","B"]:
		if source.get("inventoryAdmission")==null: return []
		# A repeat disclosure can increment addSerial without withdrawing the item.
		location.erase("addSerial")
	return [source.get("inventoryAdmission"),source.get("nativeLifetime"),source.get("clientKnownLifetime"),
		source.get("equipmentOwnerId"),location,source.get("item"),inventory.pending.has(id)]
func _menu_admission(row: Dictionary) -> Array:
	if not is_instance_valid(inventory.alloy_inventory) or not inventory.alloy_inventory._current(): return []
	var subject:=_membership(int(row.itemId))
	if subject.is_empty(): return []
	var state: Array=[inventory.alloy_inventory.view,subject]
	if quickbar_owned:
		state.append(context(row))
		var second:=int(quickbar_binding.get("secondaryItemId",2130706432))
		if second not in [0,-1,2130706432]:
			var paired:=_membership(second)
			if paired.is_empty(): return []
			state.append(paired)
	elif is_instance_valid(trade):
		if not is_instance_valid(trade.view) or trade.view.view<0 or row.channel not in ["A","B"]: return []
		var location: Dictionary=inventory.objects[int(row.itemId)].inventoryLocation
		var owner: int=inventory.controlled_id if row.channel=="B" else int(trade.state.partnerId)
		if row.channel!=location.channel or location.get("ownerId")!=owner: return []
		state.append(trade.view.view)
		state.append(trade.can_remove(trade.payload(int(row.itemId))))
	if row.channel=="C": state.append(inventory.inventories.get("C",{}).get("receipt"))
	return state
func is_current() -> bool:
	if closed or _admission.is_empty() or not is_instance_valid(inventory) or inventory.closed: return false
	var row:=current_row()
	return not row.is_empty() and _admission==_menu_admission(row)
func item_title() -> String:
	return str(current_row().get("name",""))
func _open_alloy(row: Dictionary,point: Vector2,powers_only: bool=false) -> void:
	if row.is_empty(): cancel(); return
	_admission=_menu_admission(row).duplicate(true)
	if _admission.is_empty(): cancel(); return
	_powers_only=powers_only
	opened.emit()
	alloy_menu.open_at(point,int(row.itemId))
func _inventory_subject(row: Dictionary) -> Dictionary:
	# A repaint replaces every view ID. Only carry a menu across that change
	# when the item, its repository and the inputs to the action policy agree.
	var source: Dictionary=inventory.objects[int(row.itemId)]
	var actions:=context(row)
	if (int(actions.slots)&(128|256))==0: actions.erase("ring_filled")
	if row.channel!="C": actions.erase("container_owned")
	return {"cell":[row.get("slot"),row.get("x"),row.get("y")],"price":row.get("price"),
		"item":source.get("item"),"location":null if is_instance_valid(alloy_menu) else source.get("inventoryLocation"),
		"merchantAdmission":source.get("inventoryAdmission") if row.channel=="M" or
			(is_instance_valid(alloy_menu) and actions.store and row.channel in ["R","I"]) else null,
		"actorLifetime":inventory.objects.get(inventory.controlled_id,{}).get("clientKnownLifetime"),
		"lifetime":source.get("clientKnownLifetime"),"equipmentOwner":source.get("equipmentOwnerId"),
		"container":inventory.container_serial if row.channel=="C" else -1,"actions":actions}
func _inventory_row() -> Dictionary:
	if not selection.has("viewId"): return {}
	var id:=int(selection.entryId)
	var view:=int(inventory.view_serial)
	var row: Dictionary=inventory.valid_item(selection if selection.viewId==view else {"entryId":id,"viewId":view})
	if row.is_empty() or row.get("itemId")!=id: return {}
	if row.get("pending",false)!=inventory.pending.has(id): return {}
	if inventory_subject.is_empty(): return row
	if inventory.objects[id].get("clientKnownLifetime")!=inventory_subject.lifetime: return {}
	if inventory.objects.get(inventory.controlled_id,{}).get("clientKnownLifetime")!=inventory_subject.actorLifetime: return {}
	if row.channel=="C" and inventory.container_serial!=inventory_subject.container: return {}
	if selection.viewId!=view or selection.has("radialFlags") or is_instance_valid(alloy_menu):
		if _inventory_subject(row)!=inventory_subject: return {}
		# Keep the active request, submenu, and hover state. Commands must
		# still pass the inventory's strict view check at dispatch.
		selection.viewId=view
	return row
func current_row() -> Dictionary:
	if closed or selection.is_empty() or lifetime!=[inventory.generation,inventory.area_id,inventory.controlled_id]: return {}
	if quickbar_owned:
		if not quickbar_valid.is_valid() or not quickbar_valid.call():return {}
		var id:=int(selection.entryId);var object: Dictionary=inventory.objects.get(id,{});var source: Dictionary=object.get("item",{})
		if int(object.get("objectType",0))!=6 or object.get("replicationRemoved",false) or source.is_empty() or source!=selection.get("itemSnapshot") or object.get("equipmentOwnerId")!=selection.get("equipmentOwnerSnapshot"):return {}
		var received_location: Variant=object.get("inventoryLocation");var location: Dictionary=received_location if received_location is Dictionary else {};var base:=rules.row("baseitems",int(source.get("baseItem",-1)))
		return {"entryId":id,"itemId":id,"channel":str(location.get("channel","")),"equipped":object.get("equipmentOwnerId")==inventory.controlled_id,"name":inventory.text_owner.name(source.get("name"),id),"slotMask":Rules.number(Rules.cell(base,"EquipableSlots"),0),"stack":int(source.get("stackSize",source.get("field454",1)))}
	if is_instance_valid(trade):
		var id:=int(selection.entryId); var value: Dictionary=trade.all_rows.get(id,{})
		if not trade.active() or int(trade.state.serial)!=int(selection.serial) or value.get("signature")!=selection.get("signature"): return {}
		return value
	if inventory.store.get("generation",-1)!=selection.get("storeGeneration",-1): return {}
	return _inventory_row()
func open_inventory(id: int,point: Vector2,powers_only: bool=false,radial_flags: int=-1) -> void:
	cancel()
	selection={"entryId":id,"viewId":inventory.view_serial,"storeGeneration":inventory.store.get("generation",-1)}; lifetime=[inventory.generation,inventory.area_id,inventory.controlled_id]
	var row := current_row()
	if row.is_empty(): cancel(); return
	if radial_flags>=0:
		# InventoryNative.Radial already resolved ground (0), possessed (1)
		# or worn (3). Reject delayed events if the owner changed meanwhile.
		if not is_instance_valid(inventory.alloy_inventory) or not (
				row.channel=="C" and radial_flags in [0,1] or
				row.channel=="R" and radial_flags==1 or
				row.channel=="I" and radial_flags==3):
			cancel()
			return
		selection.radialFlags=radial_flags
	inventory_subject=_inventory_subject(row).duplicate(true)
	if is_instance_valid(alloy_menu):
		_open_alloy(row,point,powers_only)
		return
	wheel.set_drawer_context("item:powers" if powers_only else "item:%s" % str(row.get("channel", "")))
	inventory.ui.select_item(id); opened.emit(); wheel.open_at(point,id,Vector3.ZERO,false)
	history=[{"kind":"powers" if powers_only else "root"}]; refresh()
func open_quickbar(id: int,point: Vector2,valid: Callable,clear_slot: Callable,binding: Dictionary={},texture: Texture2D=null) -> void:
	if not valid.is_valid() or not valid.call():return
	cancel();quickbar_owned=true;quickbar_valid=valid;quickbar_clear=clear_slot;quickbar_binding=binding.duplicate(true);quickbar_texture=texture
	selection={"entryId":id,"itemSnapshot":inventory.objects.get(id,{}).get("item",{}).duplicate(true),"equipmentOwnerSnapshot":inventory.objects.get(id,{}).get("equipmentOwnerId")};lifetime=[inventory.generation,inventory.area_id,inventory.controlled_id]
	var row:=current_row()
	if row.is_empty():cancel();return
	if is_instance_valid(alloy_menu):
		_open_alloy(row,point)
		return
	wheel.set_drawer_context("quickbar:item")
	opened.emit();wheel.open_at(point,id,Vector3.ZERO,false);history=[{"kind":"root"}];refresh()
func open_trade(owner,id: int,point: Vector2) -> void:
	cancel()
	if not owner.active() or not owner.all_rows.has(id): return
	trade=owner; selection={"entryId":id,"serial":int(owner.state.serial),"signature":owner.all_rows[id].signature}; lifetime=[inventory.generation,inventory.area_id,inventory.controlled_id]
	if is_instance_valid(alloy_menu):
		_open_alloy(current_row(),point)
		return
	wheel.set_drawer_context("item:barter")
	opened.emit(); wheel.open_at(point,id,Vector3.ZERO,false); history=[{"kind":"root"}]; refresh()
func context(row: Dictionary) -> Dictionary:
	var source: Dictionary=inventory.objects.get(int(row.itemId),{}); var received_location: Variant=source.get("inventoryLocation");var location: Dictionary=received_location if received_location is Dictionary else {}; var base:=rules.row("baseitems",int(item().get("baseItem",-1)))
	var actor: Dictionary=inventory.objects.get(inventory.controlled_id,{})
	var learning:=false
	for cls in actor.get("replicated",{}).get("stats",{}).get("classes",[]):
		if Rules.number(Rules.cell(rules.row("classes",int(cls.id)),"LearnScroll"),0)!=0: learning=true
	var container_id:=int(inventory.containers.get("C",2130706432)); var container: Dictionary=inventory.objects.get(container_id,{})
	var container_owned: bool
	if selection.has("radialFlags"):
		container_owned=row.channel=="C" and selection.radialFlags==1
	else:
		var container_location: Variant=container.get("inventoryLocation")
		container_owned=container_location is Dictionary and container_location.get("ownerId")==inventory.controlled_id
	var first_ring:=128 if int(row.get("slotMask",0))&128 else 256; var filled:=false
	for equipped in inventory.inventories.get("I",{}).get("entries",[]):
		if int(equipped.get("slot",0))==first_ring: filled=true
	return {"channel":row.channel,"owned":location.get("ownerId")==inventory.controlled_id,"slots":int(row.get("slotMask",Rules.number(Rules.cell(base,"EquipableSlots"),0))),"stack":int(row.get("stack",1)),"store":inventory.store.get("open",false),"container":Rules.number(Rules.cell(base,"Container"),0)!=0,"container_open":container_id==int(row.itemId),"container_owned":container_owned,"learning":learning,"ring_filled":filled,"pending":row.get("pending",false)}
func _actions(row: Dictionary,page: Dictionary) -> Array:
	var values: Array=[]; var source:=item(); var ctx:=context(row)
	match str(page.kind):
		"root":
			if quickbar_owned:
				# Native9a59d0 bit0x10 replaces Drop with Clear and keeps the
				# same item powers/equipment builders and source item lifetime.
				var by_slot: Dictionary={0:policy.row(0,"IR_EXAMINE",549,"examine"),1:policy.row(1,"IR_CAST",557,"spells",1),4:policy.row(4,"IR_EMPTYQS",1389,"quickbar-clear")}
				var equipment: Array=[policy.row(6,"IR_UNEQUIP",550,"unequip")] if row.equipped else policy.equipment(source,ctx)
				for value in policy.powers(source,false,bool(ctx.learning))+equipment:by_slot[int(value.slot)]=value
				values=by_slot.values()
			elif is_instance_valid(trade):
				values=[policy.row(0,"IR_EXAMINE",549,"examine")]
				if trade.own_rows.has(int(row.itemId)):
					var value:=policy.row(2,"IR_PICKUP",555,"barter-remove"); value.label="Remove offer"; value.disabled=not trade.can_remove(trade.payload(int(row.itemId))); values.append(value)
				if is_instance_valid(wheel): trade_lock=[trade.state.get("ownLocked"),trade.pending.keys()]
			else: values=policy.root(source,ctx)
		"powers": values=policy.powers(source,false,bool(ctx.learning))
		"more": values=policy.page(source,int(page.start))
		"variants": values=policy.variants(source,int(page.index))
		"spells": values=spell_entries.call() if spell_entries.is_valid() else []
		"spell-menu": values=spell_menu.call(page.menu) if spell_menu.is_valid() else []
		"children": values=page.values
	if values.size()>8:
		var rest:=values.slice(7); values=values.slice(0,7)
		var more:=policy.row(7,"IR_USE",554,"children"); more.children=rest; values.append(more)
	for value in values:
		if value.has("menu"): value.action="spell-menu"
		if value.has("children"): value.action="children"
		if value.action=="use": value.binding={"type":1,"itemId":int(row.itemId),"intParam":int(value.payload),"spellId":int(value.get("spellId",-1))}; value.canDrag=true
		value.submenu=value.action in ["more","variants","spells","children","spell-menu"]
	return values
func _child(value: Dictionary) -> Dictionary:
	match value.action:
		"more": return {"kind":"more","start":int(value.payload)}
		"variants": return {"kind":"variants","index":int(value.index)}
		"spells": return {"kind":"spells"}
		"children": return {"kind":"children","values":value.children}
		"spell-menu": return {"kind":"spell-menu","menu":value.menu}
	return {}

# CX requests a single set of physical slots at a time. Only the backend
# callbacks live here. CX owns the tree, current selection and navigation.
func get_slots(parent_id: int) -> Array:
	if not is_current(): return []
	var page: Dictionary={"kind":"powers" if _powers_only else "root"}
	if parent_id!=0:
		var parent: Dictionary=_commands.get(parent_id,{})
		if not parent.get("submenu",false): return []
		page=_child(parent)
	var slots: Array=[]
	for value in _actions(current_row(),page):
		serial+=1
		_commands[serial]=value
		slots.append(inventory.alloy_inventory.ui.desktop.menu_slot(value,serial,true))
	return slots
func self_action(actor_id: int,key: String,param: int,spell: int,class_index: int,domain: int,meta: int,spontaneous: int,activate: int) -> int:
	if not is_current(): return 0
	return inventory.alloy_inventory.ui.desktop.self_action(actor_id,key,param,spell,class_index,domain,meta,spontaneous,activate)
func dispatch_leaf(id: int) -> bool:
	if not _commands.has(id): return false
	if not is_current(): cancel(); return false
	var value: Dictionary=_commands[id]
	if value.disabled or value.submenu: return false
	_dispatch(value)
	return true
func refresh() -> void:
	if not is_instance_valid(wheel): return
	var row:=current_row()
	if row.is_empty() or history.is_empty(): cancel(); return
	var values:=_actions(row,history[-1])
	entries.clear(); serial+=1
	for value in values:
		entries[int(value.slot)]=value
	wheel.receive({"kind":"action-menu","requestId":wheel.request_id,"menuId":serial,"depth":history.size()-1,"title":str(row.name),"entries":values})
	wheel.set_center("ir_use")
	var texture: Texture2D=inventory.ui.textures.get(int(row.entryId))
	if quickbar_owned:texture=quickbar_texture
	if is_instance_valid(trade) and trade.view.item_buttons.has(int(row.itemId)): texture=trade.view.item_buttons[int(row.itemId)].image.texture
	if texture!=null:
		inventory.frame_skin.art.bind(wheel.center_image,""); wheel.center_image.texture=texture; wheel.center_image.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	for slot in entries: wheel.bind_action_icon(int(slot),str(entries[slot].icon))
func can_shortcut(data: Dictionary) -> bool:
	return is_instance_valid(wheel) and data.get("kind","")=="item-radial-entry" and not current_row().is_empty() and wheel.can_shortcut(data) and entries.has(int(data.get("slot",-1))) and entries[int(data.slot)].has("binding")
func preview(slot: int,request_id: int,menu_id: int) -> Array:
	if not is_instance_valid(wheel) or request_id!=wheel.request_id or menu_id!=wheel.menu_id or not entries.has(slot) or current_row().is_empty(): return []
	var value: Dictionary=entries[slot]; var source:=item(); var ctx:=context(current_row()); var result: Array=[]
	match str(value.action):
		"powers": result=policy.powers(source,false,bool(ctx.learning))
		"more": result=policy.page(source,int(value.payload))
		"variants": result=policy.variants(source,int(value.index))
		"spells": result=spell_entries.call() if spell_entries.is_valid() else []
		"spell-menu": result=spell_menu.call(value.menu) if spell_menu.is_valid() else []
		"children": result=value.get("children",[])
	return result.slice(0,8)
func binding(data: Dictionary) -> Dictionary:
	return entries[int(data.slot)].binding.duplicate(true) if can_shortcut(data) else {}
func input(message: Dictionary) -> void:
	if closed or not is_instance_valid(wheel): return
	if message.kind=="radial-cancel":
		if int(message.get("requestId",wheel.request_id))==wheel.request_id: cancel()
		return
	if int(message.get("requestId",-1))!=wheel.request_id or int(message.get("menuId",-1))!=wheel.menu_id: return
	if current_row().is_empty(): cancel(); return
	if message.kind=="radial-back":
		if history.size()>1: history.pop_back(); refresh()
		else: cancel()
		return
	if message.kind!="radial-select" or not entries.has(int(message.get("slot",-1))): return
	var value: Dictionary=entries[int(message.slot)]
	if value.get("disabled",false): refresh(); return
	if value.submenu:
		history.append(_child(value)); refresh(); return
	_dispatch(value)
func _dispatch(value: Dictionary) -> void:
	if is_instance_valid(alloy_menu) and value.action=="activity":
		inventory.send_command({"kind":"native-activity","activityId":int(value.activityId),
			"targetId":int(selection.entryId) if int(value.activityId)==5 else 2130706432})
		cancel(); return
	match str(value.action):
		"quickbar-clear":
			if quickbar_clear.is_valid():quickbar_clear.call()
			cancel();return
		"power":
			# Spell-on-item submenu from the native desktop, with its active rules.
			ability_selected.emit(value.binding.merged({"itemTarget":int(selection.entryId)})); cancel(); return
		"use": ability_selected.emit(value.binding.duplicate(true)); cancel(); return
		"barter-remove":
			if is_instance_valid(trade): trade.remove_item(int(selection.entryId))
		"examine":
			if is_instance_valid(trade): trade.examine(int(selection.entryId))
			elif quickbar_owned:inventory.send_command({"kind":"examine","targetId":int(selection.entryId)})
			else: inventory.input_request({"kind":"inventory-action","viewId":selection.viewId,"entryId":selection.entryId,"operation":"examine"})
		"buy","sell": inventory.store_command({"viewId":selection.viewId,"entryId":selection.entryId,"operation":value.action})
		"split": inventory.stack_dialog.open_item(selection)
		_:
			if quickbar_owned and value.action in ["equip","unequip","learn"]:
				var quick_request:={"kind":"item-action","itemId":int(selection.entryId),"operation":value.action}
				if value.action=="equip":quick_request.slot=int(value.payload)
				inventory.send_command(quick_request)
				var second:=int(quickbar_binding.get("secondaryItemId",2130706432))
				if second!=2130706432 and (not is_instance_valid(alloy_menu) or second not in [0,-1]) and (value.action=="unequip" or value.action=="equip" and int(value.payload)==16):
					var paired:=quick_request.duplicate();paired.itemId=second
					if value.action=="equip":paired.slot=32
					inventory.send_command(paired)
				cancel();return
			var request:={"kind":"inventory-action","viewId":selection.get("viewId",-1),"entryId":selection.entryId,"operation":value.action}
			if value.action=="equip": request.slot=int(value.payload)
			inventory.input_request(request)
	cancel()
func _process(_delta: float) -> void:
	if closed or not is_instance_valid(wheel) or not wheel.active: return
	if current_row().is_empty(): cancel(); return
	if is_instance_valid(trade) and trade_lock!=[trade.state.get("ownLocked"),trade.pending.keys()]: refresh()
func active() -> bool:
	if is_instance_valid(alloy_menu): return alloy_menu.active
	return is_instance_valid(wheel) and wheel.active
func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(alloy_menu): return alloy_menu.blocks_pointer(point)
	return is_instance_valid(wheel) and wheel.blocks_pointer(point)
func snapshot() -> Dictionary: return {"native_only":true,"active":active(),"depth":history.size(),"entries":entries.size(),"warnings":policy.warnings.duplicate(),"full_item_parity":false}
func close() -> void:
	if closed: return
	closed=true; cancel(); inventory=null
