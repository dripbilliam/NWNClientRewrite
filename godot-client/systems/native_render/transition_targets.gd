extends Node3D
# Trigger surfaces, separate from the model streaming registry.
# Walking into the received polygon lets the original server activate travel.
const Policy=preload("res://systems/native_interaction_policy.gd")
const Surface=preload("res://systems/native_data/transition_surface.gd")
signal alloy_failed(reason: String)
var _alloy_generation := -1
var registry
var area_id:=-1
var objects: Dictionary={}
var instances: Dictionary={}
var closed:=false
var stats:={"registered":0,"removed":0,"invalid":0}
class Target extends Node3D:
	signal params_changed
	var alloy := false
	var _hovered := false
	var pending_geometry: Dictionary
	var meshes: Array=[]
	var pick_surfaces: Array=[]
	var highlight_vertices: PackedVector3Array
	var highlight_bounds: AABB
	var highlight_half_height:=0.0
	var highlight: MeshInstance3D
	var _highlight_color: Variant
	var _highlight_style := 2

	func bound_generation(id: int) -> int:
		var targets = get_parent()
		if not alloy or not is_instance_valid(targets) or targets.closed or targets.instances.get(id) != self:
			return -1
		return targets._alloy_generation

	func configure_highlight(vertices: PackedVector3Array,bounds: AABB,height: Variant) -> void:
		if (height is int or height is float) and is_finite(float(height)):
			highlight_half_height=absf(float(height))
			highlight_vertices=vertices
			highlight_bounds=bounds

	func set_highlight_color(color: Variant) -> void:
		if alloy:
			if _highlight_color == color: return
			_highlight_color = color
			params_changed.emit()
			return
		var next: Variant=Color(color.r,color.g,color.b,0.25) if color is Color else null
		if _highlight_color==next: return
		_highlight_color=next
		if highlight!=null:
			highlight.material_override.set_shader_parameter("volume_color",_highlight_color)

	func set_highlight_style(style: String) -> void:
		if alloy: return
		var next := 1 if style == "outline" else 2
		if _highlight_style == next: return
		_highlight_style = next
		if highlight != null:
			highlight.material_override.set_shader_parameter("highlight_style", _highlight_style)

	func set_hovered(hovered: bool) -> void:
		if alloy:
			if _hovered == hovered: return
			_hovered = hovered
			params_changed.emit()
			return
		if hovered and highlight==null and highlight_half_height>0.0 and not is_queued_for_deletion():
			var center:=highlight_bounds.get_center()
			var offsets:=PackedVector3Array()
			for vertex in highlight_vertices:
				offsets.append(vertex-center)
			var material:=ShaderMaterial.new()
			material.shader=load("res://systems/native_render/transition_surface_highlight.gdshader")
			material.set_shader_parameter("polygon",offsets)
			material.set_shader_parameter("vertex_count",offsets.size())
			material.set_shader_parameter("half_height",highlight_half_height)
			material.set_shader_parameter("highlight_style", _highlight_style)
			if _highlight_color!=null:
				material.set_shader_parameter("volume_color",_highlight_color)
			# The box only bounds the projection. The shader clips the scene
			# depth to the original trigger's polygon and height.
			var box:=BoxMesh.new()
			box.size=highlight_bounds.size+Vector3.UP*(highlight_half_height*2.0)
			highlight=MeshInstance3D.new()
			highlight.mesh=box
			highlight.position=center
			highlight.material_override=material
			highlight.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(highlight)
		if highlight!=null:
			highlight.visible=hovered and not is_queued_for_deletion()

func configure(value,area: int) -> void: registry=value; area_id=area

static func _highlight_enabled(replicated: Dictionary) -> bool:
	# A nontrap update replaces the transition flag with its first bit.
	var flags: Variant = replicated.get("interactionFlags")
	return not flags is Array or flags.is_empty() or bool(flags[0])

static func _params(generation: int, id: int, target: Target) -> String:
	# Nontrap transitions use blue unless the player selected a colour.
	var color: Color = target._highlight_color if target._highlight_color is Color else Color.BLUE
	return ClassDB.class_call_static(&"NwnAlloy", &"trigger_params", generation, id,
		color.r, color.g, color.b, 0.25 if target._hovered else 0.0)

func _params_changed(id: int, target: Target) -> void:
	if closed or _alloy_generation < 0 or instances.get(id) != target or target.is_queued_for_deletion(): return
	if not _highlight_enabled(objects[id].replicated): return
	var error := _params(_alloy_generation, id, target)
	if not error.is_empty(): alloy_failed.emit(error)

static func _create(generation: int, id: int, geometry: Dictionary, replicated: Dictionary, target: Target) -> String:
	if geometry.is_empty(): return "No transition geometry pending for " + str(id)
	var flags: Variant = replicated.get("interactionFlags", [])
	# The network reader emits a numeric bit. JSON.parse_string returns it
	# as a float, and Array membership distinguishes floats from integers.
	if not flags is Array or flags.size() > 1 or (not flags.is_empty() and not flags[0] in [true, false, 0, 1, 0.0, 1.0]):
		return "Invalid transition flags for " + str(id)
	var highlight := _highlight_enabled(replicated)
	var height: Variant = replicated.get("field40c")
	if highlight and (not (height is int or height is float) or not is_finite(float(height))):
		return "Invalid transition height for " + str(id)
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"trigger_create", generation, id, geometry.vertices, geometry.indices)
	if not error.is_empty() or not highlight: return error
	# 0x14086fc08 sends the signed height at creation. CX owns its magnitude.
	error = ClassDB.class_call_static(&"NwnAlloy", &"trigger_highlight", generation, id, 1, height, 1)
	if error.is_empty(): error = _params(generation, id, target)
	if not error.is_empty():
		var cleanup := _remove(generation, id)
		if not cleanup.is_empty(): error += " " + cleanup
	return error

static func _remove(generation: int, id: int) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"trigger_remove", generation, id)

func bind_alloy(generation: int) -> String:
	var world := get_parent()
	if closed or generation < 0 or not is_instance_valid(world) or not world.get_meta(&"alloy_world_output", false) \
			or world.get("generation") != generation or world.get("area_id") != area_id:
		return "Stale Alloy transition owner"
	if _alloy_generation == generation: return ""
	if _alloy_generation >= 0: return "Alloy transitions already bound to another area"
	# A full receipt can precede the SET. Only these accepted targets wait
	# for the scene, and a failed bind must not remove an existing owner.
	var admitted: Array[int] = []
	for id: int in instances:
		var target: Target = instances[id]
		var error := _create(generation, id, target.pending_geometry, objects[id].replicated, target)
		if not error.is_empty():
			for previous in admitted:
				var cleanup := _remove(generation, previous)
				if not cleanup.is_empty(): error += " " + cleanup
			return error
		admitted.append(id)
	for id in admitted: instances[id].pending_geometry = {}
	_alloy_generation = generation
	return ""

func unbind_alloy(generation: int) -> void:
	# SceneRevoke retires the remaining prisms with this CX scene.
	if _alloy_generation == generation: _alloy_generation = -1

func forget(id: int) -> void:
	if instances.has(id):
		var target: Target=instances[id]
		instances.erase(id)
		if _alloy_generation >= 0:
			var error := _remove(_alloy_generation, id)
			if not error.is_empty(): alloy_failed.emit(error)
		if is_instance_valid(registry) and registry.native_owners.get(id)==target: registry.forget_entity(id)
		target.set_hovered(false)
		target.queue_free()
		stats.removed+=1
	objects.erase(id)
func receive(rows: Array,removed: Array=[],delta: bool=false) -> bool:
	if closed: return false
	var previous:=int(stats.registered)+int(stats.removed)
	if not delta:
		var retained: Dictionary={}
		for object in rows:
			if int(object.get("objectType",0))==7: retained[int(object.id)]=true
		for id in objects.keys():
			if not retained.has(id): forget(int(id))
	for id in removed:
		if objects.has(int(id)): forget(int(id))
	for object in rows:
		var id:=int(object.id)
		if int(object.get("objectType",0))!=7:
			if objects.has(id): forget(id)
			continue
		if not Policy.eligible(object,area_id):
			if objects.has(id): forget(id)
			continue
		if objects.has(id) and objects[id]==object: continue
		var geometry := Surface.world_geometry(object)
		if objects.has(id): forget(id)
		if geometry.is_empty(): stats.invalid+=1; continue
		var replicated: Dictionary=object.get("replicated",{})
		var target:=Target.new()
		target.alloy = registry.alloy_pointer_bound or (get_parent() != null and get_parent().get_meta(&"alloy_world_output",false))
		if _alloy_generation >= 0:
			# The registry publishes this preference at registration. Take
			# the same input before admission so a rejected setter can unwind.
			target.set_highlight_color(registry.hilite_transition_color())
			var error := _create(_alloy_generation, id, geometry, replicated, target)
			if not error.is_empty():
				target.free()
				alloy_failed.emit(error)
				break
		add_child(target)
		if target.alloy:
			if _alloy_generation < 0: target.pending_geometry = geometry
			target.params_changed.connect(_params_changed.bind(id, target))
		else:
			var data := Surface.gameplay_surface(geometry)
			var shape:=ConcavePolygonShape3D.new(); shape.set_faces(data.faces); shape.backface_collision=true
			if _highlight_enabled(replicated):
				# 1407b1670 receives the half-height before the vertex count.
				target.configure_highlight(data.vertices,data.bounds,replicated.get("field40c"))
			var arrays: Array=[]; arrays.resize(Mesh.ARRAY_MAX); arrays[Mesh.ARRAY_VERTEX]=data.vertices; arrays[Mesh.ARRAY_INDEX]=data.indices
			var mesh:=ArrayMesh.new(); mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
			var visual:=MeshInstance3D.new(); visual.mesh=mesh
			var material:=StandardMaterial3D.new(); material.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA; material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED; material.albedo_color=Color(0,0,0,0); material.cull_mode=BaseMaterial3D.CULL_DISABLED; material.depth_draw_mode=BaseMaterial3D.DEPTH_DRAW_DISABLED
			visual.material_override=material; visual.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			material.set_meta("native_invisible_pick",true)
			visual.set_meta("native_pick_shape",shape); visual.set_meta("native_pick_bounds",data.bounds); target.add_child(visual); target.meshes=[visual]
		var raw_name: Variant=replicated.get("name",{})
		var name:=str(raw_name.get("text","Area transition")) if raw_name is Dictionary else "Area transition"
		objects[id]=object; instances[id]=target
		registry.register_native(id,{"id":id,"name":name,"type":7,"eligible":true,"color":"#55ddff","destination":geometry.destination},target); stats.registered+=1
	return int(stats.registered)+int(stats.removed)!=previous
func close() -> void:
	if closed: return
	closed=true
	for id in objects.keys(): forget(int(id))
	registry=null
func _exit_tree() -> void: close()
