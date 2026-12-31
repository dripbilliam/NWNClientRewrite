extends Node
# CNWCArea::AddPlaceableObjectLight1407d8ed0 / CNWCPlaceable::LoadLight140870cc0.
# The area packet's light list is independent of the ordinary static geometry.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
var assets
var world
var tables: Dictionary={}
# The two installed tables are published together for this area's lamps.
# Only their parsed rows are shared. Each lamp retains its own placement.
var _definitions: Dictionary[int, Dictionary] = {}
var requests: Dictionary={}
var area_records: Dictionary={}
# The decoded, acknowledged array is immutable for its session. Other
# callers can mutate rows in place and must always invalidate this proof.
var _last_acknowledged_lights: Variant = null
var _area_plans: Variant = null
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
	if Trace.active: Trace.event("lamp.definition", -1, -1, -1, -1, str(appearance & 65535), "placeable_lights.gd:definition", "resolved")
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
func receive_area(lights: Array, acknowledged := false) -> void:
	if closed:return
	var work := Trace.begin("lamp.area", -1, -1, -1, -1, "", "placeable_lights.gd:receive_area") if Trace.active else 0
	if acknowledged and is_same(lights, _last_acknowledged_lights):
		if work: Trace.end(work, "reused")
		return
	_last_acknowledged_lights = lights if acknowledged else null
	var next: Dictionary={}
	for light in lights:
		if light is Dictionary and light.has_all(["id","appearance","position"]):
			var id := int(light.id)
			if work: Trace.event("lamp.area_row", id, -1, -1, -1, "", "placeable_lights.gd:receive_area", "visited")
			next[id] = light
	if next != area_records:
		area_records = next.duplicate(true)
		_area_plans = null
		dirty = true
	if work: Trace.end(work, "scanned")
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
	_definitions.clear()
	_area_plans = null
	dirty=true

func _lamp_plan(id: int, appearance: int, dynamic: bool, position: Variant = null) -> Dictionary:
	if Trace.active: Trace.event("lamp.plan", id, -1, -1, -1, "", "placeable_lights.gd:plans", "planned")
	var key := appearance & 65535
	var row_data: Variant = _definitions.get(key)
	if row_data == null:
		row_data = definition(tables.get("placeables", {}), tables.get("lightcolor", {}), key)
		if tables.has_all(["placeables", "lightcolor"]): _definitions[key] = row_data
	if row_data.is_empty(): return row_data
	var old: Variant = configurations.get(id)
	if old != null and old.appearance == key and old.dynamic == dynamic \
			and (dynamic or old.position == position) and old.colour_row == row_data.colour_row \
			and old.color == row_data.color and old.offset == row_data.offset:
		return old
	var plan: Dictionary = row_data.duplicate(true)
	plan.dynamic = dynamic
	# Received fixed light rows can be mutated in place by the next delta.
	if not dynamic: plan.position = position.duplicate()
	return plan

func plans() -> Dictionary:
	# Area records belong to our private copy of the last area packet.
	# A live switch may mask one of them, but cannot edit that packet.
	var result: Dictionary
	if _area_plans == null:
		result = {}
		for id in area_records:
			var light: Dictionary = area_records[id]
			var plan := _lamp_plan(id, int(light.appearance), false, light.position)
			if not plan.is_empty(): result[id] = plan
		if tables.has_all(["placeables", "lightcolor"]): _area_plans = result.duplicate()
	else:
		result = _area_plans.duplicate()
	for id in objects:
		var object: Dictionary=objects[id]; var state: Dictionary=object.get("replicated",{})
		if not state.has("lightOn"):continue
		# Original placeable add/update BOOL explicitly creates/removes this Gob.
		if not state.lightOn: result.erase(id); continue
		var fixed: Dictionary=object.get("staticState",object.get("lightState",{}))
		# Fixed switches retain their area position. Dynamic lamps ride the
		# admitted CX model and need no world position on a pose change.
		var dynamic := state.has("position") or state.has("appearance") or not fixed.has("position")
		var plan := _lamp_plan(id, int(state.get("appearance", fixed.get("appearance", -1))), dynamic, fixed.get("position"))
		if plan.is_empty(): result.erase(id)
		else: result[id] = plan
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
	_definitions.clear()
	_area_plans = null
	configurations.clear();requests.clear();_pending_lights.clear()
	_last_acknowledged_lights = null
	area_records.clear();objects.clear();tables.clear();world=null
func _exit_tree() -> void:close()
