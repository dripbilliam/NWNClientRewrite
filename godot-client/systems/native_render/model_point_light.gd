extends OmniLight3D
const Policy=preload("res://systems/native_render/native_light_policy.gd")
const Palette=preload("res://systems/native_render/native_light_palette.gd")
var native_slot:=-1
var native_state: Dictionary={}
var native_properties: Dictionary={}
var native_properties_revision:=0
var animation_cached:=false
var animation_color: Color
var animation_values: Vector4
var animation_publications:=0
var focus_owner: WeakRef
var native_admitted:=true
var native_fade:=1.0
var enhanced_curve := Policy.DEFAULT_CURVE
var focused_fixture := false
# The normal path retains Godot lighting. Opt-in native materials use verified
# enhanced radius/color/falloff and ambient-only response, with Godot shadows.
# The separately selected history owner publishes admission/fade here; lens
# flares and native static vertex baking remain separate owners.
func configure(properties: Dictionary,preserve_selected_shadow: bool=false) -> void:
	var previous_range:=float(native_state.get("range",0))
	var changed:=native_properties!=properties
	animation_cached=false
	var color_value: Variant=properties.get("color",[1.0,1.0,1.0])
	if not color_value is Array or color_value.size()<3: color_value=[1.0,1.0,1.0]
	var radius:=maxf(0,float(properties.get("radius",0))); var multiplier:=maxf(0,float(properties.get("multiplier",1)))
	var final_color:=Color(color_value[0],color_value[1],color_value[2])
	var final_range:=maxf(0.01,radius)
	var final_energy:=multiplier
	var final_attenuation:=1.0
	var final_specular:=0.5
	var final_visible:=radius>0 and multiplier>0
	if get_meta("native_enhanced_light",false) and (not is_inside_tree() or native_slot>=0):
		native_state=Policy.point(properties,enhanced_curve.x,enhanced_curve.y,enhanced_curve.z,native_fade)
		var rgb: Vector3=native_state.color
		final_color=Color(rgb.x,rgb.y,rgb.z).linear_to_srgb()
		final_energy=1.0
		if focused_fixture and not native_state.ambient and radius > 0.0 and radius < 1000.0:
			var source := Vector3(color_value[0], color_value[1], color_value[2])
			var peak := maxf(source.x, maxf(source.y, source.z))
			if source.is_finite() and peak > 1.0:
				# Keep overbright fixture energy in the local pool instead of extra reach.
				native_state.range /= sqrt(peak)
				final_energy = 1.0 + 0.5 * (minf(peak, 2.0) - 1.0)
		final_range=maxf(0.01,native_state.range)
		final_attenuation=0.0
		final_specular=float(native_slot+32)*0.5 if native_slot>=0 else light_specular
		final_visible=bool(native_state.enabled)
	else:
		native_state.clear()
	# Transient radius and shadow writes invalidate renderer pairings even when
	# this publication changes only the lamp's fade or color.
	if light_color!=final_color: light_color=final_color
	if light_energy!=final_energy: light_energy=final_energy
	if omni_range!=final_range: omni_range=final_range
	if omni_attenuation!=final_attenuation: omni_attenuation=final_attenuation
	if light_specular!=final_specular: light_specular=final_specular
	if native_slot>=0 and not native_state.is_empty(): Palette.update(native_slot,global_position,native_state)
	visible=final_visible and native_admitted
	var shadow_requested:=float(properties.get("shadow",0))>0 and float(properties.get("ambientonly",0))==0
	var final_shadow:=preserve_selected_shadow and shadow_enabled and shadow_requested
	if shadow_enabled!=final_shadow: shadow_enabled=final_shadow
	# Slot fades change rendered RGB, not the authored history inputs. Keep the
	# immutable property snapshot/revision until a real source publication changes.
	if changed:
		native_properties=properties.duplicate(true); native_properties_revision+=1
		set_meta("native_model_light_properties",native_properties)
	set_meta("native_shadow_requested",shadow_requested)
	if changed or previous_range!=float(native_state.get("range",0)): _history_input_changed()
func set_native_light_priority(priority: int) -> void:
	if int(get_meta("native_light_priority",0))==priority: return
	set_meta("native_light_priority",priority)
	_history_input_changed()
func _history_input_changed() -> void:
	var owner=focus_owner.get_ref() if focus_owner!=null else null
	if is_instance_valid(owner): owner.mark_light_input_changed(get_instance_id())
func apply_native_admission(admitted: bool,fade: float) -> void:
	if native_admitted==admitted and native_fade==fade: return
	native_admitted=admitted; native_fade=fade; set_meta("native_light_fade",fade)
	configure(get_meta("native_model_light_properties",{}),true)

func set_focused_fixture(enabled: bool) -> void:
	if focused_fixture == enabled:
		return
	focused_fixture = enabled
	if not native_properties.is_empty() and get_meta("native_enhanced_light", false):
		var cached_animation := animation_cached
		configure(native_properties, true)
		animation_cached = cached_animation

func set_enhanced_curve(curve: Vector3) -> void:
	if not get_meta("native_enhanced_light",false) or enhanced_curve == curve:
		return
	enhanced_curve = curve
	if native_slot < 0:
		return
	var cached_animation := animation_cached
	configure(native_properties,true)
	animation_cached = cached_animation
func publish_native_light(color_value: Color,radius: float,shadow_radius: float,vertical: float,multiplier: float) -> void:
	var values:=Vector4(radius,shadow_radius,vertical,multiplier)
	if animation_cached and color_value==animation_color and values==animation_values: return
	var properties: Dictionary=get_meta("native_model_light_properties",{}).duplicate(true)
	properties.merge({"color":[color_value.r,color_value.g,color_value.b],"radius":radius,"shadowradius":shadow_radius,"verticaldisplacement":vertical,"multiplier":multiplier},true)
	# Animation changes lamp values, not the separate shadow-selection owner.
	configure(properties,true)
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
	if get_meta("native_enhanced_light",false):
		native_slot=Palette.acquire(self); set_notify_transform(true)
		configure(get_meta("native_model_light_properties",{}))
func _notification(what: int) -> void:
	if what!=NOTIFICATION_TRANSFORM_CHANGED or not is_inside_tree(): return
	if native_slot>=0 and not native_state.is_empty(): Palette.update(native_slot,global_position,native_state)
	_history_input_changed()
func _exit_tree() -> void:
	var owner=focus_owner.get_ref() if focus_owner!=null else null
	if is_instance_valid(owner): owner.unregister(self)
	focus_owner=null
	if native_slot>=0: Palette.release(native_slot); native_slot=-1
