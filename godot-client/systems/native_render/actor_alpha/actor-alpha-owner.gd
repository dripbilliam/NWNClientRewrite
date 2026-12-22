extends RefCounted
const Enhanced=preload("res://systems/native_render/native_model_material.gd")
const StandardAlpha=preload("res://systems/native_render/actor_alpha/actor-alpha-standard.gd")
const EnhancedAlpha=preload("res://systems/native_render/actor_alpha/actor-alpha-enhanced.gd")
const State=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const ActorMaterial=preload("res://systems/native_render/actor_program_material.gd")
const Endpoint=preload("res://systems/native_render/actor_alpha/actor-alpha-endpoint.gd")
const Publication=preload("res://systems/native_render/actor_alpha/actor-alpha-publication.gd")
var models: Dictionary={}
var endpoints: Array=[]
var closed:=false
var failure:=""
const Alpha = preload("res://systems/native_render/visibility/alpha_program.gd")
var disclosure_opacity := 1.0
var _visibility_models: Array = []
var _visibility_models_dirty := false
var _visibility_opacity_run := State.OpacityRun.new()
var _visibility_opacity_models: Array[State] = []
var _visibility_opacity_ends := PackedInt32Array()
var _tint_transfer := State.TintTransfer.new()
var _tint_targets: Array[State] = []
var tint_target_snapshots := 0
var visibility_opacity_calls := 0
var visibility_opacity_writes := 0

static func primary_model_indices(pieces: Array) -> Array[int]:
	var result: Array[int]=[]
	for index in pieces.size():
		if primary_model(index, pieces[index]): result.append(index)
	return result

static func primary_model(index: int, piece: Dictionary) -> bool:
	var body_part: Variant = piece.get("partIndex")
	var visual_scope: Variant = piece.get("nativeVisualScope")
	var equipment_slot: Variant = piece.get("equipmentSlot")
	var helmet: bool = equipment_slot is int and equipment_slot == 0 and piece.get("anchor") == "head_g" and piece.get("attachment") == "pq"
	# Native Append puts 0..17 in the primary Gob; robe 18 is a separate
	# attached Gob whose constructor propagate1c is true. The same explicit
	# construction/attachment proof covers cloak, wings, tail, head and Wield.
	# Never infer membership from follow or arbitrary descendant traversal.
	return index == 0 or body_part is int and body_part >= 0 and body_part <= 18 \
		or visual_scope is int and visual_scope in [243, 252, 253, 254] \
		or equipment_slot is int and equipment_slot in [16, 32] or helmet
func begin_model(model_index: int) -> bool:
	if closed or model_index<0:return false
	if not models.has(model_index):
		var state := State.new()
		state.tint_transfer = _tint_transfer
		if disclosure_opacity != 1.0: state.set_disclosure_opacity(disclosure_opacity)
		models[model_index] = state
		_visibility_models_dirty = true
	return true
func enroll(mesh: MeshInstance3D,model_index: int) -> bool:
	if closed or not is_instance_valid(mesh) or model_index<0:return false
	var source: Material=mesh.material_override
	if not source is StandardMaterial3D and not source is Enhanced:failure="Unsupported actor alpha material";return false
	var target: Variant = null
	if source is StandardMaterial3D and source.get_class() == "StandardMaterial3D" and source.get_script() == null:
		target = source.duplicate(false) as StandardMaterial3D
		if target != null:
			target.resource_name = ""
			target.set_script(StandardAlpha)
	if target == null:
		target = EnhancedAlpha.new() if source is Enhanced else StandardAlpha.new()
		Publication.copy_storage(source,target,source.get_script()==Enhanced)
	begin_model(model_index)
	var endpoint:=Endpoint.new();endpoint.configure(mesh);endpoints.append(endpoint)
	target.actor_part_color=source.albedo_color;target.actor_part_emission=source.emission;target.actor_part_emission_enabled=source.emission_enabled;target.actor_part_blended=source.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA
	target.actor_base_transparency=source.transparency
	if source is StandardMaterial3D:target.actor_base_depth_draw=source.depth_draw_mode
	target.actor_alpha_endpoint=endpoint;target.actor_alpha_context=models[model_index]
	mesh.material_override=target
	preload("res://systems/native_render/actor_shadow_mesh.gd").invalidate(mesh)
	target.refresh_actor_alpha();return true
func adopt_rigid_tier(previous: RefCounted, meshes: Array) -> bool:
	if closed or previous==null or previous==self or previous.closed or not models.has(0) or not previous.models.has(0):
		return false
	var materials: Array[Material]=[]
	for mesh: MeshInstance3D in meshes:
		var material:=ActorMaterial.owned_material(mesh)
		if material==null or material.actor_alpha_context!=previous.models[0] or not previous.endpoints.has(material.actor_alpha_endpoint):
			return false
		materials.append(material)
	for material: Material in materials:
		var endpoint: Resource=material.actor_alpha_endpoint
		previous.endpoints.erase(endpoint)
		endpoints.append(endpoint)
		material.actor_alpha_context=models[0]
		material.refresh_actor_alpha()
	return true

func set_alpha(value: float,model_indices: Array=[0],gob_flag18: bool=false,colour_shift: bool=true) -> bool:
	if closed or not is_finite(value):return false
	# Attachment propagation is explicit until native child+1c is mapped by the
	# caller. Do not silently apply scope255 to every held/reference model.
	var selected: Array=[]
	for index in model_indices:
		if not index is int or not models.has(index):return false
		selected.append(models[index])
	if selected.is_empty(): return true
	var word := Alpha.word(value)
	return _apply_alpha_word(selected, word, Alpha.scalar(word), gob_flag18, colour_shift)

# Read the game-owned root state without consulting a rendered mesh.
func root_draw_enabled() -> bool:
	var state: State = models.get(0)
	return not closed and state != null and state.draw_admitted()

func watch_draw_admission(listener: Callable) -> void:
	var state: State = models.get(0)
	if state != null and not state.draw_admission_changed.is_connected(listener):
		state.draw_admission_changed.connect(listener)

func set_disclosure_opacity(value: float) -> bool:
	if closed or models.is_empty() or not is_finite(value): return false
	var opacity := clampf(value, 0.0, 1.0)
	if disclosure_opacity == opacity: return true
	disclosure_opacity = opacity
	for state: State in models.values():
		if closed or disclosure_opacity != opacity or not state.set_disclosure_opacity(opacity): return false
	return not closed and disclosure_opacity == opacity

func set_visibility_fade_word(word: int) -> bool:
	if closed or models.is_empty() or word < 0 or word > Alpha.UINT32_MAX: return false
	if _visibility_models_dirty:
		_visibility_models = models.values()
		_visibility_models_dirty = false
	# One reveal word drives the whole installed entity. If a callback enrolls
	# another model, the next publication takes a fresh ordered roster.
	var value := Alpha.scalar(word)
	if not is_finite(value): return false
	var material_script: Script
	if value >= 0.000001 and value < 1.0 and _visibility_models.size() > 1 and disclosure_opacity == 1.0:
		material_script = State.opacity_material_script()
	if material_script == null:
		return _apply_alpha_word(_visibility_models,word,value,false,true)
	for state: State in _visibility_models:
		if (state.can_stage_visibility_opacity(word) \
				and _visibility_opacity_run.collect(state, material_script, state.revision, state.revision)) \
				or (not _visibility_opacity_models.is_empty() and state.get_script() == State \
				and state.can_defer_visibility_step(word)):
			# Keep zero-width steps in the ordered retry list. A failed native
			# submission may take the ordinary path and change later inputs.
			_visibility_opacity_models.append(state)
			_visibility_opacity_ends.append(_visibility_opacity_run.materials.size())
			continue
		# Do not prepare anything past a Gob that can invoke observers.
		# Its callbacks can change the next Gob's materials or whole actor.
		if not _flush_visibility_opacity(word, value) or closed or not state.apply_alpha_word(word,value):
			return false
	return _flush_visibility_opacity(word, value)

func _flush_visibility_opacity(word: int, value: float) -> bool:
	if _visibility_opacity_models.is_empty(): return true
	var values := _visibility_opacity_run.submit(value, 1)
	if values.is_empty():
		# Discard scratch before entering the ordinary owner. A synchronous
		# callback can publish a replacement roster on the same actor.
		var retry := _visibility_opacity_models
		_visibility_opacity_models = []
		_visibility_opacity_ends.clear()
		_visibility_opacity_run.materials.clear()
		return _apply_alpha_word(retry,word,value,false,true)
	var first := 0
	for at in _visibility_opacity_models.size():
		var state := _visibility_opacity_models[at]
		var end := _visibility_opacity_ends[at]
		if end == first:
			# Exact stock no-op or empty model without a signal listener.
			# Preserve its normal state transition and leave batch counts alone.
			state.apply_alpha_word(word, value)
			continue
		state.commit_unobserved_visibility_opacity(word,value)
		for index in range(first,end):
			_visibility_opacity_run.materials[index].commit_actor_opacity_run(values[index],state.revision)
		first = end
	visibility_opacity_calls += 1
	visibility_opacity_writes += values.size()
	_visibility_opacity_models.clear()
	_visibility_opacity_ends.clear()
	_visibility_opacity_run.materials.clear()
	return true

func _apply_alpha_word(selected: Array, word: int, value: float, gob_flag18: bool, colour_shift: bool) -> bool:
	if not is_finite(value): return false
	for state in selected:
		if closed or not state.apply_alpha_word(word, value, gob_flag18, colour_shift): return false
	return true

func snapshot() -> Dictionary:
	var states: Dictionary={}
	for index in models:states[index]=models[index].snapshot()
	return {"enabled":true,"closed":closed,"models":states,"endpoints":endpoints.size(),"failure":failure,"visibility_opacity_calls":visibility_opacity_calls,"visibility_opacity_writes":visibility_opacity_writes,"attachment_propagation":"explicit model list; native child flag mapping pending","generic_static_support":false}
func set_vector(channel: int,value: Variant,model_indices: Array=[0],request_glow: Variant=null) -> bool:
	if closed or channel<0 or channel>=5 or value!=null and State.vector_input(value)==null:return false
	# The same actor usually receives several slot-3 writes per frame. Preserve
	# the caller's explicit order, including duplicates. Neither the index
	# array nor the model dictionary is immutable, even across nested writes.
	if channel == 3 and value is Vector3 and request_glow is bool and request_glow:
		if _tint_targets_match(model_indices):
			return _publish_tint(_tint_targets, value)
		var targets: Array[State] = []
		for index in model_indices:
			if not index is int: return false
			var target: Variant = models.get(index)
			if not target is State:
				return _publish_vector(channel, value, model_indices, request_glow)
			targets.append(target)
		# Replace the snapshot, never edit one an interrupted call still owns.
		_tint_targets = targets
		tint_target_snapshots += 1
		return _publish_tint(targets, value)
	return _publish_vector(channel, value, model_indices, request_glow)

func _tint_targets_match(indices: Array) -> bool:
	if indices.size() != _tint_targets.size(): return false
	for at in indices.size():
		var index: Variant = indices[at]
		if not index is int or models.get(index) != _tint_targets[at]: return false
	return true

func _publish_tint(targets: Array[State], value: Vector3) -> bool:
	for state in targets:
		if closed: return false
		if state.get_script() == State:
			if not state._set_validated_effect_tint(value): return false
		elif not state.set_vector(3, value, true):
			return false
	return true

func _publish_vector(channel: int,value: Variant,model_indices: Array,request_glow: Variant) -> bool:
	var selected: Array=[]
	for index in model_indices:
		if not index is int or not models.has(index):return false
		selected.append(models[index])
	for state in selected:
		if closed or not state.set_vector(channel,value,request_glow):return false
	return true
func set_presentation_draw_enabled(value: bool,model_indices: Array=[0]) -> bool:
	if closed:return false
	var selected: Array=[]
	for index in model_indices:
		if not index is int or not models.has(index):return false
		selected.append(models[index])
	for state in selected:
		if closed or not state.set_presentation_draw_enabled(value):return false
	return true
func close() -> void:
	if closed:return
	closed=true
	for endpoint in endpoints:endpoint.close()
	for state in models.values():state.close()
	endpoints.clear();models.clear()
	_tint_targets = []
	_visibility_models = []
	_visibility_models_dirty = false
