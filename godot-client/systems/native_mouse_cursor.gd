extends Node
# CX owns the software cursor and supplies pixels for the OS cursor.
# This owner never moves or captures the pointer.
const Policy=preload("res://systems/native_data/mouse_cursor.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const SpellTargetVisual=preload("res://systems/native_data/spell_target_input.gd")
var cx_cursor: Callable
var cx_resource := ""
var cx_centered := false
var cx_point := Vector2i.ZERO
var cx_visible := false
var cx_decoded := 0
var _unpublished_cursors := {}
# Isolated test seam. Production leaves this empty and uses Input directly.
var hardware_publisher: Callable
const CursorWindow=preload("res://tools/alloy/cursor_window.gd")
var cursor_window: CursorWindow
var hardware_enabled := true
var scale_override_enabled := false
var scale_override := 1.0
var publishing := true
var software_anchor: Variant = null
var blank_cursor: Image
var cursor_images: Dictionary={}
var ui
var target_preview_owner:=0
var assets
var jobs: Dictionary={}
var images: Dictionary={}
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
func configure(owner,catalog,cache_path: String,menu_only: bool=false) -> void:
	ui=owner; assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	# CX software cursors take the catalog name directly. Request only the
	# hardware shape in use, after the session applies its mouse setting.
	if not menu_only: jobs[assets.request("cursors",2017,"2da",{"immutable_source":true})]=-1
func ensure(id: int) -> void:
	if not hardware_enabled: return
	if closed or images.has(id) or missing.has(id) or jobs.values().has(id): return
	var name:=Policy.resource(id)
	if name.is_empty(): return
	if not assets.catalog.has_resource(name,3): missing[id]=true; return
	var job: int=assets.request(name,3,"bytes")
	if job>=0: jobs[job]=id
func prepared(job: int,result: Dictionary) -> void:
	if closed or not jobs.has(job): return
	var id:=int(jobs[job]); jobs.erase(job)
	if not str(result.get("error","")).is_empty():
		failures.append({"id":id,"error":result.error}); missing[id]=true; return
	if id==-1: cursors=result.value; return
	var bytes: PackedByteArray=result.get("bytes",PackedByteArray())
	if not hardware_enabled: return
	var decoded: Variant=ClassDB.class_call_static(&"NwnAlloy",&"cursor_pixels",bytes)
	if not decoded is Array or decoded.size()!=3:
		missing[id]=true
		failures.append({"id":id,"error":str(decoded)})
		push_error("CX hardware cursor %s: %s"%[Policy.resource(id),decoded])
		return
	var image:=Image.create_from_data(decoded[0],decoded[1],false,Image.FORMAT_RGBA8,decoded[2])
	cx_decoded+=1
	# Original hardware cursor14083b3e0 reverses CResTGA rows before SDL upload.
	image.flip_y(); images[id]=image
	if id==Policy.variant(int(desired.id),bool(desired.allow_pressed),pressed): stamp=""
func select(value: Dictionary,down: bool=false) -> void:
	desired=value; pressed=down
func world_pointer(hit: Dictionary,blocked: bool) -> void:
	if closed: return
	# Gameplay visibility disables this input owner during area loading.
	if not is_processing_input():
		clear_target_preview_hover()
		select(Policy.selection(),pressed)
		return
	var desktop=ui.desktop
	# Resolve GUI hover separately from the world cursor.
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
	# DbKeyhole.Write supplies the caster position.
	SpellTargetVisual.set_hover(kind,native_point,target_preview_owner)
func hovered_selection() -> Dictionary:
	if not is_processing_input(): return Policy.selection()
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
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	cursor_step()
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
		if hover!=null: value=hovered_selection()
	# Physical camera capture owns its cursor visibility; never force it visible.
	if Input.mouse_mode!=Input.MOUSE_MODE_VISIBLE:
		if not is_instance_valid(ui) or ui.get("alloy_interact") == null or not ui.alloy_interact.mouse.action:
			clear_target_preview_hover()
		cx_visible=false
		return
	# CX barter owns the drag image. Preserve the pickup cursor during its viewport drag.
	var drag: Variant=get_viewport().gui_get_drag_data()
	var item_drag: bool=drag is Dictionary and drag.get("kind")=="native-barter-item"
	publish(Policy.selection(92,true) if item_drag else value,pressed,float(window.content_scale_factor),item_drag)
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
	if not enabled:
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
	cx_point=Vector2i(point)
	cx_visible=true
func publish(value: Dictionary,down: bool,scale: float,item_drag: bool=false) -> void:
	if closed or not publishing: return
	var requested:=Policy.variant(int(value.id),bool(value.allow_pressed),down)
	var id:int=cx_cursor.call(requested) if cx_cursor.is_valid() else requested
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
		if not installed:
			if cursor_window!=null:
				if not cursor_window.software(true): return
			else:
				blank_system_pointer()
		cx_resource=icon
		cx_centered=center
		installed=true
		publications+=1
		return
	if not images.has(id): return
	var effective_scale: float=scale_override if scale_override_enabled else scale
	var key:="%s:%s:%s:%s"%[id,effective_scale,center,item_drag]
	if key==stamp: return
	var geometry:=Policy.geometry(effective_scale,center)
	var texture_key:="%s:%s"%[id,geometry.size]
	if not cursor_images.has(texture_key):
		while cursor_images.size()>=128:
			cursor_images.erase(texture_order.pop_front())
		var image: Image=images[id].duplicate()
		image.resize(geometry.size,geometry.size,Image.INTERPOLATE_NEAREST)
		cursor_images[texture_key]=image
	texture_order.erase(texture_key)
	texture_order.append(texture_key)
	publish_hardware(cursor_images[texture_key],Vector2(geometry.hotspot),item_drag)
	installed=true
	publications+=1
	stamp=key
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
	# Godot changes to these shapes on each drag motion. Only trade drags
	# own the pickup artwork for them, so restore the defaults when they end.
	if item_drag or drag_shapes_installed:
		for shape in [Input.CURSOR_CAN_DROP,Input.CURSOR_FORBIDDEN]:
			set_hardware_shape(image if item_drag else null,shape,hotspot if item_drag else Vector2.ZERO)
	drag_shapes_installed=item_drag
	if not hardware_publisher.is_valid() and DisplayServer.get_name()!="headless":Input.set_default_cursor_shape(Input.CURSOR_ARROW)
func set_hardware_shape(image: Image,shape: Input.CursorShape,hotspot: Vector2) -> void:
	if cursor_window!=null: cursor_window.set_shape(image,shape,hotspot)
	elif hardware_publisher.is_valid():hardware_publisher.call(image,shape,hotspot)
	elif DisplayServer.get_name()!="headless":Input.set_custom_mouse_cursor(image,shape,hotspot)
func release() -> void:
	clear_target_preview_hover()
	software_anchor=null
	_withdraw_pointer()
func _withdraw_pointer() -> void:
	cx_visible=false
	cx_resource=""
	if installed:
		if hardware_enabled: publish_hardware(null,Vector2.ZERO)
		elif cursor_window!=null: cursor_window.software(false)
		else: publish_system_shapes(null)
	installed=false; stamp=""
func snapshot() -> Dictionary:
	return {"native_only":true,"prepared":images.size(),"pending":jobs.size(),"missing":missing.keys(),"failures":failures.duplicate(),"publications":publications,"desired":desired.duplicate(),"focused":focused,"full_cursor_parity":false}
func close() -> void:
	if closed: return
	closed=true; release()
	if is_instance_valid(assets): assets.close()
	jobs.clear(); images.clear(); cursor_images.clear(); texture_order.clear(); ui=null; hardware_publisher=Callable()
	cx_cursor=Callable()
	cursor_window=null
func _exit_tree() -> void: close()
