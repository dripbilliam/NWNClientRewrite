extends Node
# Original TGA bytes feed the same cursor selection in hardware and software.
# This owner never moves or captures the pointer.
const Policy=preload("res://systems/native_data/mouse_cursor.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const Slot=preload("res://systems/inventory_slot.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const SpellTargetVisual=preload("res://systems/native_render/native_target_preview_shader.gd")
var publisher: Callable
var cx_cursor: Callable
var alloy_pointer := false
var cx_resource := ""
var cx_centered := false
var cx_point := Vector2i.ZERO
var cx_visible := false
var cx_decoded := 0
var _unpublished_cursors := {}
# Isolated test seam. Production leaves this empty and uses Input directly.
var hardware_publisher: Callable
var hardware_enabled := true
var scale_override_enabled := false
var scale_override := 1.0
var publishing := true
var software_pointer: Sprite2D
var software_origin := Vector2.ZERO
var software_anchor: Variant = null
var blank_cursor: Image
var cursor_images: Dictionary={}
var ui
var target_presentation_origin: Callable
var target_preview_owner:=0
var assets
var jobs: Dictionary={}
var images: Dictionary={}
var textures: Dictionary={}
var texture_order: Array=[]
var missing: Dictionary={}
var cursors: Dictionary={}
var desired:=Policy.selection()
var pressed:=false
var focused:=false
var installed:=false
var drag_shapes_installed:=false
var closed:=false
var stamp:=""
var failures: Array=[]
var publications:=0
func configure(owner,catalog,cache_path: String,menu_only: bool=false,native_pointer: bool=false) -> void:
	alloy_pointer=native_pointer
	ui=owner; assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	# CX software cursors take the catalog name directly. Request only the
	# hardware shape in use, after the session applies its mouse setting.
	if alloy_pointer:
		if not menu_only: jobs[assets.request("cursors",2017,"2da",{"immutable_source":true})]=-1
		return
	if menu_only:
		ensure(1)
		ensure(2)
		return
	jobs[assets.request("cursors",2017,"2da",{"immutable_source":true})]=-1
	# Tiny stock cursor images are prepared independently of the rule-table gate.
	# Custom00..99 remain demand loaded from the active catalog.
	for id in range(1,93): ensure(id)
func ensure(id: int) -> void:
	if alloy_pointer and not hardware_enabled: return
	if closed or images.has(id) or missing.has(id) or jobs.values().has(id): return
	var name:=Policy.resource(id)
	if name.is_empty(): return
	if not assets.catalog.has_resource(name,3): missing[id]=true; return
	var job: int=assets.request(name,3,"bytes" if alloy_pointer else "raster")
	if job>=0: jobs[job]=id
func prepared(job: int,result: Dictionary) -> void:
	if closed or not jobs.has(job): return
	var id:=int(jobs[job]); jobs.erase(job)
	if not str(result.get("error","")).is_empty():
		failures.append({"id":id,"error":result.error}); missing[id]=true; return
	if id==-1: cursors=result.value; return
	var bytes: PackedByteArray=result.get("bytes",PackedByteArray())
	var image: Image
	if alloy_pointer:
		if not hardware_enabled: return
		var decoded: Variant=ClassDB.class_call_static(&"NwnAlloy",&"cursor_pixels",bytes)
		if not decoded is Array or decoded.size()!=3:
			missing[id]=true
			failures.append({"id":id,"error":str(decoded)})
			push_error("CX hardware cursor %s: %s"%[Policy.resource(id),decoded])
			return
		image=Image.create_from_data(decoded[0],decoded[1],false,Image.FORMAT_RGBA8,decoded[2])
		cx_decoded+=1
	else:
		var raster: Dictionary=result.get("value",{})
		if bytes.size()<18 or bytes[16]!=32 or raster.get("format","")!="rgba8" or raster.get("mips",[]).is_empty() or int(raster.get("width",0))>256 or int(raster.get("height",0))>256:
			missing[id]=true; failures.append({"id":id,"error":"Cursor raster requires bounded RGBA data"}); return
		image=Image.create_from_data(int(raster.width),int(raster.height),false,Image.FORMAT_RGBA8,raster.mips[0].data)
	# Original hardware cursor14083b3e0 reverses CResTGA rows before SDL upload.
	image.flip_y(); images[id]=image
	if id==Policy.variant(int(desired.id),bool(desired.allow_pressed),pressed): stamp=""
func select(value: Dictionary,down: bool=false) -> void:
	desired=value; pressed=down
	if not alloy_pointer: ensure(Policy.variant(int(desired.id),bool(desired.allow_pressed),pressed))
func world_pointer(hit: Dictionary,blocked: bool) -> void:
	if closed: return
	# Gameplay visibility disables this input owner during area loading.
	if not is_processing_input():
		clear_target_preview_hover()
		select(Policy.selection(),pressed)
		return
	var desktop=ui.desktop
	# GUI hover is resolved separately so slots win over the generic menu arrow.
	if not is_instance_valid(desktop):
		clear_target_preview_hover()
		select(Policy.selection(),pressed)
		return
	if blocked:
		clear_target_preview_hover()
		var fallback: Dictionary=desktop.target_cursor(-1)
		select(fallback if not fallback.is_empty() else Policy.selection(),pressed); return
	var targeting: Dictionary=desktop.target_cursor(int(hit.get("id",-1)),not hit.is_empty())
	if target_preview_owner!=desktop.get_instance_id():
		clear_target_preview_hover()
		target_preview_owner=desktop.get_instance_id()
	if SpellTargetVisual.has_activation(target_preview_owner):
		present_target_preview(desktop,hit,targeting)
	if not targeting.is_empty(): select(targeting,pressed); return
	var player_ids: Array=[]
	for entry in desktop.state.get("players",[]):
		var player_id:=Policy.Interaction.roster_current_object_id(entry)
		if player_id>=0: player_ids.append(player_id)
	select(Policy.world(hit,desktop.objects,desktop.actor_id,cursors,player_ids),pressed)
func clear_target_preview_hover() -> void:
	if target_preview_owner!=0: SpellTargetVisual.clear_hover(target_preview_owner)
func present_target_preview(desktop,hit: Dictionary,targeting: Dictionary) -> void:
	if not publishing or not focused or not targeting.get("valid",false) or not desktop.target_preview_scope_current():
		clear_target_preview_hover()
		return
	var point: Variant=hit.get("position")
	if not point is Vector3 or not point.is_finite():
		clear_target_preview_hover()
		return
	var kind:=int(desktop.objects.get(int(hit.get("id",-1)),{}).get("objectType",2))
	var native_point:=Vector3(point.x,-point.z,point.y)
	if SpellTargetVisual.alloy_output:
		# CX owns the followed player's position through DbKeyhole.Write.
		SpellTargetVisual.set_alloy_hover(kind,native_point,target_preview_owner)
		return
	var native_origin: Variant=null
	if target_presentation_origin.is_valid():
		var presented: Variant=target_presentation_origin.call()
		if presented is Vector3 and presented.is_finite(): native_origin=Vector3(presented.x,-presented.z,presented.y)
	if native_origin==null:
		var replicated: Variant=desktop.actor().get("replicated",{}).get("position")
		if replicated is Array and replicated.size()==3:
			if (replicated[0] is float or replicated[0] is int) and (replicated[1] is float or replicated[1] is int) and (replicated[2] is float or replicated[2] is int):
				native_origin=Vector3(replicated[0],replicated[1],replicated[2])
	if not native_origin is Vector3:
		clear_target_preview_hover()
		return
	SpellTargetVisual.set_hover(kind,native_point,native_origin,target_preview_owner)
func hovered_selection(control: Control,dragging: bool) -> Dictionary:
	if not is_processing_input(): return Policy.selection()
	while is_instance_valid(control):
		if control is Slot and control.current() and control.row.has("entryId"):
			if is_instance_valid(ui) and is_instance_valid(ui.desktop):
				var targeting: Dictionary=ui.desktop.target_cursor(int(control.row.get("itemId",control.row.entryId)))
				if not targeting.is_empty(): return targeting
			return Policy.selection(92 if dragging else 91,true)
		control=control.get_parent() as Control
	if is_instance_valid(ui) and is_instance_valid(ui.desktop):
		var fallback: Dictionary=ui.desktop.target_cursor(-1)
		if not fallback.is_empty(): return fallback
	return Policy.selection()
func _input(event: InputEvent) -> void:
	if event is InputEventMouse: software_anchor=null
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT: pressed=event.pressed; stamp=""
	if closed or not event is InputEventMouseButton or not event.pressed or not is_instance_valid(ui) or not is_instance_valid(ui.desktop): return
	if event.button_index==MOUSE_BUTTON_RIGHT and not ui.desktop.target.is_empty():
		ui.desktop.cancel_target(true); get_viewport().set_input_as_handled()
	elif event.button_index==MOUSE_BUTTON_LEFT and target_slot(get_viewport().gui_get_hovered_control()): get_viewport().set_input_as_handled()
func target_slot(control: Control) -> bool:
	if not is_instance_valid(ui) or not is_instance_valid(ui.desktop) or ui.desktop.target.is_empty(): return false
	while is_instance_valid(control):
		if control is Slot and control.current() and control.row.has("entryId"):
			var id:=int(control.row.get("itemId",control.row.entryId)); var targeting: Dictionary=ui.desktop.target_cursor(id)
			if targeting.get("valid",false): ui.desktop.cast_target(id,Vector3.ZERO)
			return true
		control=control.get_parent() as Control
	return false
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	cursor_step()
	if not SpellTargetVisual.alloy_output and target_preview_owner!=0 and SpellTargetVisual.has_activation(target_preview_owner):
		SpellTargetVisual.tick(Time.get_ticks_msec())
	Timing.finish("callback_mouse_cursor",began)
func cursor_step() -> void:
	if closed or not publishing: return
	var window:=get_window(); var point:=get_viewport().get_mouse_position()
	if software_anchor!=null: point=software_anchor
	var allowed:=window.has_focus() and not window.unfocusable and get_viewport().get_visible_rect().has_point(point)
	if not allowed:
		clear_target_preview_hover()
		if installed: release()
		focused=false; pressed=false; return
	focused=true
	var value:=desired
	if software_anchor!=null:
		value=Policy.selection()
	else:
		var hover:=get_viewport().gui_get_hovered_control()
		if hover!=null: value=hovered_selection(hover,get_viewport().gui_is_dragging())
	# Physical camera capture owns its cursor visibility; never force it visible.
	if Input.mouse_mode!=Input.MOUSE_MODE_VISIBLE:
		if not is_instance_valid(ui) or ui.get("alloy_interact") == null or not ui.alloy_interact.mouse.action:
			clear_target_preview_hover()
		cx_visible=false
		if is_instance_valid(software_pointer): software_pointer.hide()
		return
	publish_for_pointer(value,get_viewport().gui_get_drag_data(),float(window.content_scale_factor))
	if not hardware_enabled: place_software_pointer(point)
func set_publishing(enabled: bool) -> void:
	if publishing==enabled: return
	publishing=enabled
	if not enabled:
		release()
		pressed=false
func set_hardware_enabled(enabled: bool) -> void:
	if hardware_enabled==enabled: return
	release()
	hardware_enabled=enabled
	if alloy_pointer and not enabled:
		images.clear()
		cursor_images.clear()
		texture_order.clear()
func set_scale_override(enabled: bool,value: float) -> void:
	scale_override_enabled=enabled
	# The native configuration callback stores the constrained double as float32.
	scale_override=PackedFloat32Array([value])[0]
func anchor_software_pointer(point: Vector2) -> void:
	if hardware_enabled: return
	software_anchor=point
	place_software_pointer(point)
func place_software_pointer(point: Vector2) -> void:
	if hardware_enabled or not installed: return
	if alloy_pointer:
		cx_point=Vector2i(point)
		cx_visible=true
		return
	if not is_instance_valid(software_pointer): return
	software_pointer.position=point+software_origin
	software_pointer.show()
func publish_for_pointer(value: Dictionary,drag: Variant,scale: float) -> void:
	var item_drag: bool=drag is Dictionary and str(drag.get("kind","")) in ["native-inventory-item","native-barter-item"]
	publish(Policy.selection(92,true) if item_drag else value,pressed,scale,item_drag)
func publish(value: Dictionary,down: bool,scale: float,item_drag: bool=false) -> void:
	if closed or not publishing: return
	var requested:=Policy.variant(int(value.id),bool(value.allow_pressed),down)
	var id:int=cx_cursor.call(requested) if cx_cursor.is_valid() else requested
	if alloy_pointer:
		var icon:=Policy.resource(id)
		var center:=id==requested and bool(value.centered)
		if not hardware_enabled and installed and icon==cx_resource and center==cx_centered: return
		if hardware_enabled: ensure(id)
		if icon.is_empty() or (missing.has(id) if hardware_enabled else not assets.catalog.raster_type(icon)):
			_withdraw_pointer()
			if not _unpublished_cursors.has(id):
				_unpublished_cursors[id]=true
				failures.append({"id":id,"error":"CX cursor resource unavailable"})
				push_warning("Cannot publish CX cursor %d. No matching artwork is available."%id)
			return
		if not hardware_enabled:
			if not installed: blank_system_pointer()
			cx_resource=icon
			cx_centered=center
			installed=true
			publications+=1
			return
		if not images.has(id): return
	else:
		if id!=requested and id<0: return
		ensure(id)
	if id!=requested:
		# CX changed the final cursor ID. Its setter clears the hotspot.
		# A custom cursor may still be loading. Never substitute the arrow.
		if not images.has(id):
			if (Policy.resource(id).is_empty() or missing.has(id)) and not _unpublished_cursors.has(id):
				_unpublished_cursors[id]=true
				failures.append({"id":id,"error":"CX cursor resource unavailable"})
				push_warning("Cannot publish CX cursor %d. No matching cursor artwork is available."%id)
			return
		value=Policy.selection(id,false,false)
	var effective_scale: float=1.0
	if hardware_enabled:
		effective_scale=scale_override if scale_override_enabled else scale
	var key:="%s:%s:%s:%s"%[id,effective_scale,value.centered,item_drag]
	if key==stamp: return
	var present:=id if images.has(id) else 1
	if not images.has(present): return
	var publication_key:=key if present==id else "fallback:"+key
	if stamp==publication_key: return
	var centered:=bool(value.centered) and present==id
	var geometry:=Policy.geometry(effective_scale,centered)
	var texture_key:="%s:%s"%[present,geometry.size]
	if not cursor_images.has(texture_key):
		while cursor_images.size()>=128:
			var retired_key: Variant=texture_order.pop_front();cursor_images.erase(retired_key);textures.erase(retired_key)
		var image: Image=images[present].duplicate()
		image.resize(geometry.size,geometry.size,Image.INTERPOLATE_NEAREST)
		cursor_images[texture_key]=image
	texture_order.erase(texture_key); texture_order.append(texture_key)
	# Physical cursor publication keeps CPU pixels on CPU. The legacy injected
	# publisher owns the only TextureRect consumer and receives its texture lazily.
	var packet:={"id":present,"requested_id":id,"name":Policy.resource(present),"hotspot":Vector2(geometry.hotspot),"size":geometry.size,"image":cursor_images[texture_key]}
	if publisher.is_valid() and not alloy_pointer:
		if not textures.has(texture_key):textures[texture_key]=ImageTexture.create_from_image(cursor_images[texture_key])
		packet.texture=textures[texture_key];publisher.call(packet)
	elif hardware_enabled:
		publish_hardware(packet.image,packet.hotspot,item_drag)
	else:
		if not textures.has(texture_key): textures[texture_key]=ImageTexture.create_from_image(cursor_images[texture_key])
		publish_software(textures[texture_key],centered)
	installed=true; publications+=1; stamp=publication_key
func publish_software(texture: Texture2D,centered: bool) -> void:
	if not is_instance_valid(software_pointer):
		var layer:=CanvasLayer.new()
		layer.layer=127
		add_child(layer)
		software_pointer=Sprite2D.new()
		software_pointer.centered=false
		layer.add_child(software_pointer)
		software_pointer.hide()
	if not installed: blank_system_pointer()
	software_pointer.texture=texture
	software_origin=Policy.software_origin(centered)
func blank_system_pointer() -> void:
	# Preserve physical input and the camera's independent capture mode.
	if blank_cursor==null: blank_cursor=Image.create_empty(1,1,false,Image.FORMAT_RGBA8)
	publish_system_shapes(blank_cursor)
func publish_system_shapes(image: Image) -> void:
	for shape in range(Input.CURSOR_ARROW,Input.CURSOR_HELP+1):
		set_hardware_shape(image,shape,Vector2.ZERO)
func publish_hardware(image: Image,hotspot: Vector2,item_drag: bool=false) -> void:
	for shape in [Input.CURSOR_ARROW,Input.CURSOR_POINTING_HAND,Input.CURSOR_HELP]:
		set_hardware_shape(image,shape,hotspot)
	# Godot changes to these shapes on each drag motion. Only our item drags
	# own the pickup artwork for them, so restore the defaults when they end.
	if item_drag or drag_shapes_installed:
		for shape in [Input.CURSOR_CAN_DROP,Input.CURSOR_FORBIDDEN]:
			set_hardware_shape(image if item_drag else null,shape,hotspot if item_drag else Vector2.ZERO)
	drag_shapes_installed=item_drag
	if not hardware_publisher.is_valid() and DisplayServer.get_name()!="headless":Input.set_default_cursor_shape(Input.CURSOR_ARROW)
func set_hardware_shape(image: Image,shape: Input.CursorShape,hotspot: Vector2) -> void:
	if hardware_publisher.is_valid():hardware_publisher.call(image,shape,hotspot)
	elif DisplayServer.get_name()!="headless":Input.set_custom_mouse_cursor(image,shape,hotspot)
func release() -> void:
	clear_target_preview_hover()
	software_anchor=null
	_withdraw_pointer()
func _withdraw_pointer() -> void:
	cx_visible=false
	cx_resource=""
	if installed:
		if publisher.is_valid() and not alloy_pointer: publisher.call({"reset":true})
		elif hardware_enabled: publish_hardware(null,Vector2.ZERO)
		else:
			if not alloy_pointer: software_pointer.hide()
			publish_system_shapes(null)
	installed=false; stamp=""
func snapshot() -> Dictionary:
	return {"native_only":true,"prepared":images.size(),"pending":jobs.size(),"missing":missing.keys(),"failures":failures.duplicate(),"publications":publications,"desired":desired.duplicate(),"focused":focused,"full_cursor_parity":false}
func close() -> void:
	if closed: return
	closed=true; release()
	if is_instance_valid(assets): assets.close()
	jobs.clear(); images.clear(); textures.clear(); cursor_images.clear(); texture_order.clear(); ui=null; hardware_publisher=Callable()
	target_presentation_origin=Callable()
	cx_cursor=Callable()
func _exit_tree() -> void: close()
