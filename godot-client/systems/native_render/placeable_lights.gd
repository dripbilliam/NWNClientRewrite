extends Node
# CNWCArea::AddPlaceableObjectLight1407d8ed0 / CNWCPlaceable::LoadLight140870cc0.
# The area packet's light list is independent of the ordinary static geometry.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
var assets
var world
var tables: Dictionary={}
var requests: Dictionary={}
var area_records: Dictionary={}
var objects: Dictionary={}
var configurations: Dictionary={}
# Each changed server ID waits until CX accepts its current lamp input.
# A true _attached value means the lamp must be detached with its prop.
var _alloy_generation := -1
var _pending_lights: Dictionary[int, bool] = {}
var _attached: Dictionary[int, bool] = {}
var errors: Array=[]
var closed:=false
var dirty:=false
var reconciliations:=0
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
func configure(owner,source,cache_path: String,area_lights: Array) -> void:
	world=owner
	assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(source); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	for name in ["placeables","lightcolor"]: requests[assets.request(name,2017,"2da")]=name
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
func prepared(id: int,result: Dictionary) -> void:
	if closed or not requests.has(id):return
	var name: String=requests[id]; requests.erase(id)
	if not str(result.get("error","")).is_empty(): errors.append({"resource":name,"error":result.error}); return
	tables[name]=result.value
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
		plan.dynamic=true; result[id]=plan
	return result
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
	var reconcile_began:=Timing.begin()
	dirty=false
	reconciliations+=1
	var desired:=plans()
	for id in configurations:
		if not desired.has(id): _pending_lights[id] = true
	for id in desired:
		if configurations.get(id, {}) != desired[id]: _pending_lights[id] = true
	configurations = desired
	Timing.finish("placeable_lights_reconcile_ms",reconcile_began)
func snapshot() -> Dictionary:
	var lights: Array=[]
	for id in configurations:
		var input: Dictionary = configurations[id].duplicate(true)
		input.id = id
		lights.append(input)
	return {"count":lights.size(),"reconciliations":reconciliations,"pending":requests.size(),"errors":errors.duplicate(true),"lights":lights,
		"alloy_lamps":_attached.size(),"alloy_pending":_pending_lights.size()}
func close() -> void:
	if closed:return
	closed=true;set_process(false)
	if is_instance_valid(assets):assets.close()
	if _alloy_generation >= 0: unbind_alloy(_alloy_generation)
	configurations.clear();requests.clear();_pending_lights.clear()
	area_records.clear();objects.clear();tables.clear();world=null
func _exit_tree() -> void:close()
