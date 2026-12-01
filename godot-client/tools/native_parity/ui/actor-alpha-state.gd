extends Resource
# One model/Gob's renderer alpha. No server state or animation clock is owned.
signal highlight_state_changed
signal scene_glow_membership_changed
var alpha:=1.0
var alpha_word:=PackedFloat32Array([1.0])
var gob_flag18:=false
var colour_shift_active:=true
var multiplications: int:
	get:return int(gob_flag18)+int(colour_shift_active)
var revision:=0
var closed:=false
var presentation_draw_enabled:=true
var vector_active:=PackedByteArray([0,0,0,0,0])
var vectors:=PackedVector3Array([Vector3.ONE,Vector3.ONE,Vector3.ONE,Vector3.ONE,Vector3.ONE])
var selected_vector:=Vector3.ONE
var scene_glow_member:=false
var scene_glow_rgb:=Vector3.ZERO
var _vector_glow:=PackedByteArray([0,0,0,0,0])
var _selected_slot:=-1
var selected_emission:=Vector3.ZERO
var plain:=true
var materials: Dictionary={}
func register_material(value: Material) -> void:
	if not closed:materials[value.get_instance_id()]=weakref(value)
func unregister_material(value: Material) -> void:
	materials.erase(value.get_instance_id())
func set_alpha(value: float,flag18: bool=false,colour_shift: bool=true) -> bool:
	if closed or not is_finite(value):return false
	var word:=PackedFloat32Array([value])
	if not is_finite(word[0]):return false
	if word.to_byte_array()==alpha_word.to_byte_array() and gob_flag18==flag18 and colour_shift_active==colour_shift:return true
	alpha_word=word;alpha=word[0];gob_flag18=flag18;colour_shift_active=colour_shift;revision+=1
	return publish()
static func vector_input(value: Variant) -> Variant:
	if value is Vector3:return value if value.is_finite() else null
	if not value is Array or value.size()!=3:return null
	for component in value:
		if not (component is int or component is float) or not is_finite(float(component)):return null
	var result:=Vector3(value[0],value[1],value[2]);return result if result.is_finite() else null
func set_vector(channel: int,value: Variant,request_glow: Variant=null) -> bool:
	if closed or channel<0 or channel>=5:return false
	var old_slot:=_selected_slot
	var old_member:=scene_glow_member
	var old_rgb:=scene_glow_rgb
	var rgb_changed:=false
	if value==null:
		if vector_active[channel]==0:return true
		vector_active[channel]=0
		_vector_glow[channel]=0
	else:
		var decoded=vector_input(value)
		if decoded==null:return false
		var glow:=int(channel in [1,2] if request_glow==null else bool(request_glow))
		var prior: Vector3=vectors[channel]
		rgb_changed=decoded!=prior
		if not rgb_changed:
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
	_selected_slot=-1
	for index in 5:
		if vector_active[index]!=0:
			_selected_slot=index
			break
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
		revision+=1
		if not publish():return false
	elif old_member!=scene_glow_member or old_rgb!=scene_glow_rgb:
		highlight_state_changed.emit()
	if not closed and old_member!=scene_glow_member:scene_glow_membership_changed.emit()
	return not closed
func set_presentation_draw_enabled(value: bool) -> bool:
	if closed:return false
	if presentation_draw_enabled==value:return true
	presentation_draw_enabled=value;revision+=1;return publish()
func publish() -> bool:
	plain=alpha==1.0 and presentation_draw_enabled and not vector_active.has(1)
	# Changes are sparse and explicit; no per-frame scene/world scan. A strong
	# local retains each Resource through synchronous setter callbacks.
	for id in materials.keys():
		var material=materials.get(id).get_ref() if materials.has(id) else null
		if not is_instance_valid(material) or material.get_instance_id()!=id:materials.erase(id);continue
		material.refresh_actor_alpha()
		if closed:break
	if not closed:highlight_state_changed.emit()
	return not closed
func snapshot() -> Dictionary:
	return {"alpha":alpha,"gob_flag18":gob_flag18,"colour_shift_active":colour_shift_active,"multiplications":multiplications,"revision":revision,"closed":closed,"registered_materials":materials.size(),"presentation_draw_enabled":presentation_draw_enabled,"vector_active":Array(vector_active),"vectors":Array(vectors),"selected_vector":selected_vector,"selected_emission":selected_emission,"scene_glow_member":scene_glow_member,"scene_glow_rgb":scene_glow_rgb,"scene_glow_slots":Array(_vector_glow)}
func close() -> void:
	if closed:return
	closed=true;plain=false;revision+=1;materials.clear()
	var was_member:=scene_glow_member
	scene_glow_member=false;scene_glow_rgb=Vector3.ZERO
	highlight_state_changed.emit()
	if was_member:scene_glow_membership_changed.emit()
