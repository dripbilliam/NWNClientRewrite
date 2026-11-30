extends Node

const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const MaterialContract := preload("res://systems/native_render/native_material_contract.gd")
const TileAdmission := preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const Invalidation := preload("res://systems/native_render/static_draw_invalidation.gd")
const Order := preload("res://systems/native_render/native_stock_draw_phase.gd")
const Keyhole := preload("res://systems/native_render/native_keyhole_shader.gd")

var _terrain: WeakRef
var _generation := -1
var _tiles: Dictionary[int, Dictionary]
var _blocked: Dictionary[int, String]
var _revision := 0
var _water_revision := -1
var _late_water: Dictionary
var _keyhole_parts: Dictionary

func watch(terrain: Node3D) -> bool:
	if _terrain != null or not is_instance_valid(terrain) or not terrain.is_inside_tree() or terrain.closed \
		or not terrain.native_order_active() or terrain.static_scenery_mode != "individual" or not terrain.instances.is_empty():
		return false
	_terrain = weakref(terrain)
	_generation = terrain.generation
	terrain.tile_part_source_ready.connect(_admit)
	return true

func _active_terrain() -> Node3D:
	var terrain: Node3D = _terrain.get_ref() if _terrain != null else null
	return terrain if is_instance_valid(terrain) and not terrain.closed and terrain.generation == _generation else null

func certificate() -> Dictionary:
	var terrain := _active_terrain()
	if terrain == null or not terrain.done or terrain.failed_tiles != 0 or not _blocked.is_empty() \
		or _tiles.is_empty() or _tiles.size() != terrain.instances.size():
		return {}
	if _water_revision != _revision:
		var water := {}
		var keyhole := {}
		for tile: Dictionary in _tiles.values():
			water.merge(tile.late_water)
			keyhole.merge(tile.keyhole_parts)
		water.make_read_only()
		keyhole.make_read_only()
		_late_water = water
		_keyhole_parts = keyhole
		_water_revision = _revision
	return {"terrain": terrain.get_instance_id(), "generation": _generation,
		"scenario": terrain.get_world_3d().scenario, "revision": _revision, "tiles": _tiles.size(),
		"late_water": _late_water, "keyhole_parts": _keyhole_parts}

func view_certificate(world: Node3D, camera: Camera3D, keyhole_receiver: bool = false) -> Dictionary:
	if not is_instance_valid(world) or world.closed or world.retiring or world.base_draw_merge_enabled \
		or world.terrain != _active_terrain() or not is_instance_valid(camera) or not camera.is_inside_tree():
		return {}
	var viewport := camera.get_viewport()
	if viewport.get_camera_3d() != camera or camera.projection != Camera3D.PROJECTION_PERSPECTIVE:
		return {}
	var proof := certificate()
	if proof.is_empty() or proof.scenario != camera.get_world_3d().scenario:
		return {}
	var keyhole_offer := {}
	if not proof.keyhole_parts.is_empty() and Keyhole.draw_active():
		if not keyhole_receiver:
			return {}
		keyhole_offer = Keyhole.depth_offer(Engine.get_process_frames(),camera.get_camera_rid(),proof.keyhole_parts)
		if keyhole_offer.is_empty():
			return {}
	return {"policy": "stock-ordinary-opaque-terrain", "world": world.get_instance_id(),
		"generation": world.generation, "area": world.area_id, "camera": camera.get_instance_id(),
		"terrain": proof, "keyhole": keyhole_offer}

func diagnostic() -> Dictionary:
	return {"generation": _generation, "accepted_tiles": _tiles.size(), "rejected_tiles": _blocked.duplicate(), "revision": _revision}

static func _plain_bitmap(row: Dictionary, mesh: Dictionary) -> String:
	var names: Array = mesh.get("textures", [])
	if names.size() != 1:
		return ""
	var bitmap := str(names[0]).to_lower()
	var source: Dictionary = row.get("stock_vertex_light", {})
	if source.get("program") != "vslit/fslit" or source.get("bitmap") != bitmap \
		or str(source.get("raster_sha256", "")).length() != 64 or str(mesh.get("material_bitmap", "")).to_lower() != bitmap:
		return ""
	return bitmap

static func _part(geometry: MeshInstance3D, row: Dictionary, mesh: Dictionary) -> Dictionary:
	if row.get("flags") != 0x21 or row.get("alpha") != 1.0 or mesh.get("transparency_hint", false) \
		or mesh.get("native_tilefade") != 0 or not mesh.get("native_tilefade_available", false) \
		or str(mesh.get("material_name", "")) not in ["", "null"] or row.has("stock_bumpy_shiny_identity"):
		return {}
	var material := geometry.material_override as ModelMaterial
	if material == null or not material.native_surface_output or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
		or material.albedo_color.a != 1.0 or not material.garment_blend.is_empty() \
		or material.godot_reflection or material.reflection_alpha or material.next_pass != null or geometry.material_overlay != null \
		or geometry.mesh == null or geometry.mesh.get_surface_count() != 1 or geometry.get_active_material(0) != material:
		return {}
	var shader: Dictionary = MaterialContract.describe(material.shader)
	if not shader.available or not geometry.get_instance().is_valid():
		return {}
	var keyhole_depth := material.stock_keyhole_terrain
	if keyhole_depth and not shader.get("keyhole_depth",false):
		return {}
	var bitmap := _plain_bitmap(row, mesh)
	if bitmap.is_empty():
		# Generated opaque programs never use texture alpha to modify depth.
		# Preserve their ordinary draw even without a stock vertex-light row.
		var names: Array = mesh.get("textures", [])
		if (not keyhole_depth and not shader.get("opaque_depth", false)) or names.size() != 1:
			return {}
		bitmap = str(names[0]).to_lower()
		if bitmap in ["", "null"] or str(mesh.get("material_bitmap", "")).to_lower() != bitmap:
			return {}
	var route := Order.select(0, 0, 0, false, false)
	return {"geometry": geometry.get_instance(), "material": material.get_instance_id(), "shader": shader.code_sha256,
		"bitmap": bitmap, "image": row.get("stock_vertex_light", {}).get("raster_sha256", ""),
		"bucket": route.bucket, "phase": route.phase, "keyhole_depth": keyhole_depth}

static func _late_water_part(geometry: MeshInstance3D, row: Dictionary, identity: Variant) -> Dictionary:
	if not identity is String or identity.length() != 64 or row.get("stock_bumpy_shiny_identity") != identity \
		or row.get("flags") != 0x21 or row.get("alpha") != 1.0 or row.mesh.get("native_tilefade") != 0 \
		or not row.mesh.get("native_tilefade_available", false) or geometry.material_overlay != null \
		or geometry.mesh == null or geometry.mesh.get_surface_count() != 1 or not geometry.get_instance().is_valid() \
		or not geometry.mesh.get_rid().is_valid():
		return {}
	var ordinary := geometry.material_override
	if not is_instance_valid(ordinary) or not ordinary.get_rid().is_valid() \
			or ordinary.get_meta("stock_bumpy_shiny_binding", {}).get("identity") != identity:
		return {}
	var result := {"geometry": geometry.get_instance(), "mesh": geometry.mesh.get_rid(),
		"node": geometry.get_instance_id(), "identity": identity, "ordinary": ordinary.get_rid()}
	if ordinary.get("stock_keyhole_terrain") == true:
		var world_bounds := geometry.global_transform * geometry.get_aabb()
		if not world_bounds.is_finite():
			return {}
		result.keyhole_top = world_bounds.end.y
	result.make_read_only()
	return result

static func classify(placement: Node3D, authored: Dictionary, selected_tile_gob: bool) -> Dictionary:
	if not is_instance_valid(placement) or placement.has_meta(Invalidation.OWNER) or selected_tile_gob \
		or TileAdmission.named_gob_marker(authored, 0) >= 0 or not authored.get("animations", []).is_empty() \
		or not authored.get("nodes") is Array:
		return {"reason": "unsupported-placement"}
	var endpoints: Dictionary[int, MeshInstance3D]
	for endpoint: MeshInstance3D in placement.meshes:
		var identity: Dictionary = endpoint.get_meta("native_mesh_source", {})
		if not identity.get("part_index") is int or endpoints.has(identity.part_index):
			return {"reason": "unverified-render-endpoint"}
		endpoints[identity.part_index] = endpoint
	var parts: Array[Dictionary] = []
	var late_water := {}
	var keyhole_parts := {}
	var water_sources: Dictionary = authored.get("stock_bumpy_shiny_parts", {})
	for index in authored.nodes.size():
		var row: Dictionary = authored.nodes[index]
		if row.has("reference") or row.has("emitter"):
			return {"reason": "unsupported-reference-or-emitter"}
		var mesh: Dictionary = row.get("mesh", {})
		if not mesh.get("render", false) or mesh.get("indices", []).is_empty():
			continue
		if not endpoints.has(index):
			return {"reason": "unverified-render-endpoint"}
		if water_sources.has(index):
			var water := _late_water_part(endpoints[index],row,water_sources[index])
			if water.is_empty() or late_water.has(water.get("geometry")):
				return {"reason": "unverified-stock-water", "index": index, "part": row.get("name", "")}
			late_water[water.geometry] = water
			continue
		var part := _part(endpoints[index], row, mesh)
		if part.is_empty():
			return {"reason": "unsupported-material-order", "index": index, "part": row.get("name", "")}
		if part.keyhole_depth:
			if placement.get_meta(Keyhole.GEOMETRY_ORIGIN, false) != true:
				return {"reason": "unverified-keyhole-owner", "index": index, "part": row.get("name", "")}
			var geometry: MeshInstance3D = endpoints[index]
			var bounds := geometry.get_aabb()
			var mesh_id := geometry.mesh.get_rid()
			var material_id := geometry.material_override.get_rid()
			if not bounds.is_finite() or not mesh_id.is_valid() or not material_id.is_valid():
				return {"reason": "unverified-keyhole-material", "index": index, "part": row.get("name", "")}
			var depth := {"instance":part.geometry,"mesh":mesh_id,"material":material_id,"bounds":bounds}
			depth.make_read_only()
			keyhole_parts[geometry.get_instance_id()] = depth
		part.source_index = index
		parts.append(part)
	if endpoints.is_empty() or parts.size() + late_water.size() != endpoints.size():
		return {"reason": "unverified-render-endpoint"}
	late_water.make_read_only()
	keyhole_parts.make_read_only()
	return {"reason": "", "parts": parts, "late_water": late_water, "keyhole_parts": keyhole_parts}

func _admit(index: int, placement: Node3D, authored: Dictionary, selected_tile_gob: bool) -> void:
	var terrain := _active_terrain()
	if terrain == null or not is_instance_valid(placement) or terrain.instances.get(index) != placement:
		return
	var id := placement.get_instance_id()
	if _tiles.get(index, {}).get("id") == id:
		return
	var evidence := classify(placement, authored, selected_tile_gob)
	_revision += 1
	if not evidence.reason.is_empty():
		_tiles.erase(index)
		_blocked[index] = evidence.reason
		return
	_blocked.erase(index)
	_tiles[index] = {"id": id, "placement": weakref(placement), "parts": evidence.parts,
		"late_water": evidence.late_water, "keyhole_parts": evidence.keyhole_parts}
	placement.set_meta(Invalidation.OWNER, weakref(self))
	placement.tree_exiting.connect(_retire.bind(index, id), CONNECT_ONE_SHOT)

func _retire(index: int, id: int) -> void:
	var row: Dictionary = _tiles.get(index, {})
	if row.get("id") != id:
		return
	var placement: Node3D = row.placement.get_ref()
	if is_instance_valid(placement) and placement.has_meta(Invalidation.OWNER) \
		and placement.get_meta(Invalidation.OWNER).get_ref() == self:
		placement.remove_meta(Invalidation.OWNER)
	_tiles.erase(index)
	_revision += 1

func withdraw_draw_owner(placement: Object, reason: String) -> void:
	var index: int = placement.get_meta("native_tile_index", -1)
	var id := placement.get_instance_id()
	if _tiles.get(index, {}).get("id") == id:
		_retire(index, id)
		_blocked[index] = reason

func close() -> void:
	var terrain: Node3D = _terrain.get_ref() if _terrain != null else null
	if is_instance_valid(terrain) and terrain.tile_part_source_ready.is_connected(_admit):
		terrain.tile_part_source_ready.disconnect(_admit)
	for index: int in _tiles.keys():
		_retire(index, _tiles[index].id)
	_blocked.clear()
	_terrain = null
	_generation = -1

func _exit_tree() -> void:
	close()
