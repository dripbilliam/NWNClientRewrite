extends Node
# Gameplay focus samples and the input registry share the live lamp identities.
# CX receives its own scene lights and selects all rendering and shadow draws.
const Sample=preload("res://systems/native_render/focus_light_sample.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const InputRegistry=preload("res://systems/native_render/native_light_input_registry.gd")
const LightPolicy=preload("res://systems/native_render/native_light_policy.gd")
var world: Node3D
var members: Dictionary={}
var gate:=Sample.new()
var focus:=Vector3.ZERO
var controlled: WeakRef
var area: Dictionary={}
var requested:=false
var closed:=false
var value:=Vector3.ZERO
var samples:=0
var sampled_lights:=0
var excluded_lights:=0
var peak_ms:=0.0
var enhanced_curve := LightPolicy.DEFAULT_CURVE
var member_order_serial:=0
var _input_registry
func _init() -> void:
	configure_input_registry(OS.get_cmdline_user_args())
func configure_input_registry(arguments: PackedStringArray) -> bool:
	if world!=null or not members.is_empty():return false
	if _input_registry!=null:_input_registry.close()
	_input_registry=InputRegistry.new()
	return _input_registry.configure(arguments)
func input_registry_snapshot() -> Dictionary:
	return _input_registry.snapshot()
func _input_registry_failure(reason: String) -> void:
	push_error(reason)
	set_process(false)
func configure(owner: Node3D) -> void:
	if _input_registry.effective=="unavailable":_input_registry_failure(_input_registry.failure);return
	world=owner; world.set_meta("native_focus_light_owner",weakref(self)); process_priority=100
	for light in world.get_tree().get_nodes_in_group("native_original_model_lights"):
		if world.is_ancestor_of(light): register(light)
func set_enhanced_curve(curve: Vector3) -> void:
	if enhanced_curve == curve: return
	enhanced_curve = curve
	for entry in members.values():
		var light = entry.light.get_ref()
		if is_instance_valid(light): light.set_enhanced_curve(curve)

func register(light: Node3D) -> void:
	if closed: return
	var parent:=light.get_parent()
	var source:=parent
	while source!=null and source!=world and not source.get_meta("native_light_source",false): source=source.get_parent()
	var id:=light.get_instance_id(); var order: int
	var existing := members.has(id)
	if existing: order=int(members[id].publication_order)
	else: order=member_order_serial; member_order_serial+=1
	var owner_id:=source.get_instance_id() if source!=null and source!=world else 0
	members[id]={"light":weakref(light),"source":weakref(source) if owner_id!=0 else null,"owner_id":owner_id,
		"publication_order":order}
	light.focus_owner=weakref(self)
	light.set_enhanced_curve(enhanced_curve)
	if _input_registry.effective=="builtin":
		var result: Dictionary=_input_registry.register_light(id,owner_id)
		if result.has("error"):_input_registry_failure(str(result.error))
func unregister(light: Node3D) -> void:
	var id:=light.get_instance_id()
	if not closed and _input_registry.effective=="builtin":
		var result: Dictionary=_input_registry.erase_light(id)
		if result.has("error"):_input_registry_failure(str(result.error))
	members.erase(id)
func set_controlled(owner: Node3D) -> void: controlled=weakref(owner) if is_instance_valid(owner) else null
func set_area(ambient: Array,diffuse: Array) -> void:
	if not area.is_empty() and area.ambient.color==ambient and area.diffuse.color==diffuse: return
	area={"ambient":{"color":ambient.duplicate(),"fade":1.0},"diffuse":{"color":diffuse.duplicate(),"fade":1.0}}
func view_gate() -> bool:
	if closed: return false
	requested=true
	return gate.select(value,is_instance_valid(world) and not closed)
func own_light(actor: Node3D,light: Node3D,source: Node3D) -> bool:
	if actor==null: return false
	if actor==light or actor.is_ancestor_of(light): return true
	var visited: Dictionary={}
	while is_instance_valid(source) and not visited.has(source.get_instance_id()):
		visited[source.get_instance_id()]=true
		var reference: WeakRef=source.get_meta("native_light_anchor") if source.has_meta("native_light_anchor") else null
		var anchor: Node3D=reference.get_ref() if reference!=null else null
		if not is_instance_valid(anchor): return false
		if actor==anchor or actor.is_ancestor_of(anchor): return true
		source=anchor
		while source!=null and source!=world and not source.get_meta("native_light_source",false): source=source.get_parent()
	return false
static func native_point(point: Vector3) -> Array: return [point.x,-point.z,point.y]
func particle_lighting() -> Dictionary:
	# Original RenderEmitter passes no exclusion list. In particular, attached
	# lamps must not use the vision gate's own-character exclusion rule.
	var input: Dictionary=area.duplicate(true); var rows: Array=[]
	var ids: Array=members.keys()
	for id in ids:
		if not members.has(id): continue
		var light: Node3D=members[id].light.get_ref()
		if not is_instance_valid(light) or not light.is_inside_tree() or not light.is_visible_in_tree(): continue
		var properties: Dictionary=light.get_meta("native_model_light_properties",{})
		if properties.is_empty(): continue
		rows.append({"position":native_point(light.global_position),"color":properties.get("color",[0,0,0]),"radius":properties.get("radius",0),"fade":light.get_meta("native_light_fade",1.0)})
	input.lights=rows
	return input
func refresh() -> void:
	if closed or not is_instance_valid(world): return
	var began:=Time.get_ticks_usec(); var actor: Node3D=controlled.get_ref() if controlled!=null else null
	var rows: Array=[]; var excluded: Array=[]
	var ids: Array=members.keys()
	for id in ids:
		if not members.has(id): continue
		var entry: Dictionary=members[id]; var light: Node3D=entry.light.get_ref()
		if not is_instance_valid(light):
			members.erase(id)
			continue
		if not light.is_inside_tree() or not light.is_visible_in_tree(): continue
		var properties: Dictionary=light.get_meta("native_model_light_properties",{})
		if properties.is_empty(): continue
		var source: Node3D=entry.source.get_ref() if entry.source!=null else null
		if own_light(actor,light,source): excluded.append(rows.size())
		rows.append({"position":native_point(light.global_position),"color":properties.get("color",[0,0,0]),"radius":properties.get("radius",0),"fade":light.get_meta("native_light_fade",1.0)})
	var input: Dictionary=area.duplicate(true); input.point=native_point(focus); input.lights=rows; input.excluded=excluded
	value=Sample.sample(input); samples+=1; sampled_lights=rows.size(); excluded_lights=excluded.size()
	var elapsed:=(Time.get_ticks_usec()-began)/1000.0; peak_ms=maxf(peak_ms,elapsed)
	Timing.record("callback_focus_lighting",elapsed); Timing.count("count_focus_sample_lights",sampled_lights)
func _process(_delta: float) -> void:
	if not requested or closed: return
	requested=false; refresh()
func snapshot() -> Dictionary:
	var result: Dictionary={"sample":[value.x,value.y,value.z],"active":gate.active,"samples":samples,
		"lights":sampled_lights,"excluded":excluded_lights,"registered":members.size(),"peak_ms":peak_ms,"closed":closed}
	result.light_input_registry=input_registry_snapshot()
	result.input_registry_class=result.light_input_registry["class"]
	return result
func close() -> void:
	_input_registry.close()
	closed=true; requested=false; members.clear(); controlled=null; set_process(false)
	if is_instance_valid(world) and world.has_meta("native_focus_light_owner"): world.remove_meta("native_focus_light_owner")
func _exit_tree() -> void: close()
