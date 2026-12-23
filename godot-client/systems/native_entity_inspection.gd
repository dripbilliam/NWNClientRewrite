extends RefCounted
## A diagnostic borrows the active session only while reading it. Keep the
## identity of each listed row so a reused object id requires a fresh choice.
const Snapshot=preload("res://systems/native_entity_snapshot.gd")
const VisibilityTrace=preload("res://systems/native_render/visibility/entity_visibility_trace.gd")
const SceneryTrace=preload("res://systems/native_render/visibility/terrain_pointer_trace.gd")
const Interaction=preload("res://systems/native_interaction_policy.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
var context_provider: Callable
var name_provider: Callable
var export_prefix:=""

var ids: Array[int] = []
var labels: Array[String] = []
var selected_id := -1
var selected_world := 0
var selected_generation := -1
var selected_lifetime: Array = []
var status := "Open a world, then refresh."
var detail := ""
var can_export := false
var last_export := ""
var _area: Variant
var _connection: Variant
var _lifetimes: Array[Array] = []

func configure(provider: Callable, names: Callable, prefix: String) -> void:
	reset()
	context_provider = provider
	name_provider = names
	export_prefix = prefix

func context() -> Dictionary:
	return context_provider.call() if context_provider.is_valid() else {}

func known_sources(scope: Dictionary,world: Node) -> Dictionary:
	if scope.get("known_objects") is Dictionary:return scope.known_objects
	# Legacy/offline callers retain their explicit renderer-only scope. These
	# borrowed references are enumerated only when the inspector is refreshed.
	var result: Dictionary={}
	for id in world.desired:result[id]=world.desired[id].get("object",{})
	return result

func entity_name(source: Dictionary) -> String:
	return str(name_provider.call(source)) if name_provider.is_valid() else str(source.get("id","Entity"))

func _world(scope: Dictionary) -> Node:
	var world: Variant = scope.get("world")
	if not is_instance_valid(world) or world.is_queued_for_deletion(): return null
	if Snapshot.property(world, "closed", false) or Snapshot.property(world, "retiring", false): return null
	var generation: int = int(scope.get("generation", -1))
	if Snapshot.property(world, "generation", generation) != generation: return null
	return world

func _same_scope(scope: Dictionary, world: Node) -> bool:
	return is_instance_valid(world) and world.get_instance_id() == selected_world \
			and selected_generation == int(scope.get("generation", -1)) and _connection == scope.get("connection") \
			and _area == Snapshot.property(world, "area_id")

func _disclosed(source: Dictionary) -> bool:
	return not source.is_empty() and not source.get("replicationRemoved", false) and not source.get("destroyed", false) \
			and (not source.has("areaId") or int(source.areaId) == _area)

func _clear_selection() -> void:
	selected_id = -1
	selected_lifetime = []
	detail = ""
	can_export = false

func reset() -> void:
	_clear_selection()
	selected_world = 0
	selected_generation = -1
	_area = null
	_connection = null
	ids.clear()
	labels.clear()
	_lifetimes.clear()
	status = "Open a world, then refresh."

func refresh(needle: String, creatures_only: bool) -> void:
	var scope := context()
	var world := _world(scope)
	var previous := selected_id
	var lifetime := selected_lifetime
	var same_scope := _same_scope(scope, world)
	reset()
	if world == null:
		status = "No active world."
		return
	selected_world = world.get_instance_id()
	selected_generation = int(scope.get("generation", -1))
	_area = Snapshot.property(world, "area_id")
	_connection = scope.get("connection")
	var rows: Array = []
	var known := known_sources(scope, world)
	needle = needle.to_lower()
	for id in known:
		var source: Dictionary = known[id]
		if not _disclosed(source): continue
		if creatures_only and int(source.get("objectType", -1)) != 5: continue
		var label := entity_name(source)
		if not needle.is_empty() and not label.to_lower().contains(needle) and not str(id).contains(needle): continue
		rows.append({"id":int(id), "name":label, "lifetime":Lifetime.token(source)})
	rows.sort_custom(func(a,b): return str(a.name).naturalnocasecmp_to(str(b.name))<0 if a.name!=b.name else a.id<b.id)
	for row in rows:
		ids.append(row.id)
		labels.append("%s  [%s]" % [row.name, row.id])
		_lifetimes.append(row.lifetime)
	status = "%d matching entities. Select one and refresh to capture current playback." % ids.size()
	if same_scope and previous >= 0:
		var index := ids.find(previous)
		if index >= 0 and _lifetimes[index] == lifetime: select(index)

func selected_snapshot() -> Dictionary:
	var scope := context()
	var world := _world(scope)
	if not _same_scope(scope, world): return {"error":"World changed. Refresh and select the entity again."}
	if selected_id < 0: return {"error":"Select an entity first."}
	var source: Dictionary = known_sources(scope, world).get(selected_id, {})
	if not _disclosed(source): return {"error":"Entity left the world or client-known registry. Refresh the list."}
	if not Lifetime.matches(source, selected_lifetime): return {"error":"Entity lifetime changed. Refresh and select it again."}
	if world.desired.has(selected_id):
		var active: Dictionary = world.desired[selected_id].get("object", {})
		if not Lifetime.matches(active, selected_lifetime):
			return {"error":"World and received entity lifetimes differ. Refresh and select it again."}
	var value:=Snapshot.capture(world,selected_id,entity_name(source)) if world.desired.has(selected_id) else {"version":1,"kind":"native-entity-inspection","id":selected_id,"name":entity_name(source),"rendered":false,"admission":"not_in_render_desired","missing_received_fields_stay_unavailable":true}
	value.received_source=source.duplicate(true)
	value.visibility_trace=VisibilityTrace.capture(world,scope.get("registry"),scope.get("camera"),trace_request(world,scope,{"ids":[selected_id]}))
	return value

func trace_request(world: Node,scope: Dictionary,extra: Dictionary={}) -> Dictionary:
	var request:={"post_window":true,"measurement_active":false,"expected_world_instance_id":world.get_instance_id(),"expected_generation":scope.get("generation"),"expected_area_id":VisibilityTrace.property(world,"area_id"),"connection_scope":scope.get("connection")}
	if scope.get("known_objects") is Dictionary:request.known_objects=scope.known_objects
	request.merge(extra,true);return request

func inspect_scenery(point: Vector2) -> void:
	var scope := context()
	var world := _world(scope)
	var camera: Camera3D = scope.get("camera")
	if not is_instance_valid(world) or not is_instance_valid(camera):
		status = "No active world/camera."
		return
	if not _same_scope(scope, world):
		status = "World changed. Refresh and inspect the scenery again."
		return
	var registry = scope.get("registry")
	var start: Vector3
	var end: Vector3
	if is_instance_valid(registry) and registry.alloy_pointer_bound:
		var segment: PackedVector3Array = registry.pointer_segment(camera, point)
		if segment.size() != 2: status="No current world camera segment."; return
		start = segment[0]
		end = segment[1]
	elif world.get_meta(&"alloy_world_output", false):
		status="No active world registry."
		return
	else:
		start = camera.project_ray_origin(point)
		end = start + camera.project_ray_normal(point) * 200.0
	var request:=trace_request(world,scope,{"start":[start.x,start.y,start.z],"end":[end.x,end.y,end.z]})
	var value:=SceneryTrace.capture(world,camera,request)
	note_scenery_hit_interaction(world,value)
	value.kind="native-scenery-inspection";value.at_unix_ms=int(Time.get_unix_time_from_system()*1000)
	write_export(value,"scenery")

func note_scenery_hit_interaction(world: Node,value: Dictionary) -> void:
	var hit: Variant=value.get("hit")
	if not hit is Dictionary or not hit.get("object_id") is int:return
	var source: Dictionary=world.desired.get(hit.object_id,{}).get("object",{})
	if source.is_empty():return
	var received: Dictionary=source.get("replicated",{})
	hit.interaction={
		"object_type":source.get("objectType"),
		"client_area_static":source.get("staticState") is Dictionary,
		"received_useable":received.get("field264"),
		"received_highlight_admission":received.get("nativeHighlightAdmission"),
		"pointer_eligible":Interaction.eligible(source,world.area_id),
	}

func _capture() -> Dictionary:
	var value := selected_snapshot()
	if value.has("error"):
		_clear_selection()
		status = str(value.error)
		return {}
	return value

func select(index: int) -> void:
	_clear_selection()
	if index < 0 or index >= ids.size(): return
	selected_id = ids[index]
	selected_lifetime = _lifetimes[index]
	var value := _capture()
	if value.is_empty(): return
	detail = JSON.stringify(value, "  ")
	can_export = true

func export_selected() -> void:
	var value := _capture()
	if not value.is_empty(): write_export(value, "entity-" + str(selected_id))

func write_export(value: Dictionary,suffix: String) -> void:
	if export_prefix.is_empty(): status="Export location is unavailable."; return
	var path:="%s.%s-%s.json"%[export_prefix,suffix,Time.get_ticks_usec()]
	if FileAccess.file_exists(path): status="Export filename already exists."; return
	var file:=FileAccess.open(path,FileAccess.WRITE)
	if file==null: status="Could not open entity export: "+error_string(FileAccess.get_open_error()); return
	file.store_string(JSON.stringify(value,"  ")); var error:=file.get_error(); file.close()
	if error!=OK: status="Entity export failed: "+error_string(error); return
	last_export=path; detail=JSON.stringify(value,"  "); status="Exported: "+path.get_file()
	if DisplayServer.get_name()!="headless": DisplayServer.clipboard_set(ProjectSettings.globalize_path(path))
