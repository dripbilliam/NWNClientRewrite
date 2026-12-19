extends Resource
const Alpha = preload("res://systems/native_render/visibility/alpha_program.gd")
const OPACITY_KERNEL := &"NwnParticleKernel"
const OPACITY_PUBLISH := &"actor_opacity_publish_run"
const ENHANCED_ALPHA_PATH := "res://systems/native_render/actor_alpha/actor-alpha-enhanced.gd"
# One model/Gob's renderer alpha. No server state or animation clock is owned.
signal draw_admission_changed
var _draw_admitted := true
signal highlight_state_changed
signal scene_glow_membership_changed
var alpha:=1.0
var alpha_word := 0x3f800000
var gob_flag18:=false
var colour_shift_active:=true
var multiplications: int:
	get:return int(gob_flag18)+int(colour_shift_active)
var revision:=0
var closed:=false
var presentation_draw_enabled:=true
var disclosure_opacity := 1.0
var vector_active:=PackedByteArray([0,0,0,0,0])
var vectors:=PackedVector3Array([Vector3.ONE,Vector3.ONE,Vector3.ONE,Vector3.ONE,Vector3.ONE])
var selected_vector:=Vector3.ONE
var scene_glow_member:=false
var scene_glow_rgb:=Vector3.ZERO
var _vector_glow:=PackedByteArray([0,0,0,0,0])
var _selected_slot:=-1
var selected_emission:=Vector3.ZERO
var selection_style_mode := 0
var selection_outline_drawn := false
var selection_outline_hulls: RefCounted
var plain:=true
var materials: Dictionary={}
# RefreshHilite (0x140966170) sends the winning colour through the Gob.
# Parts on the same actor often have identical authored RGB. Share only
# the last numeric conversion, never a material, a binding or a phase.
class TintTransfer:
	var tint := Vector3.ZERO
	var part := Color.WHITE
	var emission := Color.BLACK
	var diffuse := Color.WHITE
	var linear_diffuse := Vector3.ZERO
	var linear_emission := Vector3.ZERO
	var conversions := 0

var tint_transfer: TintTransfer
var native_opacity_batches := 0
var _opacity_run := OpacityRun.new()
static var _enhanced_alpha_script: WeakRef
static var _native_opacity_available := false
class OpacityRun:
	var ids := PackedInt64Array()
	var parts := PackedFloat32Array()
	var materials: Array[Material] = []

	func collect(model: Resource, material_script: Script, previous: int, generation: int) -> bool:
		# Collection borrows the exact model and material owners. The admitted
		# reads below cannot run observers or change this model's inputs.
		if model.revision != generation: return false
		# The scalar opacity setter can retain a completed slot-3 publication.
		# Owner staging visits before the revision bump, local runs after it.
		var tinted: bool = model.selected_emission != Vector3.ZERO
		if tinted and (model._selected_slot != 3 or model.selected_vector != model.selected_emission \
				or model.closed or model.selection_outline_drawn or model.disclosure_opacity != 1.0 \
				or model.gob_flag18 or not model.colour_shift_active or model.alpha <= 0.0 or model.alpha >= 1.0 \
				or previous < 0 or (generation != previous and generation != previous + 1)):
			return false
		var enrolled: Dictionary = model.materials
		var desired_draw: bool = model.presentation_draw_enabled
		var start := materials.size()
		var count := start + enrolled.size()
		if ids.size() < count:
			ids.resize(count)
			parts.resize(count)
		var index := start
		for id in enrolled:
			var material: Material = enrolled[id].get_ref()
			var part := -1.0
			# The setter addresses the key. The CPU commit uses the WeakRef.
			# Require the same material for both, as in the scalar publisher.
			if is_instance_valid(material) and material.get_instance_id() == id and material.get_script() == material_script:
				part = material.prepare_actor_opacity_run(model, previous, desired_draw, tinted)
			if part < 0.0:
				materials.resize(start)
				return false
			materials.append(material)
			ids[index] = id
			parts[index] = part
			index += 1
		return index > start

	func submit(value: float, multiplier_count: int) -> PackedFloat32Array:
		var count := materials.size()
		if count < 2: return PackedFloat32Array()
		if ids.size() != count:
			ids.resize(count)
			parts.resize(count)
		# The pinned ShaderMaterial setter has no synchronous script/resource
		# callbacks. No collected row performs a mesh visibility change.
		var result: Variant = ClassDB.class_call_static(OPACITY_KERNEL, OPACITY_PUBLISH, ids, parts, value, multiplier_count)
		return result if result is PackedFloat32Array and result.size() == count else PackedFloat32Array()

static func opacity_material_script() -> Script:
	if not _native_opacity_available:
		if not ClassDB.class_exists(OPACITY_KERNEL) or not ClassDB.class_has_method(OPACITY_KERNEL, OPACITY_PUBLISH): return null
		_native_opacity_available = true
	var material_script: Script = _enhanced_alpha_script.get_ref() if _enhanced_alpha_script != null else null
	if material_script == null:
		material_script = load(ENHANCED_ALPHA_PATH)
		_enhanced_alpha_script = weakref(material_script)
	return material_script

func register_material(value: Material) -> void:
	if not closed:materials[value.get_instance_id()]=weakref(value)
func unregister_material(value: Material) -> void:
	materials.erase(value.get_instance_id())
func set_alpha(value: float,flag18: bool=false,colour_shift: bool=true) -> bool:
	if closed or not is_finite(value):return false
	var word := Alpha.word(value)
	return apply_alpha_word(word, Alpha.scalar(word), flag18, colour_shift)

func apply_alpha_word(word: int, value: float, flag18: bool = false, colour_shift: bool = true) -> bool:
	if closed or not is_finite(value): return false
	if word == alpha_word and gob_flag18 == flag18 and colour_shift_active == colour_shift: return true
	var previous_generation := revision if alpha > 0.0 and alpha < 1.0 and value > 0.0 and value < 1.0 \
			and gob_flag18 == flag18 and colour_shift_active == colour_shift else -1
	alpha_word = word
	alpha = value
	gob_flag18 = flag18
	colour_shift_active = colour_shift
	revision += 1
	return publish(previous_generation)
static func vector_input(value: Variant) -> Variant:
	if value is Vector3:return value if value.is_finite() else null
	if not value is Array or value.size()!=3:return null
	for component in value:
		if not (component is int or component is float) or not is_finite(float(component)):return null
	var result:=Vector3(value[0],value[1],value[2]);return result if result.is_finite() else null
func set_vector(channel: int,value: Variant,request_glow: Variant=null) -> bool:
	if closed or channel<0 or channel>=5:return false
	if channel == 3 and request_glow is bool and request_glow and value is Vector3 and value.is_finite():
		return _set_validated_effect_tint(value)
	return _set_vector(channel, value, request_glow)

# The actor layer already validated the shared RGB. Slot priority, closure
# and signals are still per model and can change during a preceding write.
func _set_validated_effect_tint(value: Vector3) -> bool:
	if closed: return false
	# An already winning glow keeps its slot and membership on an RGB tick.
	# Equal values take the regular path for signed-zero comparisons.
	if _selected_slot == 3 and _vector_glow[3] and value != vectors[3]:
		vectors[3] = value
		selected_vector = value
		selected_emission = value
		scene_glow_rgb = value
		var previous := revision
		revision += 1
		return publish(-1, previous if value != Vector3.ZERO else -1)
	return _set_vector(3, value, true)

func _set_vector(channel: int,value: Variant,request_glow: Variant) -> bool:
	var old_slot:=_selected_slot
	var old_member:=scene_glow_member
	var old_rgb:=scene_glow_rgb
	var rgb_changed:=false
	if value==null:
		if vector_active[channel]==0:return true
		vector_active[channel]=0
		_vector_glow[channel]=0
	else:
		var decoded: Variant = value if value is Vector3 and value.is_finite() else vector_input(value)
		if decoded==null:return false
		var glow:=int((channel == 1 or channel == 2) if request_glow==null else bool(request_glow))
		var prior: Vector3=vectors[channel]
		rgb_changed=decoded!=prior
		if not rgb_changed and (prior.x == 0.0 or prior.y == 0.0 or prior.z == 0.0):
			# Equal float values can still differ in their stored signed-zero bits.
			var words:=PackedFloat32Array([decoded.x,decoded.y,decoded.z])
			rgb_changed=words.to_byte_array()!=PackedFloat32Array([prior.x,prior.y,prior.z]).to_byte_array()
		if vector_active[channel]!=0 and not rgb_changed and _vector_glow[channel]==glow:return true
		vectors[channel]=decoded
		vector_active[channel]=1
		_vector_glow[channel]=glow
	# A lower-priority write owns its slot, but cannot change the current
	# Gob tint, retained Scene entry, or material publication.
	if old_slot>=0 and old_slot<channel:return true
	# Higher-priority slots were ruled out above. A live write wins
	# immediately. Only removal needs to find the next active channel.
	_selected_slot = channel if value != null else vector_active.find(1)
	selected_vector=Vector3.ONE if _selected_slot<0 else vectors[_selected_slot]
	selected_emission=Vector3.ZERO if _selected_slot<0 else vectors[_selected_slot]
	# RefreshHilite retains the Scene RGB when the winning slot does not
	# request glow. Only the absence of all active slots removes the member.
	if _selected_slot<0:
		scene_glow_member=false
		scene_glow_rgb=Vector3.ZERO
	elif _vector_glow[_selected_slot]!=0:
		scene_glow_member=true
		scene_glow_rgb=selected_vector
	if old_slot!=_selected_slot or _selected_slot==channel and rgb_changed:
		var previous_effect_rgb := revision if old_slot == 3 and _selected_slot == 3 and selected_emission != Vector3.ZERO else -1
		revision+=1
		if not publish(-1, previous_effect_rgb):return false
	elif old_member!=scene_glow_member or old_rgb!=scene_glow_rgb:
		highlight_state_changed.emit()
	if not closed and old_member!=scene_glow_member:scene_glow_membership_changed.emit()
	return not closed
func selection_style() -> int:
	return selection_style_mode if _selected_slot == 1 or _selected_slot == 2 else 0

func selection_outline_channel() -> int:
	return _selected_slot if selection_style() == 1 else -1

func set_selection_style(value: int, hulls: RefCounted = null) -> bool:
	if closed or (selection_style_mode == value and selection_outline_hulls == hulls): return not closed
	selection_style_mode = value
	selection_outline_hulls = hulls
	if _selected_slot == 1 or _selected_slot == 2:
		revision += 1
		return publish()
	return true

func set_disclosure_opacity(value: float) -> bool:
	if closed: return false
	if disclosure_opacity == value: return true
	var previous_generation := revision if disclosure_opacity > 0.0 and disclosure_opacity < 1.0 and value > 0.0 and value < 1.0 else -1
	disclosure_opacity = value
	revision += 1
	return publish(previous_generation)

func set_presentation_draw_enabled(value: bool) -> bool:
	if closed:return false
	if presentation_draw_enabled==value:return true
	presentation_draw_enabled=value;revision+=1;return publish()
func can_stage_visibility_opacity(word: int) -> bool:
	return not closed and alpha > 0.0 and alpha < 1.0 and alpha_word != word \
		and not gob_flag18 and colour_shift_active and not materials.is_empty() \
		and not has_connections(&"highlight_state_changed")

func can_defer_visibility_step(word: int) -> bool:
	# apply_alpha_word returns before publishing for an exact no-op. A
	# changing empty model still updates its revision and may notify listeners.
	return not closed and ((alpha_word == word and not gob_flag18 and colour_shift_active) \
		or (materials.is_empty() and not has_connections(&"highlight_state_changed")))

func commit_unobserved_visibility_opacity(word: int, value: float) -> void:
	alpha_word = word
	alpha = value
	plain = false
	revision += 1
	native_opacity_batches += 1

func _publish_native_opacity(previous_generation: int) -> bool:
	# Below this bound an admitted material product could still round to zero.
	if previous_generation < 0 or alpha < 0.000001 or materials.size() < 2 or disclosure_opacity != 1.0: return false
	var material_script := opacity_material_script()
	if material_script == null or not _opacity_run.collect(self, material_script, previous_generation, revision): return false
	var values := _opacity_run.submit(alpha, multiplications)
	if values.is_empty(): return false
	for at in values.size():
		_opacity_run.materials[at].commit_actor_opacity_run(values[at],revision)
	native_opacity_batches += 1
	return true

func draw_admitted() -> bool:
	return not closed and presentation_draw_enabled and alpha > 0.0 and disclosure_opacity > 0.0

func publish(previous_generation: int = -1, previous_effect_rgb: int = -1) -> bool:
	# An opacity step inside the visible range does not change ownership.
	var admitted := draw_admitted()
	if admitted != _draw_admitted:
		_draw_admitted = admitted
		draw_admission_changed.emit()
	plain=alpha==1.0 and presentation_draw_enabled and disclosure_opacity==1.0 and not vector_active.has(1)
	if previous_generation >= 0 and materials.size() >= 2:
		var published := _publish_native_opacity(previous_generation)
		_opacity_run.materials.clear()
		if published:
			highlight_state_changed.emit()
			return not closed
	selection_outline_drawn = false
	# Empty and single-surface models need no allocation. Multiple surfaces
	# need a fresh ordered snapshot because a callback may rebind a sibling.
	var direct := materials.size() <= 1
	for id in materials if direct else materials.keys():
		var reference: WeakRef = materials.get(id)
		var material = reference.get_ref() if reference != null else null
		if not is_instance_valid(material) or material.get_instance_id()!=id:
			materials.erase(id)
			if direct: break
			continue
		if previous_effect_rgb >= 0 and material.has_method(&"refresh_actor_effect_rgb"):
			material.refresh_actor_effect_rgb(previous_effect_rgb)
		elif previous_generation >= 0 and material.has_method(&"refresh_actor_opacity"):
			material.refresh_actor_opacity(previous_generation)
		else:
			material.refresh_actor_alpha()
		if direct or closed:break
	if not closed:highlight_state_changed.emit()
	return not closed
func snapshot() -> Dictionary:
	return {"alpha":alpha,"gob_flag18":gob_flag18,"colour_shift_active":colour_shift_active,"multiplications":multiplications,"disclosure_opacity":disclosure_opacity,"revision":revision,"closed":closed,"registered_materials":materials.size(),"presentation_draw_enabled":presentation_draw_enabled,"vector_active":Array(vector_active),"vectors":Array(vectors),"selected_vector":selected_vector,"selected_emission":selected_emission,"scene_glow_member":scene_glow_member,"scene_glow_rgb":scene_glow_rgb,"scene_glow_slots":Array(_vector_glow)}
func close() -> void:
	if closed:return
	closed=true;plain=false;revision+=1
	if selection_outline_hulls != null:
		for reference: WeakRef in materials.values():
			var material: Variant = reference.get_ref()
			if is_instance_valid(material) and material.has_method("clear_selection_hull"):
				material.clear_selection_hull()
	selection_outline_hulls = null
	materials.clear()
	var was_member:=scene_glow_member
	scene_glow_member=false;scene_glow_rgb=Vector3.ZERO
	highlight_state_changed.emit()
	if was_member:scene_glow_membership_changed.emit()
