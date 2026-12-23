extends Node
# Authored world facts for gameplay effects. CX owns the scene lights.
const Sample=preload("res://systems/native_render/focus_light_sample.gd")
const LightPolicy=preload("res://systems/native_render/native_light_policy.gd")
var world: Node3D
var members: Dictionary={}
var gate:=Sample.new()
var sample_valid := false
var controlled: WeakRef
var area: Dictionary={}
var requested:=false
var closed:=false
var value:=Vector3.ZERO
var samples:=0
var excluded_effect := 0
var enhanced_curve := LightPolicy.DEFAULT_CURVE
var member_order_serial:=0
func configure(owner: Node3D) -> void:
	world=owner; world.set_meta("native_focus_light_owner",weakref(self))
	for light in world.get_tree().get_nodes_in_group("native_original_model_lights"):
		if world.is_ancestor_of(light): register(light)
func register(light: Node3D) -> void:
	if closed: return
	var id:=light.get_instance_id(); var order: int
	var existing := members.has(id)
	if existing: order=int(members[id].publication_order)
	else: order=member_order_serial; member_order_serial+=1
	members[id]={"light":weakref(light),"publication_order":order}
	light.focus_owner=weakref(self)
func unregister(light: Node3D) -> void:
	var id:=light.get_instance_id()
	members.erase(id)
func set_area(ambient: Array,diffuse: Array) -> void:
	if not area.is_empty() and area.ambient.color==ambient and area.diffuse.color==diffuse: return
	area={"ambient":{"color":ambient.duplicate(),"fade":1.0},"diffuse":{"color":diffuse.duplicate(),"fade":1.0}}
# The gameplay decision uses the last complete CX scene, never an estimate
# from local helper nodes or the previous controlled character.
func view_gate(actor: Node3D) -> bool:
	if closed or not is_instance_valid(actor): return false
	if controlled == null or controlled.get_ref() != actor:
		controlled = weakref(actor)
		gate.active = false
		sample_valid = false
		excluded_effect = 0
	requested = true
	return gate.select(value, sample_valid)

func accept_focus(actor: Node3D, color: Vector3, effect: int) -> bool:
	if closed or not requested or not is_instance_valid(actor) or controlled == null \
			or controlled.get_ref() != actor or not color.is_finite():
		return false
	requested = false
	sample_valid = true
	value = color
	excluded_effect = effect
	samples += 1
	return true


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
func snapshot() -> Dictionary:
	return {"sample":[value.x,value.y,value.z],"active":gate.active,"samples":samples,
		"sample_valid":sample_valid,"excluded_effect":excluded_effect,"registered":members.size(),"closed":closed}
func close() -> void:
	closed=true; requested=false; members.clear(); controlled=null
	sample_valid=false; gate.active=false; excluded_effect=0
	if is_instance_valid(world) and world.has_meta("native_focus_light_owner"): world.remove_meta("native_focus_light_owner")
func _exit_tree() -> void: close()
