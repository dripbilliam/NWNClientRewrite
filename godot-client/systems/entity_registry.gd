extends Node3D
const NativeSurface=preload("res://systems/native_data/tile_surface.gd")
const NameplateAnchor=preload("res://systems/native_data/nameplate_anchor.gd")
const TransitionTargets=preload("res://systems/native_render/transition_targets.gd")
const HighlightPalette=preload("res://systems/native_data/highlight_palette.gd")
const SelectionHighlight=preload("res://systems/native_render/selection_highlight.gd")
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const WALK_LAYER:=1
const TARGET_LAYER:=2

# The provider can expire during teardown. A bound registry never switches
# back to the Godot camera, even when its Alloy world is no longer available.
var alloy_pointer_bound := false
var _alloy_pointer: Callable

var entities: Dictionary = {}
var parts: Dictionary = {}
var entity_nodes: Dictionary = {}
var bounds: Dictionary = {}
var meshes_by_name: Dictionary = {}
var marked: Dictionary = {}
var legacy_marked: Dictionary={}
var whole_character_highlight_enabled:=OS.get_cmdline_user_args().has("--highlight=whole-character")
var native_highlight_enabled:=whole_character_highlight_enabled or OS.get_cmdline_user_args().has("--highlight=native-bounds")
var native_highlight
var _retained_gpu_highlight_default:=false
var highlight_camera: Camera3D
var hilite_enabled:=true
var hilite_glow:=true
var hilite_palette: Dictionary={}
var _hover_hilite_color: Variant
var _tab_hilite_color: Variant
var _transition_hilite_color: Variant
var _hilite_style := "glow"
var hilite_controlled_id:=-1
var _live_targets:=false
var _eligible_dirty:=true
var _eligible_targets: Array=[]
var _tab_discovery_targets: Array=[]
var _overlay_targets: Array=[]
var _tab_blocked_targets: Dictionary={}
var _tab_only_targets: Dictionary={}
var _tab_hidden_targets: Dictionary={}
var _tab_candidates: Array=[]
var _tab_candidate_source: Array=[]
var _tab_candidates_dirty:=true
var _tab_retained_placeable:=false

func set_hilite_enabled(enabled: bool) -> void:
	if not enabled and hilite_enabled:
		# Clear the current Gob pass before closing admission. Discovery,
		# picking and the separately published trigger surface stay active.
		mark([], -1, false)
		if native_highlight!=null:native_highlight.clear_effect_highlights()
	hilite_enabled=enabled
func set_hilite_glow(enabled: bool) -> void:
	hilite_glow=enabled
	if native_highlight!=null:native_highlight.set_glow_enabled(enabled)
func configure_live_highlights(assets: Node,catalog,pool: RefCounted,enabled: bool,glow: bool,colors: Dictionary=HighlightPalette.DEFAULTS,channel_colors: Dictionary={}) -> void:
	_live_targets=true
	_eligible_dirty=true
	if not native_highlight_enabled:
		_retained_gpu_highlight_default=not alloy_pointer_bound and SelectionHighlight.retained_gpu_available()
		whole_character_highlight_enabled=not alloy_pointer_bound and not _retained_gpu_highlight_default
		native_highlight_enabled=true
	set_hilite_enabled(enabled)
	set_hilite_glow(glow)
	for role: String in colors:
		hilite_palette[role]=HighlightPalette.color(colors[role])
	configure_highlight_assets(assets,catalog,pool)
	set_hilite_channel_colors(channel_colors.get(HighlightPalette.HOVER),channel_colors.get(HighlightPalette.TAB))

func set_effect_highlight(id: int,instance: Node3D,value: Variant) -> bool:
	if not is_instance_valid(instance) or native_owners.get(id)!=instance or native_highlight==null:return false
	return native_highlight.set_effect_highlight(id,instance,value if hilite_enabled else null)

func set_hilite_color(role: String, color: Color) -> void:
	if hilite_palette.get(role)==color: return
	hilite_palette[role]=color
	for id: int in native_owners.keys():
		var row: Dictionary=entities.get(id,{})
		var target_role:=_highlight_role(id,row)
		if target_role==role or _highlight_pointer_role(target_role,row)==role:
			_register_highlight(id,row,native_owners.get(id))

func set_hilite_channel_colors(hover: Variant, tab: Variant) -> void:
	var next_hover: Variant=hover if hover is Color else null
	var next_tab: Variant=tab if tab is Color else null
	if _hover_hilite_color==next_hover and _tab_hilite_color==next_tab: return
	_hover_hilite_color=next_hover
	_tab_hilite_color=next_tab
	# Keep the current owners and presentation membership on preference changes.
	for id: int in native_owners.keys():
		_register_highlight(id,entities.get(id,{}),native_owners.get(id))

func set_hilite_style(style: String) -> void:
	var next := "outline" if style == "outline" else "glow"
	if _hilite_style == next: return
	_hilite_style = next
	if native_highlight != null: native_highlight.set_style(next)
	for owner in native_owners.values():
		if is_instance_valid(owner) and owner is TransitionTargets.Target:
			owner.set_highlight_style(next)

func hilite_transition_color() -> Variant:
	return _transition_hilite_color

func set_hilite_transition_color(color: Variant) -> void:
	var next: Variant = color if color is Color else null
	if _transition_hilite_color == next: return
	_transition_hilite_color = next
	for owner in native_owners.values():
		if is_instance_valid(owner) and owner is TransitionTargets.Target:
			owner.set_highlight_color(next)

func set_hilite_controlled_id(id: int) -> void:
	if hilite_controlled_id==id: return
	var previous:=hilite_controlled_id
	hilite_controlled_id=id
	for changed_id in [previous,id]:
		if native_owners.has(changed_id):
			_register_highlight(changed_id,entities[changed_id],native_owners[changed_id])

func _highlight_role(id: int, row: Dictionary) -> String:
	if id==hilite_controlled_id and int(row.get("type",0))==5: return "self"
	return str(row.get("hilite_role",""))

func _highlight_pointer_role(role: String, row: Dictionary) -> String:
	if role=="self": return role
	return str(row.get("hilite_pointer_role","item" if role=="placeable" else role))
func configure_highlights(view: Camera3D) -> void:
	highlight_camera=view
	if native_highlight_enabled:
		_ensure_native_highlight()
		native_highlight.configure(view)
func configure_highlight_assets(assets: Node,catalog,pool: RefCounted) -> void:
	if not native_highlight_enabled:return
	_ensure_native_highlight()
	if not alloy_pointer_bound:native_highlight.configure_assets(assets,catalog,pool)
func _ensure_native_highlight() -> void:
	if native_highlight!=null:return
	if whole_character_highlight_enabled and not alloy_pointer_bound:
		native_highlight=preload("res://systems/native_render/highlighting/whole_character_selection.gd").new()
	else:
		native_highlight=SelectionHighlight.new(_retained_gpu_highlight_default,alloy_pointer_bound)
	add_child(native_highlight)
	native_highlight.set_glow_enabled(hilite_glow)
	native_highlight.set_style(_hilite_style)
	if is_instance_valid(highlight_camera):native_highlight.configure(highlight_camera)
func _register_highlight(id: int,row: Dictionary,instance) -> void:
	if instance is TransitionTargets.Target:
		instance.set_highlight_color(_transition_hilite_color)
		instance.set_highlight_style(_hilite_style)
		return
	if not native_highlight_enabled:return
	_ensure_native_highlight()
	var role:=_highlight_role(id,row)
	var tab_color: Variant
	var hover_color: Variant
	if hilite_palette.has(role):
		var override: Variant=row.get("hilite_override")
		tab_color=override if override is Color else hilite_palette[role]
		hover_color=override if override is Color else hilite_palette.get(_highlight_pointer_role(role,row),tab_color)
	elif _tab_hilite_color!=null and _hover_hilite_color==null:
		hover_color=Color.from_string(str(row.get("color","#55ddff")),Color.CYAN)
	native_highlight.register_entity(id,row,instance,_tab_hilite_color if _tab_hilite_color!=null else tab_color,_hover_hilite_color if _hover_hilite_color!=null else hover_color)
var overlays: Dictionary = {}
var original_overlays: Dictionary = {}
var cpu_faces: Dictionary = {}
var native_owners: Dictionary = {}
var native_bounds: Dictionary = {}
var native_bodies: Dictionary={}
var stats := {"entities": 0, "bound_meshes": 0, "particle_materials": 0, "colliders": 0, "target_colliders":0,"walkmesh_colliders":0,"native_shape_builds":0,"native_shape_hits":0,"native_bound_inverse_builds":0,"missing_bindings": 0, "particle_errors": 0, "importer_geometries": 0, "runtime_geometry_reads": 0, "preparation_ms": 0.0}

func configure(room: Node, metadata: Dictionary, state: GLTFState = null) -> void:
	_eligible_dirty=true
	var began := Time.get_ticks_usec()
	_index(room)
	if state != null:
		_import_faces(state)
	for row in metadata.get("entities", []):
		var id := int(row["id"])
		entities[id] = row
		parts[id] = []
		entity_nodes[id] = []
	for row in metadata.get("meshes", []):
		var mesh: MeshInstance3D = meshes_by_name.get(str(row["name"]))
		if mesh == null:
			stats.missing_bindings += 1
			push_error("Transferred mesh binding is missing: " + str(row["name"]))
			continue
		var id := -1 if row.get("objectId") == null else int(row["objectId"])
		if entities.has(id):
			entity_nodes[id].append(mesh)
		if row.get("particle", false):
			_fix_particle(mesh, row)
			continue
		mesh.set_meta("entity_id", id)
		if entities.has(id):
			parts[id].append(mesh)
			var box := mesh.global_transform * mesh.get_aabb()
			bounds[id] = bounds[id].merge(box) if bounds.has(id) else box
			stats.bound_meshes += 1
		_collision(mesh, id)
	for row in metadata.get("lights", []):
		var id := -1 if row.get("objectId") == null else int(row.objectId)
		var light := room.find_child(str(row.name), true, false)
		if entities.has(id) and light is Light3D:
			entity_nodes[id].append(light)
	stats.entities = entities.size()
	stats.preparation_ms = (Time.get_ticks_usec() - began) / 1000.0
	cpu_faces.clear()

func forget_entity(id: int) -> bool:
	if native_highlight!=null:native_highlight.forget(id)
	if not entities.has(id): return false
	_eligible_dirty=true
	_set_tab_blocked(id,false)
	_set_tab_only(id,false)
	var was_native:=native_owners.has(id)
	if was_native:
		stats.bound_meshes-=parts.get(id,[]).size()
		stats.colliders-=native_bodies.get(id,[]).size()
		stats.target_colliders-=native_bodies.get(id,[]).size()
		for body in native_bodies.get(id,[]):
			if is_instance_valid(body): body.collision_layer=0; body.collision_mask=0; body.queue_free()
	for mesh in entity_nodes.get(id, []):
		if mesh is MeshInstance3D:
			if original_overlays.has(mesh): mesh.material_overlay=original_overlays[mesh]
			if was_native: mesh.remove_meta("collision_body")
			else: meshes_by_name.erase(str(mesh.name))
			original_overlays.erase(mesh)
	for collection in [entities, parts, entity_nodes, bounds, marked, legacy_marked, overlays]:
		collection.erase(id)
	native_owners.erase(id); native_bounds.erase(id); native_bodies.erase(id)
	if was_native: stats.entities=entities.size()
	else: _refresh_active_counts()
	return true

func adopt_entities(source, ids: Array) -> void:
	_eligible_dirty=true
	for id in ids:
		entities[id] = source.entities[id]
		parts[id] = source.parts[id]
		entity_nodes[id] = source.entity_nodes[id]
		if source.bounds.has(id):
			bounds[id] = source.bounds[id]
		for mesh in entity_nodes[id]:
			if mesh is MeshInstance3D:
				meshes_by_name[str(mesh.name)] = mesh
	_refresh_active_counts()

func _refresh_active_counts() -> void:
	stats.entities = entities.size()
	stats.bound_meshes = 0
	stats.colliders = 0
	for id in parts:
		stats.bound_meshes += parts[id].size()
		for mesh in parts[id]:
			if is_instance_valid(mesh.get_meta("collision_body", null)):
				stats.colliders += 1
	for child in get_children():
		if child is StaticBody3D and int(child.get_meta("entity_id", -1)) == -1:
			stats.colliders += 1

func _import_faces(state: GLTFState) -> void:
	# Importer arrays are still CPU-resident. Reading thousands of uploaded
	# ArrayMeshes back from the renderer made full-room picking setup stall.
	var cached: Dictionary = {}
	var source_meshes := state.get_meshes()
	for node in state.json.get("nodes", []):
		if not node.has("mesh"):
			continue
		var index := int(node.mesh)
		if not cached.has(index):
			var imported: ImporterMesh = source_meshes[index].mesh
			var faces := PackedVector3Array()
			for surface in imported.get_surface_count():
				if imported.get_surface_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				var arrays := imported.get_surface_arrays(surface)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var indices = arrays[Mesh.ARRAY_INDEX]
				if indices == null or indices.is_empty():
					faces.append_array(vertices)
				else:
					for vertex in indices:
						faces.append(vertices[vertex])
			cached[index] = faces
		cpu_faces[str(node.get("name", ""))] = cached[index]
	stats.importer_geometries = cached.size()

func _index(node: Node) -> void:
	if node is MeshInstance3D:
		meshes_by_name[str(node.name)] = node
	for child in node.get_children():
		_index(child)

func _fix_particle(mesh: MeshInstance3D, row: Dictionary) -> void:
	for surface in mesh.mesh.get_surface_count():
		var source := mesh.get_active_material(surface)
		if not source is BaseMaterial3D:
			stats.particle_errors += 1
			push_error("Particle has an unsupported native material")
			continue
		var copy: BaseMaterial3D = source.duplicate()
		copy.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		copy.vertex_color_use_as_albedo = true
		copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		copy.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if row.get("blend") == "additive" else BaseMaterial3D.BLEND_MODE_MIX
		copy.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		copy.no_depth_test = not row.get("depthTest", true)
		mesh.set_surface_override_material(surface, copy)
		stats.particle_materials += 1

func _collision(mesh: MeshInstance3D, id: int,layer: int=WALK_LAYER) -> void:
	if mesh.has_meta("native_pick_shape"):
		# Native source arrays already produced this shared shape before GPU
		# upload. A local body follows its physical part without mesh readback.
		var shape: Shape3D=mesh.get_meta("native_pick_shape")
		var body:=StaticBody3D.new(); body.collision_layer=layer; body.collision_mask=0; body.set_meta("entity_id",id)
		var collider:=CollisionShape3D.new(); collider.shape=shape; body.add_child(collider)
		var anchor: Node3D=mesh.get_meta("native_pick_anchor",mesh); anchor.add_child(body); mesh.set_meta("collision_body",body); stats.colliders+=1
		return
	# Bake the imported world pose once. This preserves mirrored/nonuniform
	# source geometry without physics-node scale approximations. No mesh edits.
	var faces: PackedVector3Array
	if cpu_faces.has(str(mesh.name)):
		faces = cpu_faces[str(mesh.name)]
	else:
		faces = mesh.mesh.get_faces()
		stats.runtime_geometry_reads += 1
	if faces.is_empty():
		return
	for i in faces.size():
		faces[i] = mesh.global_transform * faces[i]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.set_meta("entity_id", id)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	mesh.set_meta("collision_body", body)
	stats.colliders += 1

func _listed(id: int) -> bool:
	return bounds.has(id) or (alloy_pointer_bound and native_owners.get(id) is TransitionTargets.Target)

func eligible_ids() -> Array:
	# Live ownership changes enter through register_native and forget_entity.
	# Playback inspection can edit eligibility directly and remains uncached.
	if not _live_targets:
		return entities.keys().filter(func(id): return entities[id].get("eligible", false) and _listed(id))
	if _eligible_dirty:
		var next: Array=[]
		var tab_targets: Array=[]
		for id in entities:
			if not _listed(id):continue
			var row: Dictionary=entities[id]
			var selectable: bool=row.get("eligible",false)
			if selectable:next.append(id)
			# 7db2f0 only registers object Gobs. Type7 regions are activated
			# separately by pointer-hit 6f2830 and DM Show Triggers 847b60.
			if int(row.get("type",0)) in [5,6,9,10] and (selectable or _tab_only_targets.has(id)):
				tab_targets.append(id)
		next.make_read_only()
		tab_targets.make_read_only()
		_eligible_targets=next
		_tab_discovery_targets=tab_targets
		_eligible_dirty=false
	return _eligible_targets

func _set_tab_only(id: int,tab_only: bool) -> void:
	if _tab_only_targets.has(id)==tab_only:return
	if tab_only:_tab_only_targets[id]=true
	else:_tab_only_targets.erase(id)
	_eligible_dirty=true

func _set_tab_blocked(id: int,blocked: bool) -> void:
	if _tab_blocked_targets.has(id)==blocked:return
	if blocked:_tab_blocked_targets[id]=true
	else:_tab_blocked_targets.erase(id)
	_tab_candidates_dirty=true

func set_tab_reveal_phase(id: int,instance: Node3D,phase: int) -> void:
	if not is_instance_valid(instance):return
	if phase!=0:
		clear_tab_reveal(id)
		return
	var owner_id:=instance.get_instance_id()
	if _tab_hidden_targets.get(id,-1)==owner_id:return
	_tab_hidden_targets[id]=owner_id
	_tab_candidates_dirty=true

func clear_tab_reveal(id: int) -> void:
	if _tab_hidden_targets.erase(id):_tab_candidates_dirty=true

func clear_tab_reveal_scope() -> void:
	if _tab_hidden_targets.is_empty():return
	_tab_hidden_targets.clear()
	_tab_candidates_dirty=true

func target_reveal_admitted(id: int, owner: Node3D) -> bool:
	return is_instance_valid(owner) and _tab_hidden_targets.get(id, -1) != owner.get_instance_id()

func tab_latched(id: int,instance: Node3D) -> bool:
	return native_owners.get(id)==instance and native_highlight!=null and native_highlight.tab_latched(id)

func tab_eligible_ids() -> Array:
	var candidates:=eligible_ids()
	if _live_targets:candidates=_tab_discovery_targets
	if _tab_blocked_targets.is_empty() and _tab_hidden_targets.is_empty():return candidates
	if not _tab_candidates_dirty and is_same(candidates,_tab_candidate_source):return _tab_candidates
	var current: Array=[]
	_tab_retained_placeable=false
	for id in candidates:
		if _tab_hidden_targets.has(id):
			var instance: Node3D=native_owners.get(id)
			if is_instance_valid(instance) and _tab_hidden_targets[id]==instance.get_instance_id():continue
		if not _tab_blocked_targets.has(id):
			current.append(id)
		elif native_highlight!=null and int(entities[id].get("type",0))==9 and native_highlight.tab_latched(id):
			# Stock area walker 7db2f0 leaves an already set placeable
			# shade alone when its admission BOOL clears during a hold.
			current.append(id)
			_tab_retained_placeable=true
	current.make_read_only()
	_tab_candidates=current
	_tab_candidate_source=candidates
	_tab_candidates_dirty=false
	return current

func trigger_bounds(id: int) -> Variant:
	# Only labels and Nearby Use need the extent. CX owns the current prism.
	if not alloy_pointer_bound or not _owner_pickable(id): return null
	var target := native_owners.get(id) as TransitionTargets.Target
	if target == null: return null
	var generation := target.bound_generation(id)
	if generation < 0: return null
	var output := [Vector3.ZERO, Vector3.ZERO]
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"trigger_bounds", generation, id, output)
	if not error.is_empty():
		push_error("Alloy trigger bounds failed • " + error)
		return null
	var low: Vector3 = output[0]
	var high: Vector3 = output[1]
	var start := Vector3(low.x, low.z, -high.y)
	return AABB(start, Vector3(high.x, high.z, -low.y) - start)

func label_position(id: int) -> Vector3:
	if alloy_pointer_bound and native_owners.get(id) is TransitionTargets.Target:
		var extent: Variant = trigger_bounds(id)
		if not extent is AABB: return Vector3.INF
		var center: Vector3 = extent.get_center()
		return Vector3(center.x, extent.end.y + 0.25, center.z)
	if native_owners.has(id) and is_instance_valid(native_owners[id]): bounds[id]=native_owners[id].global_transform*native_bounds[id]
	var box: AABB = bounds.get(id, AABB())
	return Vector3(box.get_center().x, box.end.y + 0.25, box.get_center().z)

func nameplate_position(id: int,camera_position: Vector3) -> Vector3:
	var owner: Node3D=native_owners.get(id)
	if int(entities.get(id,{}).get("type",-1))==5 and is_instance_valid(owner) and owner.has_meta("native_nameplate_height"):
		return NameplateAnchor.lift(owner.to_global(Vector3(0,float(owner.get_meta("native_nameplate_height")),0)),camera_position)
	return label_position(id)

func register_native(id: int,row: Dictionary,instance) -> bool:
	# Master replication/render state stays in live_world. This native registry
	# owns only current selection targets; scenery gets no per-mesh bodies/maps.
	if id<0 or not (row.get("eligible",false) or row.get("tab_only",false)): return forget_entity(id) if id>=0 else false
	if native_owners.get(id)==instance:
		var prior: Dictionary=entities[id]
		var changed:=prior!=row
		if prior.get("type")!=row.get("type"):
			_eligible_dirty=true
		if prior.get("eligible",false)!=row.get("eligible",false):
			_eligible_dirty=true
			for body in native_bodies.get(id,[]):
				if is_instance_valid(body):
					body.collision_layer=TARGET_LAYER if row.get("eligible",false) else 0
		entities[id]=row
		_set_tab_blocked(id,not row.get("tab_admitted",true))
		_set_tab_only(id,row.get("tab_only",false))
		if changed:
			_overlay_targets=[]
			_register_highlight(id,row,instance)
		return changed
	forget_entity(id)
	entities[id]=row
	native_owners[id]=instance
	_set_tab_blocked(id,not row.get("tab_admitted",true))
	_set_tab_only(id,row.get("tab_only",false))
	if alloy_pointer_bound and instance is TransitionTargets.Target:
		# Only the gameplay identity survives in this registry. No physics
		# body, bounds cache, mesh inventory or overlay belongs to this ID.
		_eligible_dirty=true
		stats.entities=entities.size()
		_register_highlight(id,row,instance)
		return true
	var began:=FrameProfile.begin()
	# The native registry exposes the same visible picking meshes to both
	# readers. Imported scenes also index lights and use separate lists.
	var target_meshes: Array=[]
	parts[id]=target_meshes
	entity_nodes[id]=target_meshes
	native_bodies[id]=[]
	var local_box:=AABB(); var has_box:=false
	var root_pose: Transform3D
	var world_to_root: Transform3D
	var inverse_builds:=0
	var cx_target := alloy_pointer_bound and int(row.get("type",-1)) in [5,6,9,10]
	var surfaces: Array=instance.meshes.duplicate(); var hidden: Variant=instance.get("pick_surfaces")
	if hidden is Array: surfaces.append_array(hidden)
	for surface in surfaces:
		var mesh:=surface as MeshInstance3D
		if mesh!=null and not mesh.visible: continue
		var geometry: Resource=surface.get_meta("native_pick_geometry") if surface.has_meta("native_pick_geometry") else null
		var shape: Shape3D
		var local_bounds:=AABB()
		if cx_target:
			# The UI needs bounds for tabs and labels. CX owns all hit tests.
			if surface.has_meta("native_pick_bounds"): local_bounds=surface.get_meta("native_pick_bounds")
			elif geometry!=null: local_bounds=geometry.bounds
			elif mesh!=null and mesh.mesh!=null: local_bounds=mesh.get_aabb()
			else: continue
		elif geometry!=null:
			var before: int=geometry.builds
			shape=geometry.get_shape(); local_bounds=geometry.bounds
			if shape!=null:
				if int(geometry.builds)>before: stats.native_shape_builds+=1
				else: stats.native_shape_hits+=1
			else: stats.missing_bindings+=1; push_warning(geometry.failure)
		elif surface.has_meta("native_pick_shape"):
			shape=surface.get_meta("native_pick_shape")
			if mesh!=null and shape!=null: local_bounds=mesh.get_aabb()
		if not cx_target and shape==null: continue
		var anchor: Node3D=surface.get_meta("native_pick_anchor",surface)
		if not cx_target:
			var body:=StaticBody3D.new(); body.collision_layer=TARGET_LAYER if row.get("eligible",false) else 0; body.collision_mask=0; body.set_meta("entity_id",id)
			body.shape_owner_add_shape(body.create_shape_owner(body),shape)
			anchor.add_child(body); native_bodies[id].append(body); stats.colliders+=1; stats.target_colliders+=1
			if mesh!=null: mesh.set_meta("collision_body",body)
		if mesh!=null:
			mesh.set_meta("entity_id",id)
			target_meshes.append(mesh); stats.bound_meshes+=1
		# An attachment can synchronously move its owner. Read the live pose
		# here as before and only repeat the inverse if that pose changed.
		var current_pose: Transform3D=instance.global_transform
		if not has_box or root_pose!=current_pose:
			root_pose=current_pose
			world_to_root=root_pose.affine_inverse()
			inverse_builds+=1
		var box: AABB=world_to_root*anchor.global_transform*surface.get_meta("native_pick_bounds",local_bounds)
		local_box=local_box.merge(box) if has_box else box; has_box=true
	if id>=0 and has_box: native_bounds[id]=local_box; bounds[id]=instance.global_transform*local_box
	_eligible_dirty=true
	stats.entities=entities.size()
	stats.native_bound_inverse_builds+=inverse_builds
	if began>0: FrameProfile.count("count_instance_ready_selection_inverse_builds",inverse_builds)
	FrameProfile.finish("instance_ready_selection_new_binding_ms",began)
	began=FrameProfile.begin()
	_register_highlight(id,row,instance)
	FrameProfile.finish("instance_ready_selection_highlight_ms",began)
	return true

# The active Alloy world owns the indexed WOK. Never keep a retired area alive.
var _walk_surface: WeakRef
var _walk_generation := -1
var _walk_mask: Variant
var alloy_ground_pending := false

func _alloy_surface_ready() -> bool:
	if _walk_surface == null or not _walk_mask is int: return false
	var surface = _walk_surface.get_ref()
	if not is_instance_valid(surface) or not surface.is_inside_tree() or surface.is_queued_for_deletion() or not surface.ready():
		return false
	var area = surface.get_parent()
	return is_instance_valid(area) and not area.is_queued_for_deletion() and not area.retiring and not area.closed \
			and area.generation == _walk_generation

func cast_ground(start: Vector3, end: Vector3) -> Variant:
	alloy_ground_pending = true
	if not _alloy_surface_ready(): return null
	# Physics segments are Y up. The CX database uses the area's native XYZ.
	var point: Array[Vector3] = [Vector3.ZERO]
	var reply: String = ClassDB.class_call_static(&"NwnAlloy", &"cast_ground", _walk_generation, _walk_mask,
			Vector3(start.x,-start.z,start.y), Vector3(end.x,-end.z,end.y), point)
	if reply == "view_pending": return null
	if reply != "miss" and not reply.is_empty():
		push_error("Alloy ground cast failed • " + reply)
		return null
	alloy_ground_pending = false
	if reply == "miss": return null
	return Vector3(point[0].x,point[0].z,-point[0].y)


func register_walkmesh(surface) -> void:
	if alloy_pointer_bound or (surface is Node and is_instance_valid(surface.get_parent()) and surface.get_parent().get_meta(&"alloy_world_output",false)):
		_walk_surface = weakref(surface)
		_walk_generation = surface.get_parent().generation
		_walk_mask = preload("res://systems/native_render/stock_dm_scene_pick.gd").walk_mask(surface.table)
		if not _walk_mask is int: push_error("Alloy ground clicks require surfacemat.2da Walk bits.")
		return
	# Floor selection uses original walkable WOK faces, never roof/wall render
	# triangles. Shared CPU source shapes require no GPU geometry readback.
	var shapes: Dictionary={}
	for tile in surface.definition.tiles:
		var model:=str(tile.model)
		if not shapes.has(model):
			var mesh: Dictionary=surface.meshes[model]; var faces:=PackedVector3Array()
			for index in mesh.faces.size():
				if not NativeSurface.walkable(surface.table,int(mesh.materials[index])): continue
				for vertex in mesh.faces[index]:
					var point: Array=mesh.vertices[vertex]; faces.append(Vector3(point[0]-5,point[2],5-point[1]))
			if faces.is_empty(): shapes[model]=null
			else:
				var shape:=ConcavePolygonShape3D.new(); shape.set_faces(faces); shape.backface_collision=true; shapes[model]=shape
		if shapes[model]==null: continue
		var body:=StaticBody3D.new(); body.collision_layer=WALK_LAYER; body.collision_mask=0; body.set_meta("entity_id",-1)
		var collider:=CollisionShape3D.new(); collider.shape=shapes[model]; body.add_child(collider); add_child(body)
		body.position=tile.position; body.rotation.y=float(tile.get("rotation_y",int(tile.orientation)*PI/2)); stats.colliders+=1; stats.walkmesh_colliders+=1

func note_highlight_edge(held: bool) -> void:
	if native_highlight!=null:native_highlight.note_tab_edge(held)

func mark_tab_hover(hovered: int) -> void:
	if hilite_enabled and native_highlight!=null:
		native_highlight.mark_hover(hovered)

func mark(ids: Array,hovered: int=-1,tab_active: bool=true) -> void:
	if not tab_active and _tab_retained_placeable:
		_tab_retained_placeable=false
		_tab_candidates_dirty=true
	if not hilite_enabled:return
	if not native_highlight_enabled:
		_mark_mesh_overlays(ids);marked=legacy_marked;return
	_ensure_native_highlight()
	native_highlight.mark(ids,hovered,tab_active,_tab_hidden_targets)
	if _live_targets and is_same(ids,_overlay_targets):return
	# Model-less trigger surfaces retain their separate region-presentation
	# path. Native actor/door failures never fall back to coincident mesh replay.
	var legacy: Array=[];var desired: Dictionary={}
	for id in ids:
		var row: Dictionary=entities.get(id,{})
		if not row.get("eligible",false) and not (tab_active and row.get("tab_only",false)):continue
		desired[id]=true
		if not native_owners.has(id) or (not alloy_pointer_bound and int(entities[id].get("type",-1))==7):legacy.append(id)
	_mark_mesh_overlays(legacy);marked=desired
	_overlay_targets=ids if _live_targets and ids.is_read_only() else []
func _mark_mesh_overlays(ids: Array) -> void:
	var desired: Dictionary = {}
	for id in ids:
		if entities.has(id) and entities[id].get("eligible", false):
			desired[id] = true
	for id in legacy_marked:
		if not desired.has(id):
			for mesh in parts.get(id, []):
				if original_overlays.has(mesh): mesh.material_overlay = original_overlays[mesh]
	for id in desired:
		# The portal's pick mesh stays invisible. Keep logical mark membership
		# while leaving its blue hover projection to the transition owner.
		if legacy_marked.has(id) or native_owners.get(id) is TransitionTargets.Target:
			continue
		if not overlays.has(id):
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.albedo_color = Color.from_string(str(entities[id].get("color", "#00ffff")), Color.CYAN)
			material.albedo_color.a = 0.28
			material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			overlays[id] = material
		for mesh in parts.get(id, []):
			if not original_overlays.has(mesh):
				original_overlays[mesh] = mesh.material_overlay
			mesh.material_overlay = overlays[id]
	legacy_marked = desired
func highlight_snapshot() -> Dictionary:
	return native_highlight.snapshot() if native_highlight!=null else {"enabled":false,"legacy":true}

func _owner_pickable(id: int) -> bool:
	# Invisible hit Parts on a *visible* object are intentional. A hidden or
	# retired owner, on the other hand, can still have live physics bodies.
	var owner: Node3D = native_owners.get(id) as Node3D
	return is_instance_valid(owner) and owner.is_inside_tree() and owner.is_visible_in_tree() \
		and not owner.is_queued_for_deletion() and owner.get("retired") != true and entities.get(id,{}).get("eligible",false)

func bind_alloy_pointer(provider: Callable) -> void:
	alloy_pointer_bound = true
	_alloy_pointer = provider

func pointer_segment(camera: Camera3D, screen: Vector2) -> PackedVector3Array:
	if not alloy_pointer_bound:
		var origin := camera.project_ray_origin(screen)
		return PackedVector3Array([origin, origin + camera.project_ray_normal(screen) * camera.far])
	return gameplay_segment(alloy_segment(camera, screen))

func alloy_segment(camera: Camera3D, screen: Vector2) -> PackedVector3Array:
	if not _alloy_pointer.is_valid(): return PackedVector3Array()
	var segment: PackedVector3Array = _alloy_pointer.call(camera, screen)
	return segment if segment.size() == 2 else PackedVector3Array()

# Only gameplay consumers (scenery inspection, movement) need Y up.
func gameplay_segment(segment: PackedVector3Array) -> PackedVector3Array:
	if segment.size() != 2: return PackedVector3Array()
	var a := segment[0]
	var b := segment[1]
	return PackedVector3Array([Vector3(a.x, a.z, -a.y), Vector3(b.x, b.z, -b.y)])

func pick(camera: Camera3D, screen: Vector2, excluded_entity: int = -1, nearest_surface: bool = false) -> Dictionary:
	var segment := alloy_segment(camera, screen) if alloy_pointer_bound else pointer_segment(camera, screen)
	if segment.is_empty(): return {}
	return pick_from_segment(segment, excluded_entity, nearest_surface)

func alloy_sight_clear(start: Vector3, end: Vector3, doors: Array) -> bool:
	if not _alloy_surface_ready(): return false
	var hit := [Vector3.ZERO, -1]
	var reply: String = ClassDB.class_call_static(&"NwnAlloy", &"cast_sight", _walk_generation,
			Vector3(start.x, -start.z, start.y), Vector3(end.x, -end.z, end.y), doors, hit)
	if reply == "miss": return true
	if not reply.is_empty(): push_error("Alloy sight query failed • " + reply)
	return false

func _pick_alloy(segment: PackedVector3Array, excluded_entity: int) -> Dictionary:
	alloy_ground_pending = true
	if segment.size() != 2 or not _alloy_surface_ready(): return {}
	var eligible := []
	var transitions := false
	for id in entities:
		if id == excluded_entity or not _owner_pickable(id): continue
		if int(entities[id].get("type",-1)) == 7:
			var target := native_owners.get(id) as TransitionTargets.Target
			if target == null or target.bound_generation(id) != _walk_generation: continue
			transitions = true
		eligible.append(id)
	var a := segment[0]
	var b := segment[1]
	var output := [Vector3.ZERO,-1]
	# TriggerSurface is independent of surfacemat.2da's Walk column.
	var mask: int = _walk_mask | (1 << 30) if transitions else _walk_mask & ~(1 << 30)
	var reply: String = ClassDB.class_call_static(&"NwnAlloy",&"pick_world",_walk_generation,
			mask,a,b,eligible,output)
	if reply == "view_pending": return {}
	if reply != "miss" and not reply.is_empty():
		push_error("Alloy world pick failed • " + reply)
		return {}
	alloy_ground_pending = false
	if reply == "miss": return {}
	var id := int(output[1])
	var point: Vector3 = output[0]
	return {"id":id,"position":Vector3(point.x,point.z,-point.y),"entity":entities.get(id,{})}

# Endpoints stay in the selected renderer's coordinates until the hit.
func pick_from_segment(segment: PackedVector3Array, excluded_entity: int, nearest_surface: bool) -> Dictionary:
	if alloy_pointer_bound: return _pick_alloy(segment,excluded_entity)
	var origin := segment[0]
	alloy_ground_pending = false
	var cx_floor := alloy_pointer_bound or _walk_surface != null
	var layers := TARGET_LAYER | WALK_LAYER if nearest_surface and not cx_floor else TARGET_LAYER
	var query := PhysicsRayQueryParameters3D.create(origin, segment[1], layers)
	query.hit_back_faces = true
	if excluded_entity >= 0:
		var excluded: Array[RID] = []
		for body in native_bodies.get(excluded_entity, []):
			if is_instance_valid(body):
				excluded.append(body.get_rid())
		if not excluded.is_empty():
			query.exclude = excluded
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	while not hit.is_empty():
		var candidate := int(hit.collider.get_meta("entity_id",-1))
		if not native_owners.has(candidate) or int(entities.get(candidate,{}).get("type",-1))==7 or _owner_pickable(candidate): break
		var ignored: Array[RID] = query.exclude
		if ignored.has(hit.rid):
			hit = {}
			break
		ignored.append(hit.rid)
		for body in native_bodies.get(candidate,[]):
			if is_instance_valid(body) and body!=hit.collider: ignored.append(body.get_rid())
		query.exclude = ignored
		hit = get_world_3d().direct_space_state.intersect_ray(query)
	if cx_floor:
		if nearest_surface or hit.is_empty():
			var point: Variant = cast_ground(origin, query.to)
			if alloy_ground_pending: return {}
			if point is Vector3 and (hit.is_empty() or origin.distance_squared_to(point) < origin.distance_squared_to(hit.position)):
				return {"id":-1,"position":point,"entity":{}}
	elif hit.is_empty() and not nearest_surface:
		query.collision_mask=WALK_LAYER; hit=get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return {}
	var id := int(hit.collider.get_meta("entity_id", -1))
	return {"id": id, "position": hit.position, "entity": entities.get(id, {})}
