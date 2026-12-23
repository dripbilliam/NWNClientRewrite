extends Node3D
# Retain animated model facts for the backend. This node has no render resource.
var native_properties: Dictionary = {}
var animation_cached:=false
var animation_color: Color
var animation_values: Vector4
var animation_publications:=0
var focus_owner: WeakRef
func configure(properties: Dictionary) -> void:
	animation_cached = false
	if native_properties != properties:
		native_properties = properties.duplicate(true)
		set_meta("native_model_light_properties", native_properties)
	visible = float(properties.get("radius", 0)) > 0 and float(properties.get("multiplier", 1)) > 0


func publish_native_light(color_value: Color,radius: float,shadow_radius: float,vertical: float,multiplier: float) -> void:
	var values:=Vector4(radius,shadow_radius,vertical,multiplier)
	if animation_cached and color_value==animation_color and values==animation_values: return
	var properties: Dictionary=get_meta("native_model_light_properties",{}).duplicate(true)
	properties.merge({"color":[color_value.r,color_value.g,color_value.b],"radius":radius,"shadowradius":shadow_radius,"verticaldisplacement":vertical,"multiplier":multiplier},true)
	configure(properties)
	animation_color=color_value; animation_values=values; animation_cached=true; animation_publications+=1
func _enter_tree() -> void:
	add_to_group("native_original_model_lights")
	var ancestor:=get_parent()
	while ancestor!=null:
		var reference: WeakRef=ancestor.get_meta("native_focus_light_owner") if ancestor.has_meta("native_focus_light_owner") else null
		if reference!=null:
			var owner=reference.get_ref()
			if is_instance_valid(owner):
				focus_owner=reference
				owner.register(self)
			break
		ancestor=ancestor.get_parent()
func _exit_tree() -> void:
	var owner=focus_owner.get_ref() if focus_owner!=null else null
	if is_instance_valid(owner): owner.unregister(self)
	focus_owner=null
