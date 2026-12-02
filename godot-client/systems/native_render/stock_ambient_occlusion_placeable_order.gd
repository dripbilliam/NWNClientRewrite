extends Node

const Base := preload("res://systems/native_render/base_world_scenery.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Tile := preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const Contract := preload("res://systems/native_render/native_material_contract.gd")
const Invalidation := preload("res://systems/native_render/static_draw_invalidation.gd")
const Order := preload("res://systems/native_render/native_stock_draw_phase.gd")
const SCOPE := &"native_stock_ao_placeable_order"
const STAGED := &"native_stock_ao_staged_placeable"

var _world: WeakRef
var _epoch := -1
var _area := -1
var _owners: Dictionary[int, Dictionary]
var _blocked: Dictionary[int, String]
var _parts := 0
var _revision := 0

func observe(world: Node3D) -> bool:
	if _world != null or not is_instance_valid(world) or not world.is_inside_tree() or world.closed or world.retiring \
		or not world.instances.is_empty() or world.has_meta(SCOPE) or world.base_draw_merge_enabled or world.generation < 0 or world.area_id < 0:
		return false
	_world = weakref(world)
	_epoch = world.generation
	_area = world.area_id
	world.set_meta(SCOPE,weakref(self))
	world.instance_ready.connect(_accept)
	world.instance_removed.connect(_remove)
	world.instance_state_changed.connect(_change)
	return true

func _active_world() -> Node3D:
	var world: Node3D = _world.get_ref() if _world != null else null
	return world if is_instance_valid(world) and not world.closed and not world.retiring and world.generation == _epoch and world.area_id == _area else null

static func _part(geometry: MeshInstance3D, row: Dictionary, catalog, textures: Dictionary) -> Dictionary:
	var mesh: Dictionary = row.mesh
	var names: Array = mesh.get("textures", [])
	if names.size() != 1 or row.get("flags") != 0x21 or row.get("alpha") != 1.0 \
		or mesh.get("transparency_hint",false) or not mesh.get("native_tilefade_available",false) or mesh.get("native_tilefade") != 0 \
		or str(mesh.get("material_name", "")).to_lower() not in ["", "null"]:
		return {}
	var bitmap := str(names[0]).to_lower()
	if bitmap in ["", "null"] or mesh.get("material_bitmap") != bitmap or catalog.has_resource(bitmap,2022) or catalog.has_resource(bitmap,2072):
		return {}
	var raster: Dictionary = textures.get(bitmap, {})
	var value: Dictionary = raster.get("value", {})
	var digest := str(raster.get("sha256", ""))
	# This branch uses the shipped Basic's decoded DDS header mean. TGA,
	# unknown formats and missing means stay outside this first proof.
	if value.get("type") != 2033 or value.get("stock_alpha_mean") != 1.0 or digest.length() != 64 \
		or raster.get("reflection_alpha",false) or raster.has("stock_bumpy_shiny"):
		return {}
	var material := geometry.material_override as ModelMaterial
	if material == null or not material.native_surface_output or material.uses_godot_surface() \
		or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or material.albedo_color.a != 1.0 \
		or material.albedo_texture == null or material.stock_keyhole_terrain or not material.garment_blend.is_empty() \
		or material.godot_reflection or material.reflection_alpha or material.next_pass != null or geometry.material_overlay != null \
		or geometry.mesh == null or geometry.mesh.get_surface_count() != 1 or geometry.get_active_material(0) != material \
		or !geometry.get_instance().is_valid() or geometry.transparency != 0.0:
		return {}
	var shader := Contract.describe(material.shader)
	if not shader.available:
		return {}
	var phase := Order.select(0,0,0,false,false)
	return {"instance":geometry.get_instance(),"material":material.get_instance_id(),"shader":shader.code_sha256,
		"bitmap":bitmap,"image":digest,"bucket":phase.bucket,"phase":phase.phase}

static func classify(placement: Node3D, catalog, bundle: Dictionary) -> Dictionary:
	var model: Dictionary = bundle.get("value", {})
	var resource := str(bundle.get("resource_name", ""))
	var digest := str(bundle.get("sha256", ""))
	if not is_instance_valid(placement) or placement.has_meta(Invalidation.OWNER) or placement.has_method("snapshot_placeable") \
		or not is_instance_valid(catalog) or not model.get("nodes") is Array or resource.is_empty() or digest.length() != 64 \
		or placement.get_meta("native_model_name", "") != resource or bundle.has("stock_model_lod") or not model.get("animations", []).is_empty() \
		or Tile.named_gob_marker(model,0) >= 0:
		return {"reason":"unsupported-model-owner"}
	var endpoints: Dictionary[int, MeshInstance3D]
	for geometry: MeshInstance3D in placement.meshes:
		var source: Dictionary = geometry.get_meta("native_mesh_source", {})
		if source.get("resource") != resource or source.get("model_index") != 0 or not source.get("part_index") is int \
			or endpoints.has(source.part_index):
			return {"reason":"unverified-physical-part"}
		endpoints[source.part_index] = geometry
	var parts: Array[Dictionary] = []
	for index in model.nodes.size():
		var row: Dictionary = model.nodes[index]
		if row.has("reference") or row.has("emitter"):
			return {"reason":"unverified-nested-part"}
		var mesh: Dictionary = row.get("mesh", {})
		if not mesh.get("render",false) or mesh.get("indices",[]).is_empty():
			continue
		if not endpoints.has(index):
			return {"reason":"unverified-physical-part"}
		var part := _part(endpoints[index],row,catalog,bundle.get("textures",{}))
		if part.is_empty():
			return {"reason":"unverified-material-order","part":row.get("name","")}
		parts.append(part)
	if parts.is_empty() or parts.size() != endpoints.size():
		return {"reason":"unverified-physical-part"}
	return {"reason":"","model":resource,"asset":digest,"parts":parts}

# The streamer has the exact bundle used for this physical clone. Persist
# only small scalar evidence until World either adopts or retires the clone.
static func stage(world: Node3D, placement: Node3D, bundle: Dictionary) -> void:
	var reference: WeakRef = world.get_meta(SCOPE,null)
	var owner = reference.get_ref() if reference != null else null
	if not is_instance_valid(owner) or owner._active_world() != world:
		return
	var id: int = placement.get_meta("world_object_id",-1)
	var wanted: Dictionary = world.desired.get(id,{})
	var source: Dictionary = wanted.get("object",{})
	if source.get("id") != id or not Base.classify(source,owner._area).base:
		return
	var token := Lifetime.token(source)
	if not (token[0][1] or token[1][1]):
		return
	var result := classify(placement,world.catalog,bundle)
	var summary := {"owner":owner.get_instance_id(),"physical":placement.get_instance_id(),"key":wanted.get("key"),
		"token":token,"reason":result.reason,"parts":result.get("parts",[]).size(),"asset":result.get("asset","")}
	summary.make_read_only()
	placement.set_meta(STAGED,summary)

func _accept(id: int, source: Dictionary, placement: Node3D) -> void:
	if not is_instance_valid(placement) or not placement.has_meta(STAGED):
		return
	var began:=FrameProfile.begin()
	_accept_staged(id,source,placement)
	FrameProfile.finish("instance_ready_stock_ao_ms",began)

func _accept_staged(id: int, source: Dictionary, placement: Node3D) -> void:
	var result: Dictionary = placement.get_meta(STAGED)
	placement.remove_meta(STAGED)
	var world := _active_world()
	if world == null or world.instances.get(id) != placement or result.owner != get_instance_id() \
		or source.get("id") != id or not Base.classify(source,_area).base:
		return
	var current: Dictionary = world.desired.get(id,{})
	if current.is_empty() or world.installed.get(id) != result.key or current.get("key") != result.key \
		or source.get("staticState") != current.object.get("staticState"):
		return
	var token := Lifetime.token(source)
	if token != result.token or token != Lifetime.token(current.object):
		return
	var physical := placement.get_instance_id()
	if physical != result.physical or _owners.get(id,{}).get("physical") == physical:
		return
	if _owners.has(id):
		_retire(id,_owners[id].physical)
	_revision += 1
	if not result.reason.is_empty():
		_blocked[id] = result.reason
		return
	_blocked.erase(id)
	_owners[id] = {"physical":physical,"node":weakref(placement),"parts":result.parts,"asset":result.asset}
	_parts += result.parts
	placement.set_meta(Invalidation.OWNER,weakref(self))
	var retiring := _retire.bind(id,physical)
	if not placement.tree_exiting.is_connected(retiring):
		placement.tree_exiting.connect(retiring,CONNECT_ONE_SHOT)

func certificate(camera: Camera3D) -> Dictionary:
	var world := _active_world()
	if world == null or not is_instance_valid(camera) or not camera.is_inside_tree() or not _blocked.is_empty() \
		or camera.get_viewport().get_camera_3d() != camera or camera.projection != Camera3D.PROJECTION_PERSPECTIVE \
		or camera.get_world_3d().scenario != world.get_world_3d().scenario:
		return {}
	var population: Dictionary = world.base_scenery_snapshot()
	if not population.get("complete",false) or population.get("hidden_resolved") != 0 \
		or population.get("instances_resolved") != _owners.size():
		return {}
	return {"policy":"stock-ordinary-opaque-placeables","world":world.get_instance_id(),"generation":_epoch,"area":_area,
		"camera":camera.get_instance_id(),"scenario":camera.get_world_3d().scenario,"population":population.population_revision,
		"revision":_revision,"placements":_owners.size(),"parts":_parts}

func _retire(id: int, physical: int) -> void:
	var entry: Dictionary = _owners.get(id,{})
	if entry.get("physical") != physical:
		return
	var placement: Node3D = entry.node.get_ref()
	if is_instance_valid(placement) and placement.has_meta(Invalidation.OWNER) \
		and placement.get_meta(Invalidation.OWNER).get_ref() == self:
		placement.remove_meta(Invalidation.OWNER)
	_owners.erase(id)
	_parts -= entry.parts
	_revision += 1

func _remove(id: int) -> void:
	_retire(id,_owners.get(id,{}).get("physical",0))
	_blocked.erase(id)

func _change(id: int, _source: Dictionary) -> void:
	_retire(id,_owners.get(id,{}).get("physical",0))

func withdraw_draw_owner(placement: Object, reason: String) -> void:
	var id: int = placement.get_meta("world_object_id", -1)
	var physical := placement.get_instance_id()
	if _owners.get(id,{}).get("physical") == physical:
		_retire(id,physical)
		_blocked[id] = reason

func close() -> void:
	var world: Node3D = _world.get_ref() if _world != null else null
	if is_instance_valid(world):
		if world.instance_ready.is_connected(_accept):
			world.instance_ready.disconnect(_accept)
		if world.instance_removed.is_connected(_remove):
			world.instance_removed.disconnect(_remove)
		if world.instance_state_changed.is_connected(_change):
			world.instance_state_changed.disconnect(_change)
		if world.has_meta(SCOPE) and world.get_meta(SCOPE).get_ref() == self:
			world.remove_meta(SCOPE)
	for id: int in _owners.keys():
		_remove(id)
	_blocked.clear()
	_world = null

func _exit_tree() -> void:
	close()
