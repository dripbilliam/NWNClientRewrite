extends Node
const Assets=preload("res://systems/native_data/asset_service.gd")
const Layout=preload("res://systems/native_data/barter_layout.gd")
const View=preload("res://systems/native_barter_view.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const SceneHost=preload("res://systems/native_item_icon_panel_host.gd")
const INVALID:=2130706432
var alloy := false
var owner_ui
var view
var assets
var jobs: Dictionary={}
var models: Dictionary={}
var gui: Dictionary={}
var definition: Dictionary={}
var objects: Dictionary={}
var state: Dictionary={"open":false}
var own_rows: Dictionary={}
var all_rows: Dictionary={}
var pending: Dictionary={}
var receipts: Dictionary={}
var icon_bindings: Dictionary={}
var epoch:=-1
var area:=-1
var actor:=-1
var signature:=""
var window_serial:=-1
var closed:=false
var layout_ready:=false
var failure:=""
var art_pending:=false
var art_error:=""
var last_art_cohort: Dictionary={}
var icon_targets: Dictionary={}
var icon_failures: Dictionary={}
var scene_host
var stats:={"views":0,"commands":0,"stale_input":0,"rejected":0,"native_only":true}
func scene_icons_enabled() -> bool:
	return owner_ui!=null and is_instance_valid(owner_ui.inventory) and owner_ui.inventory.get("retained_item_icons")==true
func configure(ui,catalog,cache_path: String,storage: String) -> void:
	owner_ui=ui
	alloy=ui.get("alloy_party")==true
	ui.inventory.ui.barter_owner=self
	if alloy:
		view=preload("res://tools/alloy/cx_barter.gd").new()
		ui.controls.add_child(view)
		view.setup(self,storage)
		layout_ready=true
		set_process(false)
		return
	view=View.new(); ui.controls.add_child(view); view.setup(self,storage)
	ui.inventory.gold.barter_context=context
	if scene_icons_enabled(): ui.inventory.icons.prepared.connect(scene_icon_ready)
	else: ui.inventory.icons.completed.connect(icon_ready)
	assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	var gui_id: int=assets.request("ingame_barter",2047,"gff")
	if gui_id<0:fail_layout("Original barter GUI: "+str(assets.failure));return
	jobs[gui_id]="gui"
func fail_layout(reason: String) -> void:
	failure=reason
	if active():view.wanted=true;view.admit_failure(reason)
func _process(_delta: float) -> void:
	if closed or not art_pending:set_process(false);return
	var cohort: Dictionary=art_snapshot();last_art_cohort=cohort
	if cohort.ready:
		art_pending=false;art_error="";set_process(false);view.admit_ready()
	elif not cohort.failures.is_empty():
		art_pending=false;art_error=str(cohort.failures[0]);set_process(false);view.admit_failure(art_error)
func cancel_art_admission() -> void:
	if alloy:
		view.invalidate()
		return
	art_pending=false;art_error="";last_art_cohort={};icon_targets.clear();icon_failures.clear();set_process(false)
	if is_instance_valid(scene_host): scene_host.clear()
func request_art_admission() -> void:
	if not active() or not layout_ready:return
	art_pending=true;art_error=""
	var cohort: Dictionary=art_snapshot();last_art_cohort=cohort
	if cohort.ready:
		art_pending=false;view.admit_ready();set_process(false)
	elif not cohort.failures.is_empty():
		art_pending=false;art_error=str(cohort.failures[0]);view.admit_failure(art_error);set_process(false)
	else:set_process(true)
func art_snapshot() -> Dictionary:
	var result:={"ready":false,"pending":[],"failures":[],"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0}
	if not failure.is_empty():result.failures.append(failure)
	if not layout_ready or not is_instance_valid(view.stage):
		if result.failures.is_empty():result.pending.append("Original barter layout")
		return result
	var stage: Control=view.stage
	var frame=view.frame
	for picture in stage.find_children("*","TextureRect",true,false):
		var key:=str(picture.get_meta("native_gui_art_key",""))
		if key.is_empty():continue
		result.images_expected+=1
		if picture.texture!=null and frame.art.textures.get(key)==picture.texture:result.images_ready+=1
		elif frame.art.failed.has(key):result.failures.append("Barter artwork "+key+": "+str(frame.art.failed[key]))
		else:result.pending.append("image:"+key)
	for button in stage.find_children("*","Button",true,false):
		var data: Dictionary=frame.button_geometry.get(button.get_instance_id(),{})
		if data.is_empty():continue
		for pair in data.styles.values():
			var key: String=frame.art.models.model_key(str(data.resource),str(pair[1]),data.overrides)
			result.images_expected+=1
			if pair[0].texture!=null and frame.art.textures.get(key)==pair[0].texture:result.images_ready+=1
			elif frame.art.failed.has(key):result.failures.append("Barter button "+key+": "+str(frame.art.failed[key]))
			else:result.pending.append("image:"+key)
	for control in stage.find_children("*","Control",true,false):
		var font: String=str(control.get_meta("native_font_resource",""))
		if font.is_empty():continue
		result.fonts_expected+=1
		if str(control.get_meta("native_font_applied",""))==font:result.fonts_ready+=1
		elif frame.fonts.failed.has(font):result.failures.append("Barter font "+font+": "+str(frame.fonts.failed[font]))
		else:result.pending.append("font:"+font)
	var icons=owner_ui.inventory.icons
	var shared=icons.catalog.ui_asset_owner() if not scene_icons_enabled() else null
	for id in all_rows:
		if not view.item_buttons.has(id):result.pending.append("barter-item:"+str(id));continue
		if icon_failures.has(id):result.failures.append("Barter item "+str(id)+": "+str(icon_failures[id]));continue
		if not icon_targets.has(id):result.failures.append("Barter item "+str(id)+": original icon key is unavailable");continue
		var key: String=str(icon_targets[id]);var resident: Dictionary=shared.lookup("item",key) if shared!=null else {}
		result.images_expected+=1
		if icons.failed.has(key):result.failures.append("Barter item "+str(id)+": "+str(icons.failed[key]))
		elif scene_icons_enabled():
			if is_instance_valid(scene_host) and scene_host.binding_ready(str(id)) and scene_host.slots.get(str(id),{}).get("key","")==key: result.images_ready+=1
			else: result.pending.append("item-scene:"+key)
		elif not resident.is_empty() and icons.textures.get(key)==resident.texture and view.item_buttons[id].image.texture==resident.texture:result.images_ready+=1
		else:result.pending.append("item-icon:"+key)
	result.ready=result.failures.is_empty() and result.pending.is_empty()
	return result
func collect(root: Dictionary) -> void:
	for child in root.get("Obj_ChildList",[]):
		if child.has("Obj_ResRef"): models[str(child.Obj_ResRef).to_lower()]={}
		collect(child)
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var key:=str(jobs[id]); jobs.erase(id)
	if not str(result.get("error","")).is_empty():fail_layout(str(result.error));return
	if key=="gui":
		if str(result.value.get("type",""))!="GUI ":fail_layout("Invalid original barter GUI");return
		gui=result.value.root; models[str(gui.Obj_ResRef).to_lower()]={}; collect(gui)
		for resource in models:
			var model_id: int=assets.request(resource,2002,"mdl-original")
			if model_id<0:fail_layout("Original barter model "+resource+": "+str(assets.failure));return
			jobs[model_id]=resource
	else: models[key]=result.value
	if not jobs.is_empty() or not failure.is_empty(): return
	definition=Layout.parse(gui,models)
	if not str(definition.error).is_empty():fail_layout(str(definition.error));return
	view.build(definition,models)
	if scene_icons_enabled(): configure_scene_host()
	layout_ready=true; signature=""; refresh()

func configure_scene_host() -> void:
	if is_instance_valid(scene_host): return
	scene_host=SceneHost.new(); scene_host.name="BarterItemIconScene"; view.stage.add_child(scene_host)
	scene_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not scene_host.configure(owner_ui.inventory.icons.pool): failure=str(scene_host.failure); return
	view.resized.connect(func(): scene_host.resize_panel(view.size))
	scene_host.presented.connect(func(_revision): request_art_admission())
	scene_host.resize_panel(view.size)

func scene_icon_anchor(button) -> Vector2:
	var local: Vector2=button.native_icon_center if button.native_icon_center!=null else button.size*0.5
	return scene_host.get_global_transform().affine_inverse()*(button.get_global_transform()*local)

func bind_scene_icon(id: int,key: String,bundle: Dictionary) -> bool:
	if not is_instance_valid(scene_host) or not view.item_buttons.has(id): return false
	var button=view.item_buttons[id]
	button.image.texture=null; button.caption.hide(); button.count.z_index=1
	if scene_host.bind_slot(str(id),key,bundle,scene_icon_anchor(button)): return true
	icon_failures[id]=str(scene_host.failure); return false
func active() -> bool:
	return not closed and bool(state.get("open",false)) and int(state.get("actorId",-1))==actor and int(state.get("areaId",-1))==area
func context() -> Dictionary:
	return {"open":true,"serial":int(state.serial),"targetId":int(state.partnerId),"locked":bool(state.ownLocked)} if active() else {}
func set_world(generation: int,area_id: int,actor_id: int,source: Dictionary,header: Dictionary) -> void:
	if closed: return
	var changed: bool=epoch!=generation or actor!=actor_id or area!=area_id
	if changed:
		_cancel_owned_drag(int(state.get("serial",-1)))
		state={"open":false}; pending.clear(); receipts.clear(); window_serial=-1; signature=""; view.examine_mode=false;cancel_art_admission()
	epoch=generation; area=area_id; actor=actor_id; objects=source
	if int(header.get("serial",0))==int(state.get("serial",0)) and int(header.get("revision",0))<int(state.get("revision",0)): return
	var was_active:=active(); var old_serial:=int(state.get("serial",-1)); state=header.duplicate(true)
	var replaced:=int(state.get("serial",-1))!=old_serial
	var is_active:=active()
	if was_active and (replaced or not is_active):
		_cancel_owned_drag(old_serial)
	if replaced: pending.clear(); receipts.clear(); signature=""; view.examine_mode=false
	if not is_active:
		pending.clear(); receipts.clear(); own_rows.clear(); all_rows.clear(); view.wanted=false; view.hide();cancel_art_admission()
		if was_active and not changed and int(state.get("serial",-1))==old_serial: emit_command("window",{"value":false})
		window_serial=-1; return
	if not failure.is_empty():view.wanted=true;view.admit_failure(failure);return
	for key in receipts.keys():
		if int(state.get("revision",0))>=int(receipts[key]): pending.erase(key); receipts.erase(key)
	for key in pending.keys():
		if not str(key).begins_with("item:"): continue
		var item_id:=int(str(key).substr(5)); var current: Dictionary=objects.get(item_id,{})
		if Cache.digest(var_to_bytes([current.get("item"),current.get("inventoryLocation")]))!=str(pending[key].signature): pending.erase(key)
	refresh()
func refresh() -> void:
	if closed or not layout_ready or not active() or not owner_ui.tables_ready: return
	var rows: Array=[]; var sources: Array=[]; var own: Dictionary={}; var all: Dictionary={}
	var inventory=owner_ui.inventory
	for channel in ["B","A"]:
		for entry in inventory.inventories.get(channel,{}).get("entries",[]):
			var id:=int(entry.id); var object: Dictionary=objects.get(id,{})
			if object.get("replicationRemoved",false) or not object.get("item") is Dictionary: continue
			if alloy:
				var location: Variant=object.get("inventoryLocation")
				if not location is Dictionary or location.get("channel")!=channel or object.get("inventoryLocationStatus")=="last-disclosed": continue
			var item: Dictionary=object.item; var base: Dictionary=inventory.IconPlan.row(owner_ui.text.tables,"baseitems",int(item.get("baseItem",-1)))
			var row:={"entryId":id,"itemId":id,"channel":channel,"x":int(entry.x),"y":int(entry.y),"width":maxi(1,int(inventory.IconPlan.number(base.get("InvSlotWidth")))) ,"height":maxi(1,int(inventory.IconPlan.number(base.get("InvSlotHeight")))),"stack":int(item.get("stackSize",item.get("field454",1))),"name":owner_ui.text.resolve(item.get("name",{}),actor),"pending":pending.has("item:"+str(id))}
			var fingerprint:=Cache.digest(var_to_bytes([item,object.get("inventoryLocation")]))
			if not alloy: row.tooltip=preload("res://systems/native_data/item_tooltip.gd").project(item,owner_ui.text,actor)
			row.signature=fingerprint
			if alloy:
				row.receipt=[object.get("nativeLifetime"),object.get("clientKnownLifetime"),object.get("inventoryAdmission"),object.inventoryLocation.get("addSerial")]
				sources.append(row.receipt)
			rows.append(row); sources.append([channel,entry,item,object.get("inventoryLocation")]); all[id]=row
			if channel=="B": own[id]=row
	var identities: Dictionary={}; var identity_signature: Array=[]
	for id in [actor,int(state.partnerId)]:
		identities[id]=owner_ui.desktop.rules.presentation_object(objects,id,owner_ui.desktop.state.get("players",[]))
		var replicated: Dictionary=identities[id].replicated
		identity_signature.append([replicated.get("name"),replicated.get("portraitRef"),replicated.get("portrait")])
	var scene_source: Variant=null
	if alloy:
		scene_source=[owner_ui.text.revision,objects.get(actor,{}).get("appearance",{}).get("gender",0),inventory.alloy_inventory.view]
	elif scene_icons_enabled():
		scene_source=[inventory.icons.binding_scope(),inventory.icons.catalog.source_store.get_instance_id()]
	var next:=Cache.digest(var_to_bytes([epoch,actor,area,state,sources,pending,identity_signature,scene_source]))
	if signature==next: return
	signature=next; own_rows=own; all_rows=all; stats.views+=1
	if alloy:
		view.observe(identities)
		return
	view.render(state,rows,pending)
	if is_instance_valid(scene_host): scene_host.clear(); scene_host.resize_panel(view.size)
	view.heading.text=owner_ui.text.resolve({"strRef":0x1ab4},int(state.partnerId),{"nativeB8":1,"context":identities[int(state.partnerId)]})
	for pair in [["playerportrait",actor],["barratorportrait",int(state.partnerId)]]:
		var resource: String=view.frame.art.portrait_resource(owner_ui.desktop.rules.portrait(identities[int(pair[1])],3))
		view.frame.art.bind(view.portraits[pair[0]],str(definition.entries[pair[0]].resource),"texture",true,"",false,{"gui_replace01":resource} if not resource.is_empty() else {})
	icon_bindings.clear();icon_targets.clear();icon_failures.clear()
	for row in rows:
		var key: String=inventory.icons.request(objects[int(row.itemId)].item,owner_ui.text.tables,int(objects.get(actor,{}).get("appearance",{}).get("gender",0)))
		if key.is_empty():icon_failures[int(row.itemId)]=str(inventory.icons.last_request_error);continue
		icon_targets[int(row.itemId)]=key
		if not icon_bindings.has(key): icon_bindings[key]=[]
		icon_bindings[key].append(int(row.itemId))
		if scene_icons_enabled():
			if inventory.icons.bundles.has(key): bind_scene_icon(int(row.itemId),key,inventory.icons.bundles[key])
		elif inventory.icons.textures.has(key): view.item_buttons[int(row.itemId)].set_icon(inventory.icons.textures[key])
	request_art_admission()
	if window_serial!=int(state.serial):
		window_serial=int(state.serial); view.move_to_front(); emit_command("window",{"value":true})
func icon_ready(key: String,texture: Texture2D,error: String) -> void:
	if closed or not active() or not icon_bindings.has(key): return
	if not error.is_empty(): view.notice.text=error; return
	for id in icon_bindings[key]:
		if view.item_buttons.has(id): view.item_buttons[id].set_icon(texture)
func scene_icon_ready(key: String,bundle: Dictionary,error: String) -> void:
	if closed or not active() or not icon_bindings.has(key): return
	if not error.is_empty(): view.notice.text=error; return
	for id in icon_bindings[key]: bind_scene_icon(int(id),key,bundle)
	request_art_admission()
func emit_command(operation: String,extra: Dictionary={}) -> void:
	var value:={"kind":"native-barter","operation":operation,"serial":int(state.get("serial",-1)),"targetId":int(state.get("partnerId",INVALID))}; value.merge(extra,true)
	if operation=="accept" and bool(value.get("value",false)) and state.has("offerLockRevision"):
		value.offerLockRevision=int(state.offerLockRevision)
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
	return {"kind":"native-barter-item","dragOwner":get_instance_id(),"generation":epoch,"actorId":actor,"serial":int(state.serial),"itemId":id,"signature":own_rows[id].signature}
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
	return own_rows.has(id) and str(data.get("signature",""))==str(own_rows[id].signature) and not pending.has("item:"+str(id))
func drop_input_ready(data: Variant) -> bool:
	return data is Dictionary and active() and not bool(state.ownLocked) and not pending.has("close") and not pending.has("lock")

func drop_item(data: Variant) -> Dictionary:
	if not drop_input_ready(data): return {}
	if data.get("kind","")=="native-inventory-item":
		var row: Dictionary=owner_ui.inventory.valid_item(data)
		return row if row.get("channel","")=="R" else {}
	return own_rows[int(data.itemId)] if can_remove(data) else {}

func can_drop(data: Variant,cell: Vector2i) -> bool:
	if alloy: return false
	if not Rect2i(0,0,3,10).has_point(cell): return false
	if data is Dictionary and data.get("kind","")=="native-inventory-gold":
		return drop_input_ready(data) and owner_ui.inventory.gold.valid(data)
	var row:=drop_item(data)
	return not row.is_empty() and cell.x+int(row.width)<=3 and cell.y+int(row.height)<=10
func drop(data: Dictionary,cell: Vector2i) -> void:
	if not can_drop(data,cell): stats.stale_input+=1; return
	if data.get("kind","")=="native-inventory-gold": owner_ui.inventory.gold.drop_barter(data,int(state.partnerId),cell.x,cell.y,int(state.serial)); return
	var id:=int(data.itemId) if data.get("kind","")=="native-barter-item" else int(owner_ui.inventory.views[int(data.entryId)].row.itemId)
	item_command("move" if data.get("kind","")=="native-barter-item" else "add",id,cell.x,cell.y)
func item_command(operation: String,id: int,x: int=255,y: int=255) -> void:
	var object: Dictionary=objects.get(id,{})
	if object.is_empty() or pending.has("item:"+str(id)): return
	var command := {"itemId":id,"x":x,"y":y}
	if operation=="add" and owner_ui.alloy_party: command.sourceCell=owner_ui.inventory._action_cell(id)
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
		pending.clear(); receipts.clear(); stats.rejected+=1; signature=""
		var reason := str(message.get("text","Barter request was rejected."))
		if alloy: owner_ui.chat.append_message({"system":true,"text":reason})
		else: view.notice.text=reason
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
	if alloy: return view.blocks_pointer(point)
	return view.visible and view.get_global_rect().has_point(point)
func snapshot() -> Dictionary: return {"ready":layout_ready,"failure":failure,"active":active(),"own_items":own_rows.size(),"items":all_rows.size(),"pending":pending.size(),"art_pending":art_pending,"art_error":art_error,"art_cohort":last_art_cohort,"stats":stats.duplicate(),"full_barter_acceptance":false}
func close() -> void:
	if closed: return
	closed=true
	_cancel_owned_drag(int(state.get("serial",-1)))
	if alloy:
		view.close()
		view.queue_free()
		owner_ui.inventory.ui.barter_owner=null
		objects={}; pending.clear(); all_rows.clear(); own_rows.clear()
		return
	cancel_art_admission();assets.close()
	if scene_icons_enabled():
		if owner_ui.inventory.icons.prepared.is_connected(scene_icon_ready): owner_ui.inventory.icons.prepared.disconnect(scene_icon_ready)
	elif owner_ui.inventory.icons.completed.is_connected(icon_ready): owner_ui.inventory.icons.completed.disconnect(icon_ready)
	owner_ui.inventory.ui.barter_owner=null; owner_ui.inventory.gold.barter_context=Callable(); view.queue_free(); jobs.clear(); models.clear(); objects={}; pending.clear(); all_rows.clear(); own_rows.clear()
func _exit_tree() -> void: close()
