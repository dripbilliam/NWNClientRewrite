extends Node

const Relight := preload("res://systems/native_render/native_static_mesh_relight.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const Publication := preload("res://systems/native_render/native_static_mesh_relight_publication.gd")
const StockVector := preload("res://systems/native_data/native_model_lod_sphere.gd")
const LightPolicy := preload("res://systems/native_render/native_light_policy.gd")
const SCOPE := &"native_static_mesh_relight_scope"
const STAGED := &"native_static_mesh_relight_bundle"

var world_ref: WeakRef
var enabled := false
var placements: Dictionary = {}
var materials: Dictionary = {}
var outputs: Dictionary = {}
var publication: Publication

func attach(world: Node3D, publish_tile_meshes: bool = false, track_object_sources: bool = true) -> void:
	world_ref = weakref(world)
	if publish_tile_meshes: publication = Publication.new()
	world.terrain.tile_published.connect(_accept_tile)
	if track_object_sources:
		world.set_meta(SCOPE, true)
		world.instance_ready.connect(_accept_object)

static func stage_object(instance: Node3D, bundle: Dictionary) -> void:
	# Transit ownership only. The accepted-World signal takes the bundle; a
	# rejected placement frees its own staged data without enrollment.
	instance.set_meta(STAGED, bundle)

func _accept_tile(index: int, instance: Node3D) -> void:
	var world = world_ref.get_ref()
	if not is_instance_valid(world) or world.closed or world.retiring: return
	var terrain = world.terrain
	var model: String = terrain.definition.tiles[index].model
	accept(instance, terrain.bundles.get(model,{}), world.catalog, false, true)
	var id := instance.get_instance_id()
	if publication != null and placements.has(id):
		var placement: Dictionary = placements[id]
		placement.merge({"tile_index":index,"world_generation":world.generation,"terrain_generation":terrain.generation})
		for part: Dictionary in placement.meshes:
			var geometry: MeshInstance3D = part.geometry.get_ref()
			if is_instance_valid(geometry) and geometry.mesh is ArrayMesh: part.original_mesh = weakref(geometry.mesh)

func _accept_object(id: int, source: Dictionary, instance: Node3D) -> void:
	if not instance.has_meta(STAGED): return
	var bundle: Dictionary = instance.get_meta(STAGED)
	instance.remove_meta(STAGED)
	var world = world_ref.get_ref()
	if not is_instance_valid(world) or world.closed or world.retiring or world.instances.get(id) != instance: return
	if int(source.objectType) != 9: return
	var began:=FrameProfile.begin()
	accept(instance,bundle,world.catalog,instance.has_method("snapshot_placeable"))
	FrameProfile.finish("instance_ready_static_relight_ms",began)

func accept(instance: Node3D, bundle: Dictionary, catalog, rigged: bool, terrain: bool = false) -> void:
	var id := instance.get_instance_id()
	if placements.has(id): return
	var meshes: Array[Dictionary] = []
	var rows: Array = bundle.get("value",{}).get("nodes",[])
	var rig: Dictionary = instance.rigs.entities.get(instance.object_id,{}) if rigged else {}
	if rigged and (rig.get("models",[]).size() != 1 or not rig.get("skins",[]).is_empty()): return
	for geometry: MeshInstance3D in instance.meshes:
		var identity: Dictionary = geometry.get_meta("native_mesh_source",{})
		var index := int(identity.get("part_index",-1))
		if index < 0 or index >= rows.size() or identity.get("model_index",0) != 0: continue
		var row: Dictionary = rows[index]
		var mesh: Dictionary = row.mesh
		var volume: Variant = mesh.get("static_light_volume")
		if not volume is Vector4 or not volume.is_finite() or not mesh.get("render",false): continue
		if row.features.has("skin") or row.features.has("animated-mesh") or row.features.has("dangly") or row.scale != 1.0: continue
		var part: Node3D
		if rigged:
			var mapping: Variant = rig.models[0].part_source.parts
			if index >= mapping.size() or int(mapping[index]) < 0: continue
			part = rig.nodes[int(mapping[index])]
		else:
			if index >= instance.parts.size(): continue
			part = instance.parts[index]
		if not is_instance_valid(part): continue
		var context := material_source(catalog,mesh)
		if context.is_empty(): continue
		if mesh.static_light_hint == 0 and context.indirect_bump: continue
		if mesh.vertices.is_empty() or mesh.vertices.size() != mesh.normals.size(): continue
		var admitted := {"index":index,"part":weakref(part),"geometry":weakref(geometry),"volume":volume,
			"vertices":mesh.vertices,"normals":mesh.normals,"white":context.decal,"texture":context.name,
			"hint":int(mesh.static_light_hint),"seed":vector(row.selfillum)}
		if terrain and mesh.static_light_hint in [0,1]:
			var material: ShaderMaterial = geometry.material_override as ShaderMaterial
			var cutout := stock_cutout_source(catalog,row,bundle.get("textures",{}),material,context.get("alpha_mean_only",false))
			if not cutout.is_empty(): admitted.stock_cutout = cutout
		meshes.append(admitted)
	if meshes.is_empty(): return
	placements[id] = {"instance":weakref(instance),"meshes":meshes,"rigged":rigged}
	instance.tree_exiting.connect(_retire.bind(id),CONNECT_ONE_SHOT)

static func stock_cutout_source(catalog, row: Dictionary, rasters: Dictionary, material: ShaderMaterial,
		alpha_mean_only: bool = false) -> Dictionary:
	const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
	if not material is ModelMaterial or material.transparency not in [BaseMaterial3D.TRANSPARENCY_ALPHA,BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR] \
		or material.albedo_color.a != 1.0 or material.albedo_texture == null or material.reflection_alpha or not material.garment_blend.is_empty():
		return {}
	var mesh: Dictionary = row.mesh
	var textures: Array = mesh.textures
	if row.get("flags",0) != 33 or row.alpha != 1.0 or textures.is_empty() or str(mesh.material_name).to_lower() not in ["","null"]:
		return {}
	var primary := str(textures[0]).to_lower()
	if primary in ["","null"] or mesh.material_bitmap != primary or catalog.has_resource(primary,2072) \
		or (catalog.has_resource(primary,2022) and not alpha_mean_only):
		return {}
	for index in range(1,textures.size()):
		if str(textures[index]).to_lower() not in ["","null"]: return {}
	var raster: Dictionary = rasters.get(primary,{})
	var value: Dictionary = raster.get("value",{})
	var mean: Variant = value.get("stock_alpha_mean")
	var digest := str(raster.get("sha256",""))
	# The stock Basic supplies this mean to PartTriMesh::GetIsOpaque.
	# A transparent raster format or an authored hint alone does not.
	if value.get("type") != 2033 or not mean is float or not is_finite(mean) or not 0.0 <= mean or mean >= 1.0 \
		or digest.length() != 64 or raster.get("reflection_alpha",false) or raster.has("stock_bumpy_shiny"):
		return {}
	var admitted := {"material_id":material.get_instance_id(),"raster_sha256":digest}
	admitted.make_read_only()
	return admitted

func material_source(catalog, mesh: Dictionary) -> Dictionary:
	# This CPU pilot only admits direct raster material bindings. Named shared
	# material overrides must first supply their resolved mode and seed flag.
	var explicit := str(mesh.get("material_name",""))
	if explicit not in ["","null"] and catalog.has_resource(explicit,2072): return {}
	var textures: Array = mesh.get("textures",[])
	var name := str(textures[0]).to_lower() if not textures.is_empty() else ""
	if materials.has(name): return materials[name]
	var result := {"name":name,"decal":false,"indirect_bump":false}
	if name not in ["","null"] and catalog.has_resource(name,2022):
		var bytes: PackedByteArray = catalog.get_resource(name,2022)
		if not catalog.failure.is_empty(): return {}
		var text := bytes.get_string_from_ascii()
		result.decal = decal(text)
		# Compressed DDS overwrites Basic's parsed alpha mean. A sole valid
		# declaration cannot select a different material or draw operation.
		var line := text.strip_edges()
		var words := line.replace("\t"," ").split(" ",false)
		if not line.contains("\n") and not line.contains("\r") and words.size() == 2 \
			and words[0].to_lower() == "alphamean" and words[1].is_valid_float():
			var mean := words[1].to_float()
			result.alpha_mean_only = is_finite(mean) and mean>=0.0 and mean<=1.0
		# A nonzero authored hint is authoritative. Leave indirect bumpy
		# material-default hints out until the active shader record is known.
		var folded := text.to_lower()
		result.indirect_bump = folded.contains("bumpmaptexture") or folded.contains("bumpyshinytexture") or folded.contains("bumpreplacementtexture")
	materials[name] = result
	return result

static func decal(text: String) -> bool:
	# Material::Init / ParseField preserve the previous bool on an unrecognized
	# token. The shipped bool parser accepts these four values case-insensitively.
	var enabled := false
	for line in text.split("\n"):
		var tokens := line.replace("\t"," ").strip_edges().split(" ",false)
		if tokens.size() < 2 or tokens[0].nocasecmp_to("decal") != 0: continue
		match tokens[1].to_lower():
			"1", "true": enabled = true
			"0", "false": enabled = false
	return enabled

static func vector(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])

static func ordered_sources(focus) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in focus.members.values():
		var light = entry.light.get_ref()
		if not is_instance_valid(light) or not light.is_inside_tree() or light.is_queued_for_deletion(): continue
		var props: Dictionary = light.native_properties
		if props.get("isdynamic",-1) != 0: continue
		var raw_color: Variant = props.get("color")
		if not raw_color is Array or raw_color.size() < 3: continue
		var color := vector(raw_color)
		if color == Vector3.ZERO or not color.is_finite(): continue
		result.append({"id":light.get_instance_id(),"order":int(entry.publication_order),
			"position":StockVector.to_native(light.global_position),"color":color,
			"radius":LightPolicy.f(float(props.get("radius",0.0))),"ambient_only":props.get("ambientonly",0) != 0})
	# Publication serial survives in-place registration and authority updates.
	result.sort_custom(func(a: Dictionary,b: Dictionary): return a.order < b.order)
	return result

static func intersecting(center: Vector3, radius: float, lights: Array[Dictionary]) -> Array[Dictionary]:
	var admitted: Array[Dictionary] = []
	for light: Dictionary in lights:
		if StockVector.magnitude(light.position-center) < LightPolicy.f(radius + light.radius): admitted.append(light)
	return admitted

func set_baked_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	if not enabled:
		outputs.clear()
		if publication != null: publication.clear()

func refresh() -> void:
	var world = world_ref.get_ref() if world_ref != null else null
	if not enabled or not is_instance_valid(world) or world.closed or world.retiring:
		if publication != null: publication.clear()
		return
	var lights := ordered_sources(world.focus_lighting)
	var baked: Dictionary = {}
	for id: int in placements:
		var placement: Dictionary = placements[id]
		var instance = placement.instance.get_ref()
		if not is_instance_valid(instance) or instance.retired: continue
		var samples: Array[Dictionary] = []
		for mesh: Dictionary in placement.meshes:
			var part: Node3D = mesh.part.get_ref()
			if not is_instance_valid(mesh.geometry.get_ref()) or not is_instance_valid(part) or not part.global_basis.get_scale().is_equal_approx(Vector3.ONE): continue
			var seed: Variant = current_seed(instance,mesh,placement.rigged)
			if seed == null: continue
			var position := StockVector.to_native(part.global_position)
			var orientation := StockVector.to_native_orientation(part.global_basis.get_rotation_quaternion())
			var volume: Vector4 = mesh.volume
			# SpawnTile collapses the admitted static terrain's Part pose into
			# its original scene position. The rigid object input remains a
			# private source witness until its exact BSP eligibility is joined.
			var center := position + StockVector.rotate(orientation,Vector3(volume.x,volume.y,volume.z))
			var selected := intersecting(center,volume.w,lights)
			var result := Relight.bake(mesh.vertices,mesh.normals,position,orientation,seed,mesh.white,selected,mesh.hint)
			result.merge({"part":mesh.index,"seed":seed,"decal":mesh.white,"texture":mesh.texture,"light_ids":selected.map(func(light):return light.id)})
			samples.append(result)
		if not samples.is_empty(): baked[id] = samples
	outputs = baked
	if publication != null: publication.synchronize(world,placements,outputs)

static func current_seed(instance: Node3D, mesh: Dictionary, rigged: bool) -> Variant:
	if not rigged: return mesh.seed
	var entity: Dictionary = instance.rigs.entities.get(instance.object_id,{})
	if entity.get("models",[]).size() != 1: return null
	var owner = entity.models[0].get("native_owner")
	if owner == null or owner.closed or mesh.index >= owner.pose.parts.size(): return null
	var part: Dictionary = owner.pose.parts[mesh.index]
	if part.object != mesh.part.get_ref() or not part.fields.has(128): return null
	var channels: Array = owner.pose.read(part,128,3)
	return vector(channels) if channels.size() == 3 else null

func _retire(id: int) -> void:
	if publication != null: publication.retire(id)
	placements.erase(id)
	outputs.erase(id)

func close() -> void:
	if publication != null:
		publication.clear()
		publication = null
	var world = world_ref.get_ref() if world_ref != null else null
	if is_instance_valid(world):
		if world.instance_ready.is_connected(_accept_object):
			world.remove_meta(SCOPE)
			world.instance_ready.disconnect(_accept_object)
		if is_instance_valid(world.terrain) and world.terrain.tile_published.is_connected(_accept_tile): world.terrain.tile_published.disconnect(_accept_tile)
	world_ref = null
	placements.clear()
	materials.clear()
	outputs.clear()
	enabled = false

func _exit_tree() -> void: close()
