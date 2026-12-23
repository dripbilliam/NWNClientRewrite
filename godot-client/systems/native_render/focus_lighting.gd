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
func configure(owner: Node3D) -> void:
	world=owner; world.set_meta("native_focus_light_owner",weakref(self))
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


func snapshot() -> Dictionary:
	return {"sample":[value.x,value.y,value.z],"active":gate.active,"samples":samples,
		"sample_valid":sample_valid,"excluded_effect":excluded_effect,"closed":closed}
func close() -> void:
	closed=true; requested=false; members.clear(); controlled=null
	sample_valid=false; gate.active=false; excluded_effect=0
	if is_instance_valid(world) and world.has_meta("native_focus_light_owner"): world.remove_meta("native_focus_light_owner")
func _exit_tree() -> void: close()
