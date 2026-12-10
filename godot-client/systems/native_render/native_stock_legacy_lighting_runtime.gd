extends Node

signal state_changed

const Early := preload("res://systems/native_render/native_stock_legacy_vertex_light.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const Fog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
const Sources := preload("res://systems/native_render/native_static_mesh_relight_sources.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const Normal := preload("res://systems/native_render/native_stock_normal_draw.gd")
const Held := preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const ActorLegacy := preload("res://systems/native_render/native_stock_legacy_actor_material.gd")

var requested := true
var effective := true
var reason := "Waiting for the current area."
var _world: WeakRef
var _environment: WeakRef
var _epoch := -1
var _sources: Sources
var _early: Early
var _actor_lights: Early
var _actor_parts: Array[ShaderMaterial] = []
var _actor_palettes: Array[Texture2D] = []
var _actor_reflections: Array[Texture2D] = []
var _modular_actor_id := 0
var _ordered_scene: WeakRef
var _actor_light_frame := -1
var _pending_frame := -1
var _pending_draw: Callable
var _fog: Fog
var _grass_view: Node
var _mesh_ids: Dictionary = {}
var _authored_tiles: Dictionary = {}
var _restoring := false
var _prior_history := false
var _waiting_for_area_clock := false
var _closed := false

static func runtime_supported() -> bool:
	if RenderingServer.get_rendering_device()==null or RenderingServer.get_current_rendering_method()!="forward_plus" \
		or not ClassDB.class_exists("NwnLightHistory"): return false
	var probe = ClassDB.instantiate("NwnLightHistory")
	if probe==null: return false
	var features: Dictionary=probe.dispatch(2,{"request_legacy_early_lights":true,"request_legacy_water_schedule":true})
	probe.dispatch(8,{})
	return features.get("legacy_early_lighting_supported",false) and features.get("legacy_water_schedule_supported",false)

static func source_supported(catalog) -> bool:
	return Fog.source_matches(catalog) and Early.source_matches(catalog)

func watch(world: Node3D, value: bool, scene: Node=null) -> void:
	if _world!=null or not is_instance_valid(world) or world.terrain==null: return
	set_process(false)
	_world=weakref(world)
	_epoch=world.generation
	requested=value
	process_priority=world.focus_lighting.process_priority+1
	_sources=Sources.new()
	add_child(_sources)
	# This mode publishes only terrain bakes. The controlled actor owns its own lighting inputs.
	_sources.attach(world,true,false)
	world.set_meta(ActorLegacy.WORLD_SCOPE,_epoch)
	if is_instance_valid(scene) and scene.get_parent()==world:
		_ordered_scene=weakref(scene)
		world.set_meta(ActorLegacy.MODULAR_WORLD_SCOPE,_epoch)
	world.terrain.tile_published.connect(_tile_published)
	world.terrain.finished.connect(_terrain_finished)
	world.terrain.development_tile_reload_finished.connect(_terrain_reloaded)
	world.instance_ready.connect(_content_admitted)
	world.instance_removed.connect(_content_removed)
	world.instance_state_changed.connect(_content_changed)

func bind_environment(environment: Node) -> void:
	var world=_current_world()
	if world==null or not is_instance_valid(environment):return
	_environment=weakref(environment)
	_fog=Fog.new()
	if not _fog.bind(world,world.catalog): _set_reason("The area's installed lighting shaders are unsupported.")
	else: refresh_scope()

func request(value: bool) -> void:
	if requested==value:return
	requested=value
	if value: _restore_current()
	refresh_scope()

func refresh_scope() -> void:
	if _closed or _restoring:return
	var world=_current_world()
	if world==null:return
	var environment: Node=_environment.get_ref() if _environment!=null else null
	if not is_instance_valid(environment) or _fog==null or not _fog.ready(world):
		_suspend("This area needs the verified planar fog and camera.")
		return
	if not world.terrain.done:
		_suspend("Waiting for terrain lighting sources.")
		return
	if not world.terrain.definition.get("grass_materials",{}).is_empty() and not is_instance_valid(_grass_view):
		_suspend("Legacy grass lighting is unavailable in this area.")
		return
	if world.focus_lighting._input_registry.effective!="script":
		_suspend("This area needs the verified legacy light scheduler.")
		return
	var parts: Array[ShaderMaterial]=[]
	var palettes: Array[Texture2D]=[]
	var reflections: Array[Texture2D]=[]
	var modular_actor_id:=0
	if not world.desired.is_empty() or not world.instances.is_empty():
		var actor: Node3D=world.instances.get(world.controlled_id)
		var source: Dictionary=world.desired.get(world.controlled_id,{})
		if world.desired.size()==1 and world.instances.size()==1 and int(source.get("object",{}).get("objectType",0))==5 \
			and world.installed.get(world.controlled_id)==source.get("key") and world.ready_for_control():
			parts=ActorLegacy.parts(world,actor)
			if parts.is_empty() and _ordered_scene!=null and world.terrain.definition.get("grass_materials",{}).is_empty() \
				and _modular_draw_current(world):
				var scene: Node=_ordered_scene.get_ref()
				if is_instance_valid(scene):
					for mesh: MeshInstance3D in scene.admitted_modular_player(actor):
						var material:=mesh.material_override as ShaderMaterial
						parts.append(material)
						var reflective:=mesh.has_meta(Held.PART_SOURCE)
						palettes.append(null if reflective else material.albedo_texture)
						if reflective:
							reflections.resize(parts.size())
							reflections[parts.size()-1]=material.reflection_texture
					if not palettes.is_empty():modular_actor_id=actor.get_instance_id()
		if parts.is_empty():
			_suspend("Some current scene objects need the Enhanced renderer.")
			_actor_parts.clear()
			_actor_palettes.clear()
			_actor_reflections.clear()
			_modular_actor_id=0
			return
	if not _area_clock_ready(world,environment):
		_wait_for_area_clock()
		return
	_waiting_for_area_clock=false
	# Re-certify only on authoritative lifecycle events. Light samples can
	# change every frame while mesh ownership remains unchanged.
	if _mesh_ids.is_empty(): _mesh_ids=_eligible_tiles(world)
	if _mesh_ids.is_empty():
		_suspend("This area uses terrain materials outside the verified legacy profile.")
		return
	if _actor_parts!=parts or _actor_palettes!=palettes or _actor_reflections!=reflections or _modular_actor_id!=modular_actor_id:
		_restore_current()
		_actor_parts=parts
		_actor_palettes=palettes
		_actor_reflections=reflections
		_modular_actor_id=modular_actor_id
	_set_reason("")
	if not requested and _early==null: _arm(world,environment)

func _area_clock_ready(world: Node3D, environment: Node) -> bool:
	return environment.stock_legacy_light_clock_ready(world,world.get_viewport().get_camera_3d())

func _wait_for_area_clock() -> void:
	_suspend("The current Sun or Moon phase needs the Enhanced renderer.")
	if not requested and not _closed:
		_waiting_for_area_clock=true
		set_process(true)

func _suspend_unavailable_light(sampler: Early, value: String) -> void:
	if _closed or requested or _restoring or sampler==null or (sampler!=_early and sampler!=_actor_lights):
		return
	var world: Node3D=_current_world()
	var environment: Node=_environment.get_ref() if _environment!=null else null
	if world!=null and is_instance_valid(environment) and not _area_clock_ready(world,environment):
		_wait_for_area_clock()
	else:
		_suspend(value)

func _eligible_tiles(world: Node3D) -> Dictionary:
	var admitted: Dictionary={}
	if world.terrain.failed_tiles>0 or not world.terrain.diagnostics.errors.is_empty():return {}
	for index: int in world.terrain.instances:
		var instance: Node3D=world.terrain.instances[index]
		if _authored_tiles.get(index,0)!=instance.get_instance_id():return {}
		var placement: Dictionary=_sources.placements.get(instance.get_instance_id(),{})
		var mesh_sources: Dictionary={}
		for item: Dictionary in placement.get("meshes",[]):
			var geometry: MeshInstance3D=item.geometry.get_ref()
			if is_instance_valid(geometry):mesh_sources[geometry.get_instance_id()]=item
		for geometry: MeshInstance3D in instance.meshes:
			if not geometry.visible:continue
			var id:=geometry.get_instance_id()
			var source: Dictionary=mesh_sources.get(id,{})
			if source.is_empty():return {}
			var current: Dictionary=_sources.publication.bindings.get(id,{})
			var material: ModelMaterial=geometry.material_override as ModelMaterial if current.is_empty() else current.original_material as ModelMaterial
			var cutout: Dictionary=source.get("stock_cutout",{})
			if material==null or material.uses_godot_surface() or material.reflection_alpha or not material.garment_blend.is_empty() \
				or not material.native_surface_output:return {}
			if material.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED and cutout.get("material_id",0)!=material.get_instance_id():
				return {}
			if source.hint in [2,3]:
				var normal: Dictionary=geometry.get_meta(&"stock_legacy_baked_normal",material._stock_normal)
				if not geometry.mesh.has_meta("stock_normal_mapped_geometry") or normal.is_empty() \
					or normal.source.program!=Normal.Source.PROGRAM or normal.source.hint!=2:return {}
			admitted[id]=true
	return admitted

func _arm(world: Node3D,environment: Node) -> void:
	var camera:=world.get_viewport().get_camera_3d()
	if not is_instance_valid(camera) or camera!=environment.camera:
		_suspend("The current camera is unavailable.");return
	var early:=Early.new()
	if not early.bind(world.get_instance_id(),_epoch,camera.get_instance_id(),world.catalog):
		_set_reason("The current area could not bind the legacy shader source.");return
	var focus = world.focus_lighting
	var actor_sink := Callable()
	var actors: Early
	if not _actor_parts.is_empty():
		actors=Early.new()
		if not actors.bind(world.get_instance_id(),_epoch,camera.get_instance_id(),world.catalog,Early.ACTOR_PHASE):
			_set_reason("The current actor could not bind the legacy light source.");return
		actor_sink=_consume_actor.bind(actors,world.get_instance_id(),camera.get_instance_id())
	_prior_history=focus.history!=null
	if not environment.set_stock_legacy_lighting_enabled(world,true):return
	world.set_meta("native_enhanced_lighting",false)
	_early=early
	_actor_lights=actors
	var published: Callable=Callable() if _actor_palettes.is_empty() else _finish_prepared_modular_frame
	if not focus.set_stock_legacy_water_sink(_epoch,false,Callable(),_consume.bind(early,world.get_instance_id(),camera.get_instance_id()),actor_sink,published):
		_suspend("The current renderer cannot open the legacy light scheduler.")
	elif published.is_valid():
		set_process(true)

func _consume(frame: Dictionary,sampler: Early,world_id: int,camera_id: int) -> void:
	if _closed or requested or _restoring or sampler!=_early:return
	var world=_current_world()
	if world==null:return
	if not sampler.receive(frame,world_id,_epoch,camera_id) or not sampler.render_ready(world):
		_suspend_unavailable_light.call_deferred(sampler,"The authoritative legacy light frame is unavailable.")
		return
	if _actor_lights==null: _apply_legacy_materials(world,sampler)

func _consume_actor(frame: Dictionary,sampler: Early,world_id: int,camera_id: int) -> void:
	if _closed or requested or _restoring or sampler!=_actor_lights or _early==null:return
	var world=_current_world()
	if world==null:return
	if not sampler.receive(frame,world_id,_epoch,camera_id) or not sampler.render_ready(world) \
		or not _early.render_ready(world) or sampler._step!=_early._step+1:
		_suspend_unavailable_light.call_deferred(sampler,"The authoritative actor lighting phase is unavailable.")
		return
	if not _actor_palettes.is_empty():
		_actor_light_frame=Engine.get_process_frames()
		return
	_apply_legacy_materials(world,_early)

func _modular_draw_current(world: Node3D) -> bool:
	var actor: Node3D=world.instances.get(world.controlled_id)
	return world.desired.size()==1 and world.instances.size()==1 and is_instance_valid(actor) and actor.is_visible_in_tree() \
		and is_instance_valid(world.effects) \
		and world.effects.records.is_empty() and world.effects.queue.is_empty()

func defer_modular_draw(camera: Camera3D, present: Callable) -> bool:
	if requested or _actor_palettes.is_empty() or _actor_lights==null or not present.is_valid():return false
	var world=_current_world()
	if world==null or world.get_viewport().get_camera_3d()!=camera or not _modular_draw_current(world):
		_suspend("The current actor or effect scope needs the Enhanced renderer.")
		return false
	var frame:=Engine.get_process_frames()
	if _pending_frame==frame:return true
	_pending_frame=frame
	_pending_draw=present
	return true

func _finish_prepared_modular_frame() -> void:
	_finish_modular_draw(Engine.get_process_frames(),true)

func _process(_delta: float) -> void:
	# A deferred call from SceneTree.process_frame can drain before the light
	# Node's _process. Use its existing priority to complete only missed draws.
	if _pending_frame>=0:_finish_modular_draw(_pending_frame,false)
	if _waiting_for_area_clock:
		var world: Node3D=_current_world()
		var environment: Node=_environment.get_ref() if _environment!=null else null
		if requested or world==null or not is_instance_valid(environment):
			_waiting_for_area_clock=false
		elif _area_clock_ready(world,environment):
			_waiting_for_area_clock=false
			refresh_scope()
	if not _waiting_for_area_clock and _actor_lights==null and _pending_frame<0:set_process(false)

func _finish_modular_draw(frame: int, got_lights: bool) -> void:
	if _pending_frame!=frame:return
	var present:=_pending_draw
	_pending_draw=Callable()
	_pending_frame=-1
	var world=_current_world()
	if world==null or not present.is_valid() or frame!=Engine.get_process_frames():return
	if not got_lights or _actor_light_frame!=frame or _actor_lights==null or _early==null \
		or not _actor_lights.render_ready(world) or not _modular_draw_current(world):
		if _actor_lights!=null:
			_suspend_unavailable_light(_actor_lights,"The current actor lighting phase is unavailable.")
		else:
			_suspend("The current actor lighting phase is unavailable.")
		present.call()
		return
	_apply_legacy_materials(world,_early)
	if effective:
		present.call()
		return
	world.set_meta(ActorLegacy.MODULAR_DRAW_FRAME,frame)
	if present.call()!=frame:
		_suspend("The current actor draw order is unavailable.")

func _apply_legacy_materials(world: Node3D,sampler: Early) -> void:
	if not effective: return
	_sources.publication.configure_vertex_material({"stock_planar_fog":_fog,"stock_early_vertex_lights":sampler,
		"stock_mapped_bake_transport":true,"stock_mapped_bake_material":true,"stock_static_cutouts":true,"area_ambient":Vector3.ZERO,
		"area_diffuse":Vector3.ZERO,"area_direction":Vector3.UP,"scene_color":Vector3.ZERO,"discard":-1.0})
	_sources.set_baked_enabled(true)
	_sources.refresh()
	for id: int in _mesh_ids:
		if _sources.publication.bindings.get(id,{}).get("private_material")==null:
			_sources.set_baked_enabled(false)
			_suspend.call_deferred("A current terrain material cannot consume the legacy bake.")
			return
	for index in _actor_parts.size():
		var palette: Texture2D=_actor_palettes[index] if not _actor_palettes.is_empty() else null
		var environment_map: Texture2D=_actor_reflections[index] if index<_actor_reflections.size() else null
		if not _actor_parts[index].set_stock_legacy_actor_light(_actor_lights.texture,palette,environment_map):
			for accepted: ShaderMaterial in _actor_parts: accepted.set_stock_legacy_actor_light(null)
			_sources.set_baked_enabled(false)
			_suspend.call_deferred("A current actor material cannot consume legacy lighting.")
			return
	if is_instance_valid(_grass_view) and not _grass_view.begin_legacy_light(world,sampler,_fog):
		for part: ShaderMaterial in _actor_parts: part.set_stock_legacy_actor_light(null)
		_sources.set_baked_enabled(false)
		_suspend.call_deferred("The current grass draw cannot consume legacy lighting.")
		return
	effective=false
	state_changed.emit()

func update_stock_grass_view(owner: Node, camera: Camera3D, phase_frame: int) -> void:
	var world: Node3D = _current_world()
	if world == null or world.terrain.definition.get("grass_materials",{}).is_empty():
		return
	var admitted: bool = is_instance_valid(owner) and owner == world.stock_grass_world \
		and bool(owner.legacy_view_ready(world,camera,phase_frame)) \
		and is_instance_valid(world.effects) and world.effects.records.is_empty() and world.effects.queue.is_empty()
	if admitted:
		if owner != _grass_view:
			_grass_view = owner
			refresh_scope()
	elif is_instance_valid(_grass_view):
		_suspend("The current grass or draw-order scope is unavailable.")
		_grass_view = null

func stock_grass_lighting(world: Node3D) -> Dictionary:
	if _closed or _restoring or effective or not is_instance_valid(world) or world != _current_world() \
		or _early == null or not _early.render_ready(world) or _fog == null or not _fog.ready(world):
		return {}
	return {"lights": _early, "fog": _fog}

func _current_world():
	var world=_world.get_ref() if _world!=null else null
	return world if is_instance_valid(world) and world.generation==_epoch and not world.closed and not world.retiring else null

func _terrain_finished(_report: Dictionary) -> void: refresh_scope()
func _terrain_reloaded(_name: String, success: bool, _reason: String) -> void:
	if success: refresh_scope()
func _tile_published(index: int,instance: Node3D) -> void:
	var world=_current_world()
	if world==null:return
	var model: String=instance.get_meta("native_model_name", "")
	var bundle: Dictionary=world.terrain.bundles.get(model,{})
	var authored: Dictionary=bundle.get("value",{})
	# The loader releases immutable model bundles at AreaStream completion.
	# Retain only this tile's positive source/object identity.
	_authored_tiles.erase(index)
	if not authored.is_empty() and authored.get("animations",[]).is_empty() \
		and not authored.get("nodes",[]).any(func(part):return part.has("reference") or part.has("emitter")):
		_authored_tiles[index]=instance.get_instance_id()
	_mesh_ids.clear()
func _content_admitted(_id: int,_source: Dictionary,_instance: Node3D) -> void:
	var began:=FrameProfile.begin()
	refresh_scope()
	FrameProfile.finish("instance_ready_legacy_lighting_ms",began)
func _content_removed(_id: int) -> void: refresh_scope.call_deferred()
func _content_changed(id: int,_source: Dictionary) -> void:
	var world=_current_world()
	if world!=null and _modular_actor_id!=0 and id==world.controlled_id and reason.is_empty() \
		and world.installed.get(id)==world.desired.get(id,{}).get("key") and _modular_draw_current(world):
		var actor: Node3D=world.instances.get(id)
		if actor.get_instance_id()==_modular_actor_id:return
	refresh_scope()

func _set_reason(value: String) -> void:
	if reason==value:return
	reason=value
	state_changed.emit()

func _suspend(value: String) -> void:
	_waiting_for_area_clock=false
	_restore_current()
	_set_reason(value)

func _restore_current() -> void:
	if _early==null or _restoring:return
	_restoring=true
	if is_instance_valid(_grass_view):_grass_view.restore_legacy_light()
	for part: ShaderMaterial in _actor_parts: part.set_stock_legacy_actor_light(null)
	_sources.set_baked_enabled(false)
	var world=_current_world()
	if world!=null and world.has_meta(ActorLegacy.MODULAR_DRAW_FRAME):world.remove_meta(ActorLegacy.MODULAR_DRAW_FRAME)
	var environment: Node=_environment.get_ref() if _environment!=null else null
	_early=null
	_actor_lights=null
	_actor_light_frame=-1
	if _pending_frame<0:set_process(false)
	if world!=null:
		var focus = world.focus_lighting
		# The stock mode switch changes the schedule on one light history.
		# Keep its active slots and fades across Preview and Cancel.
		if _prior_history: focus.clear_stock_full_light_sink()
		else: focus.disable_history()
		world.set_meta("native_enhanced_lighting",true)
		if is_instance_valid(environment):environment.set_stock_legacy_lighting_enabled(world,false)
		if _prior_history:
			if focus.history==null: focus.enable_history(focus.history_maximum)
			if world.stock_shader_quality_pilot:world.pool.bind_stock_shader_quality_world(world)
	_prior_history=false
	_restoring=false
	if not effective:
		effective=true
		state_changed.emit()

func close() -> void:
	if _closed:return
	_restore_current()
	_closed=true
	var world=_current_world()
	if world!=null and world.get_meta(ActorLegacy.WORLD_SCOPE,-1)==_epoch:
		world.remove_meta(ActorLegacy.WORLD_SCOPE)
		if world.get_meta(ActorLegacy.MODULAR_WORLD_SCOPE,-1)==_epoch:world.remove_meta(ActorLegacy.MODULAR_WORLD_SCOPE)
	_pending_frame=-1
	_pending_draw=Callable()
	_waiting_for_area_clock=false
	_ordered_scene=null
	set_process(false)
	if is_instance_valid(_sources):_sources.close()
	_actor_parts.clear()
	_actor_palettes.clear()
	_actor_reflections.clear()
	_modular_actor_id=0
	_mesh_ids.clear()
	_authored_tiles.clear()

func _exit_tree() -> void:close()
