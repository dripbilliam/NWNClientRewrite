extends RefCounted

const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const StandardAlpha := preload("res://systems/native_render/actor_alpha/actor-alpha-standard.gd")
const EnhancedAlpha := preload("res://systems/native_render/actor_alpha/actor-alpha-enhanced.gd")
const Word := preload("res://systems/native_render/particle_math.gd")
const Held := preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const LegacyActor := preload("res://systems/native_render/native_stock_legacy_actor_material.gd")

const OWNER := &"native_stock_second_story_dynamic_parts"
const SOURCE := &"native_stock_second_story_dynamic_part_source"
const OPAQUE := 2
const ALPHA := 3
const TXI := 2022
const MTR := 2072

var _world: WeakRef
var _generation := -1
var _area := -1
var _gobs: Dictionary = {}

func watch(world: Node3D) -> bool:
	if _world != null or not is_instance_valid(world) or not world.is_inside_tree() or world.closed or world.retiring or world.generation < 0 or world.area_id < 0 or world.has_meta(OWNER) or not world.instances.is_empty():
		return false
	_world = weakref(world)
	_generation = world.generation
	_area = world.area_id
	world.set_meta(OWNER, weakref(self))
	world.instance_ready.connect(_accept)
	world.instance_removed.connect(_remove)
	return true

func _current() -> Node3D:
	var world: Node3D = _world.get_ref() if _world != null else null
	return world if is_instance_valid(world) and world.is_inside_tree() and not world.closed and not world.retiring and world.generation == _generation and world.area_id == _area else null

static func stamp(pool, mesh: MeshInstance3D, row: Dictionary, raster: Dictionary, flags: Variant) -> void:
	var world: Node = pool.publication_world.get_ref() if pool.publication_world != null else null
	if not is_instance_valid(world) or not world.has_meta(OWNER):
		return
	var owner := (world.get_meta(OWNER) as WeakRef).get_ref() as RefCounted
	if is_instance_valid(owner) and owner._current() == world:
		owner._stamp_current(world.catalog, mesh, row, raster, flags)

func _stamp_current(catalog, mesh: MeshInstance3D, row: Dictionary, raster: Dictionary, flags: Variant) -> void:
	var data: Dictionary = row.mesh
	if not flags is int or flags < 0 or flags > 255 or bool(data.get("transparency_hint", false)) or not row.get("garment_material", {}).is_empty() or not data.get("material_name") is String:
		return
	if not str(data.material_name).to_lower() in ["", "null"]:
		return
	var bitmap := str(data.get("material_bitmap", "")).to_lower()
	var textures: Array = data.get("textures", [])
	var primary := str(textures[0]).to_lower() if not textures.is_empty() else ""
	if bitmap == "null": bitmap = ""
	if primary == "null": primary = ""
	if bitmap != primary:
		return
	var has_alpha: Variant = false
	if not primary.is_empty():
		# Material::GetMaterialName falls back to the original bitmap. A TXI
		# can also select blending or a separate stock draw pass.
		if catalog == null or catalog.has_resource(primary, TXI) or catalog.has_resource(primary, MTR) or raster.get("reflection_alpha", false) or raster.has("stock_bumpy_shiny"):
			return
		var value: Dictionary = raster.get("value", {})
		var mean: Variant = value.get("stock_alpha_mean")
		match value.get("type"):
			2033:
				if not mean is float or not is_finite(mean) or mean < 0.0 or mean > 1.0: return
				has_alpha = mean < 1.0
			3:
				# PartTriMesh::GetIsOpaque tests the active Part alpha first.
				# A plain TGA can use that proof without a raster-wide alpha scan.
				has_alpha = null
			_:
				return
	var source := {"flags":flags,"texture_alpha":has_alpha,"material":mesh.material_override.get_instance_id()}
	source.make_read_only()
	mesh.set_meta(SOURCE, source)

func _accept(id: int, source: Dictionary, instance: Node3D) -> void:
	_gobs.erase(id)
	var world := _current()
	if world == null or not is_instance_valid(instance) or world.instances.get(id) != instance or int(source.get("objectType", -1)) != 5 or int(source.get("areaId", -1)) != _area or source.get("replicationRemoved", false) or not instance.has_method("renderer_alpha_model_indices"):
		return
	var began:=FrameProfile.begin()
	var parts: Array[WeakRef] = []
	if id==world.controlled_id and world.get_meta(LegacyActor.MODULAR_WORLD_SCOPE,-1)==_generation:
		var held:=Held.parts(world,instance)
		var modular:=LegacyActor.modular_player_parts(world,instance,held)
		for mesh: MeshInstance3D in modular: parts.append(weakref(mesh))
		if not parts.is_empty():
			# Explicitly a single Gob. Its installed primary model flags would
			# be needed to compare it against other Gobs in the sort.
			var held_refs: Array[WeakRef]=[]
			for mesh: MeshInstance3D in held: held_refs.append(weakref(mesh))
			_gobs[id]={"node":weakref(instance),"parts":parts,"flags":0,"lifetime":Lifetime.token(source),"modular":true}
			if not held_refs.is_empty():_gobs[id].held=held_refs
			FrameProfile.finish("instance_ready_second_story_ms",began)
			return
	var flags := -1
	for mesh: MeshInstance3D in instance.meshes:
		if mesh.get_meta("native_source_model_index", -1) != 0 or not mesh.has_meta(SOURCE):
			continue
		var captured: Dictionary = mesh.get_meta(SOURCE)
		flags = captured.flags
		parts.append(weakref(mesh))
	if not parts.is_empty():
		_gobs[id] = {"node":weakref(instance),"parts":parts,"flags":flags,"lifetime":Lifetime.token(source)}
	FrameProfile.finish("instance_ready_second_story_ms",began)

func _remove(id: int) -> void:
	_gobs.erase(id)

func admitted_modular_player(actor: Node3D) -> Array[MeshInstance3D]:
	var world:=_current()
	if world==null or not is_instance_valid(actor) or actor.retired or world.instances.get(world.controlled_id)!=actor \
		or world.desired.size()!=1 or world.instances.size()!=1:
		return []
	var gob: Dictionary=_gobs.get(world.controlled_id,{})
	if not gob.get("modular",false) or gob.node.get_ref()!=actor \
		or Lifetime.token(world.desired.get(world.controlled_id,{}).get("object",{}))!=gob.lifetime:
		return []
	var result: Array[MeshInstance3D]=[]
	for reference: WeakRef in gob.parts:
		var mesh:=reference.get_ref() as MeshInstance3D
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion() or LegacyActor.modular_player_source(world,actor,mesh).is_empty():
			return []
		result.append(mesh)
	if gob.has("held"):
		for reference: WeakRef in gob.held:
			var mesh:=reference.get_ref() as MeshInstance3D
			if not is_instance_valid(mesh) or mesh.is_queued_for_deletion() or Held.part_source(world,actor,mesh).is_empty():
				return []
			result.append(mesh)
	return result

static func _held_bucket(mesh: MeshInstance3D, actor: Node3D, world: Node3D) -> int:
	if Held.part_source(world,actor,mesh).is_empty():return 0
	var material:=mesh.material_override as ShaderMaterial
	var context: RefCounted=material.actor_alpha_context
	if context==null or not context.plain or mesh.transparency!=0.0 or material.actor_part_color.a!=1.0 or material.albedo_color.a!=1.0 \
		or material._stock_legacy_actor_base!=material.albedo_texture or material._stock_legacy_actor_reflection!=material.reflection_texture \
		or material._stock_legacy_actor_lights==null or material.get_shader_parameter("stock_legacy_early_light")!=material._stock_legacy_actor_lights:
		return 0
	return OPAQUE

static func _bucket(mesh: MeshInstance3D, instance: Node3D, modular_world: Node3D=null) -> int:
	if modular_world!=null:
		var verified:=LegacyActor.modular_player_source(modular_world,instance,mesh)
		if verified.is_empty(): return 0
		var active:=mesh.material_override as ShaderMaterial
		var context: RefCounted=active.actor_alpha_context
		if context==null or not context.plain or mesh.transparency!=0.0 or active.actor_part_color.a!=1.0 or active.albedo_color.a!=1.0 \
			or active._stock_legacy_actor_palette!=active.albedo_texture or active._stock_legacy_actor_lights==null \
			or active.get_shader_parameter("stock_legacy_early_light")!=active._stock_legacy_actor_lights:
			return 0
		return ALPHA
	var source: Dictionary = mesh.get_meta(SOURCE)
	var material := mesh.material_override
	if not is_instance_valid(material) or material.get_instance_id() != source.material or not (material is StandardAlpha or material is EnhancedAlpha):
		return 0
	var context = material.actor_alpha_context
	if context == null or context.closed or not context.plain or context.alpha != 1.0 or instance.actor_alpha == null or instance.actor_alpha.models.get(0) != context or mesh.transparency != 0.0:
		return 0
	var alpha: float = material.actor_part_color.a
	if not is_finite(alpha) or alpha <= 0.0 or alpha != material.albedo_color.a:
		return 0
	if alpha < 1.0 or source.texture_alpha == true:
		return ALPHA if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA else 0
	if source.texture_alpha == null:
		return 0
	return OPAQUE if material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED else 0

static func _group(flags: int) -> int:
	return (0 if flags & 4 else 4) | (flags & 1) << 1 | (flags & 8) >> 3

func collect(scope: Dictionary, eye: Vector3) -> Dictionary:
	var world := _current()
	if world == null or scope.get("generation") != _generation or scope.get("area_id") != _area or scope.get("world_id") != world.get_instance_id() or not eye.is_finite():
		return {"available":false}
	var modular_draw: bool=world.has_meta(LegacyActor.MODULAR_DRAW_FRAME) \
		and world.get_meta(LegacyActor.MODULAR_DRAW_FRAME)==Engine.get_process_frames()
	var gobs: Array[Dictionary] = []
	for id: int in _gobs:
		var gob: Dictionary = _gobs[id]
		var instance: Node3D = gob.node.get_ref()
		var source: Dictionary = world.desired.get(id, {}).get("object", {})
		var modular: bool=gob.get("modular",false)
		if modular and not modular_draw:continue
		if not is_instance_valid(instance) or instance.is_queued_for_deletion() or not instance.is_visible_in_tree() or world.instances.get(id) != instance or Lifetime.token(source) != gob.lifetime or int(source.get("areaId", -1)) != _area or source.get("replicationRemoved", false):
			if modular:return {"available":false}
			continue
		if modular and (world.get_meta(LegacyActor.MODULAR_WORLD_SCOPE,-1)!=_generation or id!=world.controlled_id \
			or world.desired.size()!=1 or world.instances.size()!=1):
			return {"available":false}
		var offset := eye - instance.global_position
		var distance := Word.f(Word.f(offset.x * offset.x) + Word.f(offset.y * offset.y))
		distance = Word.f(distance + Word.f(offset.z * offset.z))
		if not is_finite(distance):
			return {"available":false}
		gobs.append({"id":id,"instance":instance,"parts":gob.parts,"group":_group(gob.flags),"distance":distance,"order":gobs.size(),"modular":modular})
		if gob.has("held"): gobs.back().held=gob.held
	gobs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.group != b.group: return a.group < b.group
		if a.distance != b.distance: return a.distance > b.distance
		return a.order < b.order)
	var opaque: Array[Dictionary] = []
	var alpha: Array[Dictionary] = []
	var opaque_population := Vector2i.ZERO
	for gob: Dictionary in gobs:
		var opaque_begin := opaque.size()
		# The controlled primary has bucket 3 exclusively. The single held Gob
		# has bucket 2 exclusively, so no same-bucket Gob distance is needed.
		if gob.has("held"):
			for part: WeakRef in gob.held:
				var held:=part.get_ref() as MeshInstance3D
				if not is_instance_valid(held) or held.is_queued_for_deletion() or not held.is_visible_in_tree() or _held_bucket(held,gob.instance,world)!=OPAQUE:
					return {"available":false}
				var held_draw:={"part_id":held.get_instance_id(),"instance":held.get_instance(),"object":gob.id,"ordinal":opaque.size(),"alpha":1.0}
				held_draw.make_read_only()
				opaque.append(held_draw)
		for part: WeakRef in gob.parts:
			var mesh := part.get_ref() as MeshInstance3D
			if not is_instance_valid(mesh) or mesh.is_queued_for_deletion() or not mesh.is_visible_in_tree():
				if gob.modular:return {"available":false}
				continue
			var bucket := _bucket(mesh, gob.instance, world if gob.modular else null)
			if bucket == 0:
				if gob.modular: return {"available":false}
				continue
			var lane := opaque if bucket == OPAQUE else alpha
			var occurrence := {"part_id":mesh.get_instance_id(),"instance":mesh.get_instance(),"object":gob.id,"ordinal":lane.size(),"alpha":1.0}
			occurrence.make_read_only()
			lane.append(occurrence)
		var mesh_count: int = gob.instance.meshes.size()
		if not gob.modular and mesh_count > 0 and opaque.size() - opaque_begin == mesh_count:
			opaque_population.x += 1
			opaque_population.y += mesh_count
	opaque.make_read_only()
	alpha.make_read_only()
	return {"available":true,"opaque":opaque,"alpha":alpha,"opaque_population":opaque_population}

func close() -> void:
	var world: Node3D = _world.get_ref() if _world != null else null
	if is_instance_valid(world):
		world.instance_ready.disconnect(_accept)
		world.instance_removed.disconnect(_remove)
		world.remove_meta(OWNER)
	_world = null
	_gobs.clear()
