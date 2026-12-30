extends RefCounted
const State=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
var models: Dictionary={}
var closed:=false
const Alpha = preload("res://systems/native_render/visibility/alpha_program.gd")
var disclosure_opacity := 1.0
var _visibility_models: Array = []
var _visibility_models_dirty := false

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
		if disclosure_opacity != 1.0: state.set_disclosure_opacity(disclosure_opacity)
		models[model_index] = state
		_visibility_models_dirty = true
	return true
func set_alpha(value: float,model_indices: Array=[0],gob_flag18: bool=false,colour_shift: bool=true) -> bool:
	if closed or not is_finite(value):return false
	# Attachment propagation is explicit until native child+1c is mapped by the
	# caller. Do not silently apply scope255 to every held/reference model.
	if model_indices.is_empty(): return true
	var selected: Array
	# Only a complete roster in this exact order can take one values()
	# snapshot. Nested writes can replace both the list and its models.
	if model_indices is Array[int] and model_indices.size() == models.size() \
			and model_indices == models.keys() and models.has_all(model_indices):
		selected = models.values()
	else:
		selected = []
		for index in model_indices:
			if not index is int or not models.has(index): return false
			selected.append(models[index])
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
	return _apply_alpha_word(_visibility_models, word, value, false, true)

func _apply_alpha_word(selected: Array, word: int, value: float, gob_flag18: bool, colour_shift: bool) -> bool:
	if not is_finite(value): return false
	for state in selected:
		if closed or not state.apply_alpha_word(word, value, gob_flag18, colour_shift): return false
	return true

func snapshot() -> Dictionary:
	var states: Dictionary={}
	for index in models:states[index]=models[index].snapshot()
	return {"enabled":true,"closed":closed,"models":states}

func set_vector(channel: int,value: Variant,model_indices: Array=[0],request_glow: Variant=null) -> bool:
	if closed or channel<0 or channel>=5 or value!=null and State.vector_input(value)==null:return false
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
	for state in models.values():state.close()
	models.clear()
	_visibility_models = []
	_visibility_models_dirty = false
