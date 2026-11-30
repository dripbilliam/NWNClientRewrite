extends RefCounted

const MeshPreparation := preload("res://systems/native_data/mesh_preparation.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const MappedChannels := preload("res://systems/native_render/native_static_mesh_mapped_channels.gd")
const COLOR_BYTES := 4
const DIRECTION_BYTES := 12
const DIRECTION_FORMAT := Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT

var bindings: Dictionary = {}
var _material_context: Dictionary = {}
var _materials: Dictionary = {}

func configure_vertex_material(context: Dictionary) -> void:
	if context == _material_context: return
	clear()
	_material_context = context.duplicate()

static func private_mesh(source: ArrayMesh, vertices: PackedFloat32Array, rgba: PackedByteArray, directions: PackedFloat32Array,
		mapped: bool = false) -> ArrayMesh:
	if source == null or source.get_surface_count() != 1 or source.get_blend_shape_count() != 0: return null
	if source.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES: return null
	var count := source.surface_get_array_len(0)
	if count <= 0: return null
	var arrays := source.surface_get_arrays(0)
	if arrays.size() != Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array: return null
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if positions.size() != count: return null
	if mapped:
		var channels := MappedChannels.project(source,arrays,vertices,rgba,directions)
		if channels.is_empty(): return null
		rgba = channels.rgba
		directions = channels.directions
	else:
		if vertices.size() != count * 3 or rgba.size() != count * COLOR_BYTES: return null
		if not directions.is_empty() and directions.size() != vertices.size(): return null
		for vertex in count:
			if positions[vertex] != MeshPreparation.point(vertices,vertex): return null
	var surfaces: Array = source.get("_surfaces")
	if surfaces.size() != 1: return null
	var surface: Dictionary = surfaces[0].duplicate()
	var old_format: int = surface.format
	if not directions.is_empty() and old_format & Mesh.ARRAY_FORMAT_CUSTOM3: return null
	var format := old_format | Mesh.ARRAY_FORMAT_COLOR
	if not directions.is_empty():
		# Stock direction hints carry raw XYZ floats. Leave the other custom
		# channels and all their format flags as the pooled model supplied them.
		format &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
		format |= Mesh.ARRAY_FORMAT_CUSTOM3 | DIRECTION_FORMAT
	var old_stride := RenderingServer.mesh_surface_get_format_attribute_stride(old_format,count)
	var stride := RenderingServer.mesh_surface_get_format_attribute_stride(format,count)
	var old_attributes: PackedByteArray = surface.get("attribute_data",PackedByteArray())
	var old_color_bytes := COLOR_BYTES if old_format & Mesh.ARRAY_FORMAT_COLOR else 0
	var direction_bytes := directions.to_byte_array()
	# COLOR is the first per-vertex attribute and CUSTOM3 the last. Preserve
	# every intervening byte, including existing UVs and custom payloads.
	if old_attributes.size() != old_stride * count or stride != old_stride - old_color_bytes + COLOR_BYTES + (0 if directions.is_empty() else DIRECTION_BYTES): return null
	if RenderingServer.mesh_surface_get_format_offset(format,count,Mesh.ARRAY_COLOR) != 0: return null
	if not directions.is_empty() and RenderingServer.mesh_surface_get_format_offset(format,count,Mesh.ARRAY_CUSTOM3) != stride - DIRECTION_BYTES: return null
	var attributes := PackedByteArray()
	attributes.resize(stride * count)
	for vertex in count:
		var target := vertex * stride
		for channel in COLOR_BYTES: attributes[target + channel] = rgba[vertex * COLOR_BYTES + channel]
		for byte in old_stride - old_color_bytes:
			attributes[target + COLOR_BYTES + byte] = old_attributes[vertex * old_stride + old_color_bytes + byte]
		if not directions.is_empty():
			for byte in DIRECTION_BYTES:
				attributes[target + stride - DIRECTION_BYTES + byte] = direction_bytes[vertex * DIRECTION_BYTES + byte]
	surface.format = format
	surface.attribute_data = attributes
	var result := ArrayMesh.new()
	result.resource_name = source.resource_name
	result.custom_aabb = source.custom_aabb
	result.set("_surfaces",[surface])
	if result.get_surface_count() != 1: return null
	result.surface_set_material(0,source.surface_get_material(0))
	result.surface_set_name(0,source.surface_get_name(0))
	result.shadow_mesh = source.shadow_mesh
	for key in source.get_meta_list(): result.set_meta(key,source.get_meta(key))
	return result

static func tile_is_current(world: Node3D, placement: Dictionary, instance: Node3D) -> bool:
	if not is_instance_valid(world) or world.closed or world.retiring: return false
	var terrain = world.terrain
	if not is_instance_valid(terrain) or terrain.closed or terrain.use_terrain_batches or terrain.static_scenery_mode != "individual": return false
	return placement.get("world_generation",-1) == world.generation and placement.get("terrain_generation",-1) == terrain.generation \
		and is_instance_valid(instance) and instance.is_inside_tree() and not instance.retired and not instance.is_queued_for_deletion() \
		and terrain.instances.get(placement.get("tile_index",-1)) == instance

func synchronize(world: Node3D, placements: Dictionary, outputs: Dictionary) -> void:
	if not Thread.is_main_thread(): return
	const StockFog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
	const StockEarly := preload("res://systems/native_render/native_stock_legacy_vertex_light.gd")
	if _material_context.has("stock_planar_fog"):
		var fog := _material_context.stock_planar_fog as StockFog
		if fog == null or not fog.ready(world):
			clear()
			return
	if _material_context.has("stock_early_vertex_lights"):
		var early := _material_context.stock_early_vertex_lights as StockEarly
		if early == null or not early.render_ready(world):
			clear()
			return
	var seen: Dictionary = {}
	for placement_id: int in outputs:
		var placement: Dictionary = placements.get(placement_id,{})
		if not placement.has("tile_index"): continue
		var instance: Node3D = placement.instance.get_ref()
		if not tile_is_current(world,placement,instance): continue
		var samples: Dictionary = {}
		for sample: Dictionary in outputs[placement_id]: samples[sample.part] = sample
		for part: Dictionary in placement.meshes:
			var geometry: MeshInstance3D = part.geometry.get_ref()
			var sample: Dictionary = samples.get(part.index,{})
			var source: WeakRef = part.get("original_mesh")
			if not is_instance_valid(geometry) or geometry.is_queued_for_deletion() or not instance.is_ancestor_of(geometry) or sample.is_empty() or source == null: continue
			var id := geometry.get_instance_id()
			var current: Dictionary = bindings.get(id,{})
			var original: ArrayMesh = source.get_ref() as ArrayMesh
			if original == null: continue
			var mapped: bool = original.has_meta("stock_normal_mapped_geometry") and _material_context.get("stock_mapped_bake_transport",false)
			if mapped and part.get("hint",0) not in [2,3]: continue
			var mapped_program: bool = mapped and _material_context.get("stock_mapped_bake_material",false)
			if not current.is_empty():
				if geometry.mesh != current.private_mesh or (mapped_program and geometry.material_override != current.private_material):
					# A newer publisher took ownership. Never replace its mesh from
					# this Part's old bake.
					_release(id)
					continue
				if current.rgba == sample.rgba and current.directions == sample.directions:
					seen[id] = true
					continue
			elif geometry.mesh != original: continue
			var replacement := private_mesh(original,part.vertices,sample.rgba,sample.directions,mapped)
			if replacement == null or not tile_is_current(world,placement,instance): continue
			var original_material: Material = geometry.material_override if current.is_empty() else current.original_material
			var private_material: ShaderMaterial = current.get("private_material")
			if mapped_program and (replacement.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM3) == 0: continue
			var can_derive_material: bool = sample.directions.is_empty() or mapped_program
			if private_material == null and geometry.material_override == original_material and not _material_context.is_empty() and can_derive_material and original_material is ModelMaterial:
				var material_key: Variant = original_material
				var material_inputs := _material_context
				var cutout: Dictionary = part.get("stock_cutout",{})
				if not mapped_program and _material_context.get("stock_static_cutouts",false) \
					and cutout.get("material_id",0) == original_material.get_instance_id():
					material_key = [original_material,cutout.raster_sha256]
					material_inputs = _material_context.merged({"stock_static_cutout":true})
				if mapped_program and geometry.has_meta(&"stock_legacy_baked_normal"):
					var normal: Dictionary = geometry.get_meta(&"stock_legacy_baked_normal")
					material_key = [original_material,normal.detail,normal.filter]
					material_inputs = _material_context.merged({"stock_mapped_bake_normal":normal})
				if not _materials.has(material_key):
					_materials[material_key] = original_material.private_baked_vertex_material(material_inputs)
				private_material = _materials[material_key]
				if private_material != null: geometry.material_override = private_material
			if mapped_program and private_material == null: continue
			if private_material != null and not can_derive_material:
				if geometry.material_override == private_material: geometry.material_override = original_material
				private_material = null
			geometry.mesh = replacement
			bindings[id] = {"placement":placement_id,"geometry":weakref(geometry),"original":original,"private_mesh":replacement,"rgba":sample.rgba,"directions":sample.directions,
				"original_material":original_material,"private_material":private_material}
			seen[id] = true
	for id: int in bindings.keys():
		if not seen.has(id): _release(id)

func retire(placement_id: int) -> void:
	for id: int in bindings.keys():
		if bindings[id].placement == placement_id: _release(id)

func clear() -> void:
	for id: int in bindings.keys(): _release(id)
	_materials.clear()

func _release(id: int) -> void:
	var current: Dictionary = bindings[id]
	bindings.erase(id)
	var geometry: MeshInstance3D = current.geometry.get_ref()
	if not is_instance_valid(geometry): return
	if geometry.mesh == current.private_mesh: geometry.mesh = current.original
	if current.private_material != null and geometry.material_override == current.private_material: geometry.material_override = current.original_material
