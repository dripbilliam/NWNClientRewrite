extends Node3D
# CNWCArea::AddPlaceableObjectLight1407d8ed0 / CNWCPlaceable::LoadLight140870cc0.
# The area packet's light list is independent of the ordinary static geometry.
const Assets=preload("res://systems/native_data/asset_service.gd")
const OriginalModel=preload("res://systems/native_render/effect_model.gd")
const Objects=preload("res://systems/native_render/object_stream.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
var assets
var world
var pool
var tables: Dictionary={}
var requests: Dictionary={}
var bundle: Dictionary={}
var area_records: Dictionary={}
var objects: Dictionary={}
var instances: Dictionary={}
var configurations: Dictionary={}
# Only changed fixture IDs wait for publication. The values of _attached
# say whether CX must release a lamp when its owning prop leaves.
var _alloy_generation := -1
var _pending_lights: Dictionary[int, bool] = {}
var _attached: Dictionary[int, bool] = {}
var errors: Array=[]
var closed:=false
var dirty:=false
var focused_fixture := false
var created:=0
var removed:=0
var reconciliations:=0
var failed: Dictionary={}
static func row(table: Dictionary,index: int) -> Dictionary:
	var rows: Array=table.get("orderedRows",[])
	return rows[index] if index>=0 and index<rows.size() else {}
static func number(source: Dictionary,key: String,fallback: float) -> float:
	var text:=str(source.get(key,"****"))
	return float(text) if text.is_valid_float() else fallback
static func definition(placeables: Dictionary,colours: Dictionary,appearance: int) -> Dictionary:
	var source:=row(placeables,appearance&65535)
	var colour:=str(source.get("LightColor","****"))
	# A successful numeric zero is a colour-table row, never an off flag.
	if not colour.is_valid_int(): return {}
	var rgb:=row(colours,int(colour))
	return {"appearance":appearance&65535,"colour_row":int(colour),"color":[number(rgb,"RED",0),number(rgb,"GREEN",0),number(rgb,"BLUE",0)],"offset":[number(source,"LightOffsetX",0),number(source,"LightOffsetY",0),number(source,"LightOffsetZ",3)]}
func configure(owner,source,shared_pool,cache_path: String,area_lights: Array) -> void:
	world=owner; pool=shared_pool
	assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(source); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	for name in ["placeables","lightcolor"]: requests[assets.request(name,2017,"2da")]=name
	# Renderer selection precedes area binding. CX loads fx_placeable01 and
	# attaches its own lamp to the admitted prop, even before any Godot Part
	# exists. Only the separately selected Godot renderer needs an FX rig.
	if not _alloy_world():
		requests[assets.request("fx_placeable01",2002,"actor-model")]="fx_placeable01"
		world.instance_ready.connect(instance_ready); world.instance_removed.connect(instance_removed)
	receive_area(area_lights)
func _alloy_world() -> bool:
	return world is Node and is_instance_valid(world) and world.get_meta(&"alloy_world_output", false) == true
func receive_area(lights: Array) -> void:
	if closed:return
	var next: Dictionary={}
	for light in lights:
		if light is Dictionary and light.has_all(["id","appearance","position"]): next[int(light.id)]=light
	if next!=area_records: area_records=next.duplicate(true); dirty=true
func receive(values: Array,deleted: Array=[],full: bool=false) -> void:
	if closed:return
	if full and not objects.is_empty():
		objects.clear()
		dirty=true
	for id in deleted:
		if objects.erase(int(id)):dirty=true
	for object in values:
		var id:=int(object.get("id",-1))
		if int(object.get("areaId",-1))==world.area_id and int(object.get("objectType",0))==9 and not object.get("replicationRemoved",false) and object.get("replicated",{}).has("lightOn"):
			objects[id]=object
			dirty=true
		elif objects.erase(id):dirty=true
func instance_ready(id: int,_source: Dictionary,_instance) -> void:
	var began:=Timing.begin()
	if not dirty:
		var object: Variant=objects.get(id)
		# Only an enabled dynamic light needs an instance anchor. The receive
		# path already applies the off state to the area's light list.
		dirty=object!=null and bool(object.get("replicated",{}).get("lightOn",false))
	Timing.finish("instance_ready_placeable_lights_ms",began)
func instance_removed(id: int) -> void:
	if instances.has(id):
		instances[id].detach()
		dirty=true
	elif objects.has(id):dirty=true
func prepared(id: int,result: Dictionary) -> void:
	if closed or not requests.has(id):return
	var name: String=requests[id]; requests.erase(id)
	if not str(result.get("error","")).is_empty(): errors.append({"resource":name,"error":result.error}); return
	if name=="fx_placeable01": bundle=result
	else: tables[name]=result.value
	dirty=true
func plans() -> Dictionary:
	var result: Dictionary={}
	for id in area_records:
		var light: Dictionary=area_records[id]
		var plan:=definition(tables.get("placeables",{}),tables.get("lightcolor",{}),int(light.appearance))
		if plan.is_empty():continue
		plan.position=light.position; plan.dynamic=false; result[id]=plan
	for id in objects:
		var object: Dictionary=objects[id]; var state: Dictionary=object.get("replicated",{})
		if not state.has("lightOn"):continue
		# Original placeable add/update BOOL explicitly creates/removes this Gob.
		if not state.lightOn: result.erase(id); continue
		var fixed: Dictionary=object.get("staticState",object.get("lightState",{}))
		var plan:=definition(tables.get("placeables",{}),tables.get("lightcolor",{}),int(state.get("appearance",fixed.get("appearance",-1))))
		if plan.is_empty():result.erase(id);continue
		# A 4/5 switch on a fixed 4/1 lamp doesn't introduce a replicated
		# placement. Re-enable it at the server's original world position
		# even if there is no dynamic model to attach to.
		if not state.has("position") and not state.has("appearance") and fixed.has("position"):
			plan.position=fixed.position
			plan.dynamic=false
			result[id]=plan
			continue
		# CX already owns the root pose. A light-only state update does not
		# require or resubmit that pose, and motion cannot recreate the lamp.
		if not _alloy_world():
			var point := Objects.nwn_position(object)
			if point.is_empty():result.erase(id);continue
			plan.position=point
		plan.dynamic=true; result[id]=plan
	return result
func anchor(id: int) -> Node3D:
	var instance: Node=world.instances.get(id)
	if not is_instance_valid(instance):return null
	if instance.has_method("node_for"):return instance.node_for(id,"root")
	var target_rig: Variant=instance.get("rigs")
	if is_instance_valid(target_rig):
		var root: Node3D=target_rig.node_for(id,0,"root")
		if is_instance_valid(root):return root
	var parts: Variant=instance.get("parts")
	if parts is Array:
		for part in parts:
			if is_instance_valid(part) and int(part.get_meta("native_part_parent",-2))==-1:return part
	return null
func set_focused_fixture(enabled: bool) -> void:
	if closed or focused_fixture == enabled:
		return
	focused_fixture = enabled
	for model: OriginalModel in instances.values():
		for light in _fixture_lights(model):
			light.set_focused_fixture(enabled)

func _fixture_lights(model: OriginalModel) -> Array:
	var part: Node3D = model.node_for(0, "auroralight01")
	return [] if part == null else part.get_children().filter(func(node): return node is OmniLight3D)

func install_light(id: int,plan: Dictionary) -> bool:
	if _alloy_world():
		errors.append({"id":id,"error":"Godot light requested for an Alloy world"})
		return false
	var model:=OriginalModel.new(); add_child(model)
	if not model.load_model(bundle,pool):
		errors.append({"id":id,"error":model.failure});model.retire();failed[id]=true;return false
	var lights := _fixture_lights(model)
	if lights.is_empty():
		errors.append({"id":id,"error":"Original fx_placeable01 has no auroralight01 light Part"});model.retire();failed[id]=true;return false
	for light in lights:
		light.set_focused_fixture(focused_fixture)
	model.set_meta("native_model_name","fx_placeable01"); model.set_meta("native_generated_placeable_id",id)
	instances[id]=model;created+=1
	return apply(id,plan)
func apply(id: int,plan: Dictionary) -> bool:
	var model: OriginalModel=instances[id]
	if configurations.get(id,{})!=plan:
		for light in _fixture_lights(model):
			var properties: Dictionary=light.get_meta("native_model_light_properties",{}).duplicate(true)
			properties.color=plan.color; light.configure(properties)
		var root_part: Node3D=model.node_for(0,"root")
		var initial: Array=bundle.value.nodes[0].position; var offset: Array=plan.offset
		var p: Array=[initial[0]+offset[0],initial[1]+offset[1],initial[2]+offset[2]]
		var q:=root_part.quaternion
		# set_part_local_pose uses native [w,x,y,z] quaternion representation.
		model.set_part_local_pose("root",p,[q.w,q.x,-q.z,q.y])
		configurations[id]=plan.duplicate(true)
	var target:=anchor(id) if plan.dynamic else null
	if is_instance_valid(target):model.attach_to(target)
	else:
		model.detach(); model.rotation=Vector3.ZERO; model.position=Vector3(plan.position[0],plan.position[2],-plan.position[1])
	return true
func erase(id: int) -> void:
	if instances.has(id):instances[id].retire();instances.erase(id);removed+=1
	configurations.erase(id);failed.erase(id)
	if _alloy_generation >= 0: _pending_lights[id] = true
func bind_alloy(generation: int) -> String:
	if closed or generation < 0 or _alloy_generation >= 0 or not _alloy_world() or world.generation != generation:
		return "Invalid placeable light binding"
	_alloy_generation = generation
	for id in configurations: _pending_lights[id] = true
	return ""

func unbind_alloy(generation: int) -> void:
	if _alloy_generation != generation: return
	_alloy_generation = -1
	_pending_lights.clear()
	_attached.clear()

func _remove_lamp(id: int) -> String:
	var error := _unpublish_lamp(id)
	if error.is_empty(): _attached.erase(id)
	return error

func detach_alloy(generation: int, id: int) -> String:
	if generation < 0 or generation != _alloy_generation: return "Stale placeable light removal"
	if not _attached.get(id, false): return ""
	_pending_lights[id] = true
	return _remove_lamp(id)

func _publish_lamp(id: int, attached: bool, point: Vector3, color: Array) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"light", _alloy_generation, id, int(attached),
		point.x, point.y, point.z, color[0], color[1], color[2])

func _unpublish_lamp(id: int) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"unlight", _alloy_generation, id)

func publish_alloy(generation: int, placed: Dictionary) -> String:
	if closed or generation < 0 or generation != _alloy_generation or not _alloy_world() or world.generation != generation:
		return "Stale placeable light publication"
	if not errors.is_empty(): return "Alloy placeable light inputs failed — " + str(errors[0])
	# Receive may run before the presenter's process callback this frame.
	# Reconcile first so an off state or deletion cannot publish a stale lamp.
	if dirty: _reconcile()
	if _pending_lights.is_empty(): return ""
	for id: int in _pending_lights.keys():
		var plan: Dictionary = configurations.get(id, {})
		var waiting: bool = not plan.is_empty() and plan.dynamic and not placed.has(id)
		# Preserve the existing independent area lamp until a new dynamic
		# owner can take it, unless the area record itself was withdrawn.
		if waiting and _attached.has(id) and not _attached[id] and area_records.has(id): continue
		if _attached.has(id) and (plan.is_empty() or waiting or _attached[id] != plan.dynamic):
			var removal := _remove_lamp(id)
			if not removal.is_empty(): return removal
		# Keep an attached light pending until its disclosed model has a pose.
		# Area records have independent world positions and need no such owner.
		if waiting: continue
		if not plan.is_empty():
			var offset: Array = plan.offset
			var point := Vector3(offset[0], offset[1], offset[2])
			if not plan.dynamic:
				var origin: Array = plan.position
				point += Vector3(origin[0], origin[1], origin[2])
			var error := _publish_lamp(id, plan.dynamic, point, plan.color)
			if not error.is_empty(): return error
			_attached[id] = plan.dynamic
		_pending_lights.erase(id)
	return ""

func _process(_delta: float) -> void:
	if dirty: _reconcile()

func _reconcile() -> void:
	if closed or not dirty or not requests.is_empty() or not tables.has_all(["placeables","lightcolor"]):return
	var native := _alloy_world()
	if not native and bundle.is_empty(): return
	var reconcile_began:=Timing.begin()
	dirty=false
	reconciliations+=1
	var desired:=plans()
	if native:
		# The table plans are sufficient. No Godot fixture, model anchor,
		# light node or rig is created or queried for the CX world.
		for id in configurations:
			if not desired.has(id): _pending_lights[id] = true
		for id in desired:
			if configurations.get(id, {}) != desired[id]: _pending_lights[id] = true
		configurations = desired
		Timing.finish("placeable_lights_reconcile_ms",reconcile_began)
		return
	for id in instances.keys():
		if not desired.has(id):erase(id)
	var began:=Time.get_ticks_usec();var count:=0
	for id in desired:
		if failed.has(id):continue
		var plan: Dictionary=desired[id]
		if plan.dynamic and not is_instance_valid(anchor(id)):
			# Keep the area-owned light until the actual body is ready to take it.
			continue
		if instances.has(id):apply(id,plan);continue
		if count>=8 or Time.get_ticks_usec()-began>=3000:dirty=true;break
		install_light(id,plan);count+=1
	Timing.finish("placeable_lights_reconcile_ms",reconcile_began)
func snapshot() -> Dictionary:
	var lights: Array=[]
	for id in instances:
		var plan: Dictionary=configurations.get(id,{})
		lights.append({"id":id,"appearance":plan.get("appearance"),"color":plan.get("color"),"offset":plan.get("offset"),"dynamic":plan.get("dynamic",false)})
	return {"count":instances.size(),"created":created,"removed":removed,"reconciliations":reconciliations,"pending":requests.size(),"errors":errors.duplicate(true),"lights":lights,
		"alloy_lamps":_attached.size(),"alloy_pending":_pending_lights.size()}
func close() -> void:
	if closed:return
	closed=true;set_process(false)
	if is_instance_valid(assets):assets.close()
	for id in instances.keys():erase(id)
	if _alloy_generation >= 0: unbind_alloy(_alloy_generation)
	configurations.clear();requests.clear();_pending_lights.clear()
	area_records.clear();objects.clear();bundle={};tables.clear();world=null;pool=null
func _exit_tree() -> void:close()
