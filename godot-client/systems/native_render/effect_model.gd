extends "res://systems/native_render/actor_instance.gd"
# Private original model; native run/controller/skin owner, no GLB staging.
const ProjectionLight = preload("res://systems/native_render/model_point_light.gd")
const MeshSource = preload("res://systems/native_render/visibility/mesh_provenance.gd")
const ShadowSource = preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const EffectMaterial = preload("res://systems/native_render/native_model_material.gd")
const EffectTransform = preload("res://systems/native_data/effect_transform.gd")
var _effect_transform: EffectTransform
const RELOAD_MATERIAL_FIELDS := ["diffuse", "ambient", "textures", "material_bitmap"]
const RELOAD_ASCII_MATERIAL_FIELDS := ["diffuse", "ambient", "bitmap"]
const RELOAD_GEOMETRY_FIELDS := ["vertices", "normals", "uv", "native_upload", "native_draw_buffers",
	"native_area", "native_bounds", "native_bounds_valid"]
const RELOAD_SURFACE_FIELDS := RELOAD_GEOMETRY_FIELDS + RELOAD_MATERIAL_FIELDS
var installed:=false
var playback_limitations: Array=[]
var anchor_node: Node3D
var anchor_flags:=0
var anchor_scale:=Vector3.ONE
var anchor_inherit_scale:=false
var bundle_data: Dictionary={}
var reuse_binding_inputs:=not OS.get_cmdline_user_args().has("--effect-bindings=reference")
var binding_reused:=0
var binding_publications:=0
var binding_valid:=false
var binding_anchor_transform:=Transform3D.IDENTITY
var binding_output_transform:=Transform3D.IDENTITY
var binding_input_scale:=Vector3.ONE
var binding_input_inherit:=false
var binding_input_flags:=0
func _ready() -> void:
	# Creature/model rigs publish their physical Parts at priority0. Attachments
	# consume those current transforms before particle simulation at priority20.
	# Tree insertion order otherwise leaves held-shield arrows one frame behind.
	process_priority=10
	if reuse_binding_inputs:set_process(is_instance_valid(anchor_node))
func load_model(bundle: Dictionary,pool) -> bool:
	bundle_data=bundle
	installed=install([{"bundle":bundle,"anchor":"","follow":true}],pool,0,{})
	return installed
func reload_development_surfaces(bundle: Dictionary, pool) -> String:
	if retired or not installed or not is_inside_tree() or not is_instance_valid(rigs):
		return "Effect is no longer installed."
	var old: Dictionary = bundle_data.value
	var next: Dictionary = bundle.value
	if not _same_except(old, next, ["nodes", "model_bytes", "raw_bytes"]) or old.nodes.size() != next.nodes.size():
		return "Model hierarchy or animation keys changed."
	var previous_rasters: Dictionary = bundle_data.get("textures", {})
	var next_rasters: Dictionary = bundle.get("textures", {})
	var changed_rasters := _changed_rasters(previous_rasters, next_rasters)
	if not _changed_rasters(bundle_data.get("emitter_textures", {}), bundle.get("emitter_textures", {})).is_empty():
		return "An emitter raster changed."
	if old.nodes == next.nodes and changed_rasters.is_empty(): return ""
	if use_skeleton or has_meta(ShadowSource.SOURCE): return "The effect uses skinning or a retained stock shadow model."
	for clip: Dictionary in old.rig_asset.get("clips", []):
		if not clip.get("meshTracks", []).is_empty(): return "The effect has animated mesh streams."
	var mesh_by_part: Dictionary = {}
	for mesh: MeshInstance3D in meshes:
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return "The effect mesh is retiring."
		var index := int(mesh.get_meta("native_source_part_index", -1))
		if index < 0 or mesh_by_part.has(index): return "The effect has an ambiguous mesh binding."
		mesh_by_part[index] = mesh
	if not rigs.entities.has(0) or rigs.entities[0].model_parts[0].size() != next.nodes.size() or impact_parts.size() != next.nodes.size():
		return "The effect rig does not match the authored Part list."
	var staged: Array[Dictionary] = []
	var unused_rasters := changed_rasters.duplicate()
	for index in next.nodes.size():
		var previous: Dictionary = old.nodes[index]
		var incoming: Dictionary = next.nodes[index]
		var previous_raster := primary_raster_name(previous) if not previous.mesh.is_empty() else ""
		var next_raster := primary_raster_name(incoming) if not incoming.mesh.is_empty() else ""
		var raster_changed := changed_rasters.has(previous_raster) or changed_rasters.has(next_raster)
		if previous == incoming and not raster_changed: continue
		if not _same_except(previous, incoming, ["mesh", "properties"]) \
			or not _same_except(previous.get("properties", {}), incoming.get("properties", {}), RELOAD_ASCII_MATERIAL_FIELDS):
			return "A Part or renderer control changed."
		if previous.mesh == incoming.mesh and not raster_changed: continue
		var mesh: MeshInstance3D = mesh_by_part.get(index)
		if not is_instance_valid(mesh) or not incoming.mesh.get("render", false) or incoming.mesh.indices.is_empty():
			return "The edit changes which Parts draw."
		if mesh.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or incoming.mesh.get("shadow", true) \
			or incoming.features.any(func(feature): return feature not in ["trimesh"]):
			return "Only ordinary non-shadowing rigid meshes support live surface replacement."
		if mesh.mesh == null or mesh.mesh.get_surface_count() != 1: return "The effect surface layout changed."
		var part: Node3D = rigs.node_at(0, int(rigs.entities[0].model_parts[0][index]))
		if not is_instance_valid(part) or part.is_queued_for_deletion(): return "The native Part is unavailable."
		if not _same_except(previous.mesh, incoming.mesh, RELOAD_SURFACE_FIELDS):
			return "Topology or a specialized material changed."
		var change := {"mesh":mesh, "part":part, "index":index, "source":MeshSource.capture(bundle, incoming, index)}
		if not _same_except(previous.mesh, incoming.mesh, RELOAD_MATERIAL_FIELDS):
			var geometry: ArrayMesh = pool.geometry(str(bundle.sha256), index, incoming.mesh)
			if geometry == null or geometry.get_surface_count() != 1: return "Replacement geometry could not be prepared."
			change.geometry = geometry
			change.area = incoming.mesh.get("native_area")
		if raster_changed or not _same_except(previous.mesh, incoming.mesh, RELOAD_GEOMETRY_FIELDS):
			var from: Dictionary = previous_rasters.get(previous_raster, {})
			var to: Dictionary = next_rasters.get(next_raster, {})
			var replacement := _prepare_plain_material(mesh, previous, incoming, from, to, pool)
			if replacement == null: return "Active material has a private override or an incompatible render pass."
			change.material = replacement
			change.raster = to
			unused_rasters.erase(previous_raster)
			unused_rasters.erase(next_raster)
		staged.append(change)
	if not unused_rasters.is_empty(): return "A secondary raster binding changed."
	# Commit only after all affected surfaces are prepared. Existing runtime
	# owners continue to hold the same model, native Parts and MeshInstances.
	for row: Dictionary in staged:
		var mesh: MeshInstance3D = row.mesh
		if row.has("geometry"):
			mesh.mesh = row.geometry
			mesh.set_meta("native_pick_geometry", row.geometry.get_meta("native_pick_geometry"))
			if row.geometry.has_meta("native_pick_shape"):
				mesh.set_meta("native_pick_shape", row.geometry.get_meta("native_pick_shape"))
			elif mesh.has_meta("native_pick_shape"):
				mesh.remove_meta("native_pick_shape")
			if (int(next.nodes[row.index].flags) & 0x21) == 0x21 or int(next.nodes[row.index].flags) == 0:
				impact_parts[row.index].area = row.area
		if row.has("material") and mesh.material_override != row.material:
			mesh.material_override = row.material
			if mesh.has_meta(StockDynamicParts.SOURCE): mesh.remove_meta(StockDynamicParts.SOURCE)
			StockDynamicParts.stamp(pool, mesh, next.nodes[row.index], row.raster, next.get("classification_flags"))
		mesh.set_meta("native_mesh_source", row.source)
		row.part.set_meta("native_mesh_source", row.source)
	bundle_data = bundle
	source_dependencies = bundle.get("animation_sources", []).duplicate()
	return ""

func _prepare_plain_material(mesh: MeshInstance3D, previous: Dictionary, incoming: Dictionary,
		from: Dictionary, to: Dictionary, pool) -> Material:
	if actor_alpha != null or rigs.entities[0].models[0].has("native_owner") or mesh.get_surface_override_material(0) != null:
		return null
	for row: Dictionary in [previous, incoming]:
		if row.has("garment_material") or row.has("stock_normal_quality") or row.has("stock_vertex_light"):
			return null
		for slot in row.mesh.get("textures", []).slice(1):
			if str(slot).to_lower() not in ["", "null"]: return null
	for raster: Dictionary in [from, to]:
		if raster.get("reflection_alpha", false) or raster.has("reflection_map") or raster.has("stock_bumpy_shiny"):
			return null
	var original: Material = pool.material(previous, from)
	# Reacquiring the shared base through the same pool is a witness that the
	# drawn override hasn't been replaced by an animation or effect owner.
	if original == null or mesh.material_override != original: return null
	var next: Material = pool.material(incoming, to)
	if original is StandardMaterial3D and next is StandardMaterial3D:
		if original.transparency == next.transparency and original.depth_draw_mode == next.depth_draw_mode and original.disable_fog == next.disable_fog:
			return next
	if original is EffectMaterial and next is EffectMaterial:
		if original.shader == next.shader and original.native_world_fog == next.native_world_fog:
			return next
	return null

static func _changed_rasters(previous: Dictionary, next: Dictionary) -> Dictionary:
	var names := previous.duplicate()
	names.merge(next, true)
	var changed: Dictionary = {}
	for name: String in names:
		if not _same_except(previous.get(name, {}), next.get(name, {}), ["cache_hit", "memory_decode_hit", "timings"]):
			changed[name] = true
	return changed

static func _same_except(old: Dictionary, next: Dictionary, excluded: Array) -> bool:
	var a := old.duplicate()
	var b := next.duplicate()
	for field in excluded:
		a.erase(field)
		b.erase(field)
	return a == b

func configure_effect_transform(channels: Array, world_timer: Variant) -> void:
	_effect_transform = EffectTransform.new(channels, scale, world_timer)

func _publish_adjusted_pose() -> void:
	var inherited := anchor_node.global_basis.get_scale() if anchor_inherit_scale else Vector3.ONE
	var pose := _effect_transform.pose(anchor_node.global_position, inherited)
	if pose.is_finite(): global_transform = pose

func play_effect_clip(clip: Variant,speed: float,flags: int,time: float) -> bool:
	if _effect_transform != null: speed *= _effect_transform.sample(9)
	return installed and not retired and rigs.play_native(0,0,clip,speed,flags,time)
func clip_length(clip: String) -> float:
	for row in bundle_data.get("value",{}).get("rig_asset",{}).get("clips",[]):
		if str(row.name).to_lower()==clip.to_lower(): return float(row.length)
	return 0.0
func node_for(_id: int,name: String) -> Node3D: return rigs.node_for(0,0,name) if is_instance_valid(rigs) else null

func stock_projection_light() -> Dictionary:
	if not installed or retired or not is_inside_tree() or not is_instance_valid(rigs) or not rigs.entities.has(0):
		return {"available": false}
	var source: Array = bundle_data.value.nodes
	var parts: Array = rigs.entities[0].model_parts[0]
	if source.size() != parts.size(): return {"available": false}
	var depths := PackedInt32Array()
	var best_depth := source.size()
	var selected: ProjectionLight
	for index in source.size():
		var row: Dictionary = source[index]
		# A referenced model's independently admitted Part tree may insert an
		# earlier candidate. Wait for that tree's projection owner.
		if row.has("reference"): return {"available": false}
		var parent: int = row.parent
		var depth := depths[parent] + 1 if parent >= 0 else 0
		depths.append(depth)
		var light: Dictionary = row.light
		if depth >= best_depth or light.is_empty() or bool(light.get("ambientonly", false)):
			continue
		# The selected program has already enabled shadowing. Stock
		# SetShadows enables dynamic or affect-dynamic Parts and otherwise
		# preserves the constructor's original shadow flag.
		if not (light.get("isdynamic", 0) or light.get("affectdynamic", 0) or light.get("shadow", 0)):
			continue
		var part: Node3D = rigs.node_at(0, int(parts[index]))
		if not is_instance_valid(part): return {"available": false}
		var physical: ProjectionLight
		for child in part.get_children():
			if child is ProjectionLight:
				physical = child
				break
		if not is_instance_valid(physical) or not physical.is_inside_tree() or physical.is_queued_for_deletion():
			return {"available": false}
		best_depth = depth
		selected = physical
	# Authored order breaks equal depths, matching Gob::CollectLights BFS.
	return {"available": true, "light": selected}

func set_focused_fixture_lights(enabled: bool) -> void:
	for light in find_children("*", "OmniLight3D", true, false):
		if light is ProjectionLight:
			light.set_focused_fixture(enabled)

func set_part_local_pose(name: String,p: Array,q: Array) -> bool:
	var node:=node_for(0,name)
	return node!=null and rigs.set_manual_pose(0,node,Vector3(p[0],p[2],-p[1]),Quaternion(q[1],q[3],-q[2],q[0]))
func reset_part_world_orientation(name: String) -> bool:
	var node:=node_for(0,name)
	if node==null: return false
	var p:=node.global_position; node.position=Vector3.ZERO; node.quaternion=Quaternion.IDENTITY
	var base:=node.global_position; var inverse:=node.global_basis.orthonormalized().get_rotation_quaternion().inverse()
	return rigs.set_manual_pose(0,node,inverse*(p-base),inverse.normalized())
func attach_to(target: Node3D,flags: int=0,inherit_scale: bool=false) -> bool:
	if not installed or retired or not is_instance_valid(target) or flags not in [0,3]: return false
	anchor_node=target; anchor_flags=flags; anchor_scale=scale; anchor_inherit_scale=inherit_scale
	binding_valid=false
	set_meta("native_light_anchor",weakref(target))
	var raw := Basis(target.global_basis.orthonormalized().get_rotation_quaternion())
	if _effect_transform != null:
		anchor_scale = _effect_transform.base_scale
		_effect_transform.orientation = raw
		_publish_adjusted_pose()
	else:
		global_transform=Transform3D(raw.scaled(anchor_scale*(target.global_basis.get_scale() if anchor_inherit_scale else Vector3.ONE)),target.global_position)
	if reuse_binding_inputs:set_process(true)
	return true
func detach() -> void:
	anchor_node=null
	binding_valid=false
	if reuse_binding_inputs:set_process(false)
	if has_meta("native_light_anchor"): remove_meta("native_light_anchor")

func stock_shadow_gob_pose() -> Dictionary:
	if not installed or retired or not is_inside_tree():
		return {}
	var pose := global_transform
	if is_instance_valid(anchor_node):
		if anchor_flags!=0 or anchor_inherit_scale or anchor_scale!=Vector3.ONE or not anchor_node.is_inside_tree():
			return {}
		var current := anchor_node.global_transform
		# Stock Attach::Control writes the active Part world pose into the base
		# Gob (0x140054cb0). Mode 0 has no separate Gob visual interpolation here.
		var raw := Transform3D(Basis(current.basis.orthonormalized().get_rotation_quaternion()),current.origin)
		if pose!=raw:
			return {}
	elif has_meta("native_light_anchor"):
		return {}
	return {"raw":pose,"adjusted":pose}

func _process(_delta: float) -> void:
	if not is_instance_valid(anchor_node):
		if reuse_binding_inputs:binding_valid=false;set_process(false)
		return
	if _effect_transform != null:
		# In mode 3 the Gob retains its original raw orientation. Feeding
		# the previous adjusted basis back in would accumulate rotation.
		if anchor_flags == 0:
			_effect_transform.orientation = Basis(anchor_node.global_basis.orthonormalized().get_rotation_quaternion())
		_publish_adjusted_pose()
		return
	var source_transform:=anchor_node.global_transform
	# Mode3 intentionally consumes this model's rotation each update. Retain its
	# numeric evaluation path; mode0 can reuse an exact unchanged anchor/output.
	if reuse_binding_inputs and anchor_flags==0 and binding_input_flags==anchor_flags and binding_valid and source_transform==binding_anchor_transform and global_transform==binding_output_transform and anchor_scale==binding_input_scale and anchor_inherit_scale==binding_input_inherit:
		binding_reused+=1;return
	var rotation: Quaternion=(global_basis if anchor_flags==3 else anchor_node.global_basis).orthonormalized().get_rotation_quaternion()
	global_transform=Transform3D(Basis(rotation).scaled(anchor_scale*(anchor_node.global_basis.get_scale() if anchor_inherit_scale else Vector3.ONE)),anchor_node.global_position)
	if reuse_binding_inputs:
		binding_valid=true;binding_anchor_transform=source_transform;binding_output_transform=global_transform;binding_input_scale=anchor_scale;binding_input_inherit=anchor_inherit_scale;binding_input_flags=anchor_flags;binding_publications+=1
func retire() -> void:
	detach(); visible=false; set_process(false); super.retire()
