extends Node
## The active session supplies its own area definition and camera. No draw lists
## or Godot geometry are collected. Alloy owns its own Vulkan world window.
signal failed(reason: String)
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const BACKEND := &"NwnAlloy"
const GrassGeometry := preload("res://systems/native_render/native_grass_geometry.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Creatures := preload("res://systems/native_render/creature_stream.gd")
const Target := preload("res://systems/native_render/native_target_preview_shader.gd")
const TileLights := preload("res://systems/native_render/tile_lights.gd")
const NWN_UP := Vector3(0, 0, 1)

var _started := false
var _fault := ""
var _owner_id := 0
var _generation := -1
var _frames := 0
var _profile := false
# Live check only. Match the actor's backend coordinates to the exact
# presented frame, even when the next simulation step precedes the probe.
var checked_player := -1
var checked_position := Vector3.INF
var checked_direction := Vector2.INF
var publication_us := 0
var draw_us := 0
var published_world_ms := -1
var _target_visible := false
var _grass_mode := -1
var _grass_distance := -1.0
var _grass_density := -1.0
var _grass_wind := -1.0
var _grass_parting := false
var frame_count: int:
	get: return _frames
var _next_tile := 0
var _root: Window
# Only object-stream publications enter this set. A hidden prop stays a candidate
# because disclosure and tree visibility can change between network messages.
var _prop_dirty: Dictionary[int, bool] = {}
var _placed: Dictionary[int, int] = {}
var _creatures: Dictionary[int, bool] = {}
var _actors: Dictionary[int, Dictionary] = {}
var _glowing: Dictionary[int, Vector3] = {}
# PlaceableLights replaces its published plans rather than mutating them.
var _lights: Dictionary[int, Dictionary] = {}

func configure(viewport: Window) -> String:
	if DisplayServer.get_name() == "headless" or viewport.current_screen == DisplayServer.get_primary_screen():
		return "Alloy requires a secondary display"
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			return "Could not load the Alloy backend"
	for method in [&"start", &"begin_area", &"grass_options", &"grass_material", &"area_lights", &"area_fog", &"tile", &"tile_lights", &"place", &"pose", &"remove",
			&"actor", &"piece", &"dye", &"actor_pose", &"play_model", &"remove_actor",
			&"light", &"unlight", &"highlight", &"target", &"draw", &"retire", &"shutdown", &"stats", &"player_sample"]:
		if not ClassDB.class_has_method(BACKEND, method):
			return "Alloy is missing " + str(method)
	_profile = OS.get_cmdline_user_args().has("--alloy-live-check")
	_root = viewport
	_root.disable_3d = true
	process_priority = 999999
	return ""

func _accept(reply: Variant) -> bool:
	if reply is String and reply.is_empty(): return true
	if _fault.is_empty():
		_fault = "Alloy failed • " + str(reply).left(1600)
		printerr(_fault)
		set_process(false)
		failed.emit(_fault)
	return false

func player_sample() -> Dictionary:
	return _read_stats(&"player_sample")

func stats() -> Dictionary:
	return _read_stats(&"stats")

func _read_stats(method: StringName) -> Dictionary:
	if not _started: return {}
	var raw: Variant = ClassDB.class_call_static(BACKEND, method)
	if raw is String:
		var value: Variant = JSON.parse_string(raw)
		if value is Dictionary: return value
	_accept("Cannot read Alloy frame counters")
	return {}

func _begin(world, definition: Dictionary) -> bool:
	if not _started:
		var key := ""
		for layer in world.terrain.assets.catalog.layers:
			if layer.get("kind") == "key" and layer.get("source_name") == "nwn_base.key":
				key = str(layer.root).path_join("data/nwn_base.key")
				break
		if key.is_empty() or not FileAccess.file_exists(key):
			return _accept("The active game catalog has no installed base KEY")
		var handle := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, _root.get_window_id())
		_started = true
		if not _accept(ClassDB.class_call_static(BACKEND, &"start", ProjectSettings.globalize_path(key), handle)):
			return false
	_generation = world.generation
	_owner_id = world.get_instance_id()
	_next_tile = 0
	_frames = 0
	if not definition.has("network_area") or definition.tiles.size() != int(definition.width) * int(definition.height):
		return _accept("Expected the active server's complete tile grid")
	if not _accept(ClassDB.class_call_static(BACKEND, &"begin_area", _generation,
			int(definition.width), int(definition.height), float(definition.transition),
			int(get_tree().native_point_shadow_limit()), int(_profile))):
		return false
	# The session already resolved the SET default, network overrides and
	# disabled materials. CX takes the original surface IDs and NWN colours.
	if not definition.get("grass_materials") is Dictionary:
		return _accept("Missing grass definitions for the current area")
	for index: int in definition.grass_materials:
		var m: Dictionary = definition.grass_materials[index]
		var a: Vector3 = m.ambient
		var d: Vector3 = m.diffuse
		var q: Vector4 = m.quadrant_weights
		if not _accept(ClassDB.class_call_static(BACKEND, &"grass_material", _generation, index,
				m.texture, m.density, m.height, a.x, a.y, a.z, d.x, d.y, d.z, q.x, q.y, q.z, q.w)):
			return false
	world.instance_ready.connect(_object_changed)
	world.instance_state_changed.connect(_object_changed)
	world.instance_removed.connect(_object_removed)
	# The terrain definition may arrive after the first object publications.
	for id in world.instances:
		if world.desired.has(id): _object_changed(id, world.desired[id].object)
	return true

func prop_count() -> int:
	return _placed.size()

func owns_prop(id: int, owner: Node3D) -> bool:
	return is_instance_valid(owner) and _placed.get(id, 0) == owner.get_instance_id()

func actor_count() -> int:
	return _actors.size()

func has_actor(id: int) -> bool:
	return _actors.has(id)

func _object_changed(id: int, source: Dictionary, _instance: Node3D = null) -> void:
	var kind := int(source.get("objectType", -1))
	if kind == 5:
		_creatures[id] = true
	elif _creatures.erase(id):
		_remove_actor(id)
	if kind == 9 or kind == 10:
		_prop_dirty[id] = true
	elif _prop_dirty.erase(id):
		_unplace(id)

func _object_removed(id: int) -> void:
	if _creatures.erase(id): _remove_actor(id)
	if _prop_dirty.erase(id): _unplace(id)

func _unplace(id: int) -> bool:
	if not _placed.has(id): return true
	if _lights.has(id) and _lights[id].dynamic and not _unlight(id): return false
	if not _accept(ClassDB.class_call_static(BACKEND, &"remove", _generation, id)): return false
	_glowing.erase(id)
	_placed.erase(id)
	return true

func _admitted(world, id: int, instance: Variant) -> bool:
	if world.hidden.has(id) or not world.desired.has(id): return false
	var wanted: Dictionary = world.desired[id]
	var key: Variant = wanted.get("key")
	if not key is String or key.is_empty() or world.installed.get(id) != key: return false
	var source: Dictionary = wanted.object
	if source.get("id") != id or source.get("areaId") != world.area_id \
			or source.get("replicationRemoved", false) or source.get("destroyed", false):
		return false
	if not is_instance_valid(instance) or instance.get_parent() != world or instance.is_queued_for_deletion() \
			or not instance.is_visible_in_tree() or instance.get("retired") == true \
			or instance.get_meta(&"world_object_id", -1) != id:
		return false
	if instance.has_method("renderer_disclosure_opacity") and instance.renderer_disclosure_opacity() <= 0.0:
		return false
	var kind := int(source.objectType)
	return kind == 9 or ((kind == 5 or kind == 10) and instance.get("object_id") == id and instance.get("failure") == "" \
			and instance.get("installation_complete") == true and instance.get("rigs") != null)

func _remove_actor(id: int) -> bool:
	if not _actors.has(id): return true
	if not _accept(ClassDB.class_call_static(BACKEND, &"remove_actor", _generation, id)): return false
	_glowing.erase(id)
	_actors.erase(id)
	return true

func _piece(id: int, piece: Dictionary, catalog) -> bool:
	var options: Dictionary = piece.source_options
	var armour: bool = options.get("metal_palette", "") == "pal_armor01"
	var bitmap := str(options.get("item_plt", ""))
	var is_plt := not bitmap.is_empty()
	# As in AssetService, only the first available PLT candidate applies.
	# Worn parts try the ordinary raster of that same name first.
	for name in options.plt_candidates:
		if not catalog.has_resource(name, 6): continue
		bitmap = name
		is_plt = not armour or catalog.raster_location(name).is_empty()
		break
	if not _accept(ClassDB.class_call_static(BACKEND, &"piece", _generation, id,
			piece.source_model, piece.anchor, float(piece.get("scale", 1.0)), int(piece.follow),
			bitmap, int(is_plt), str(piece.get("reflectionMap", "")))): return false
	if not options.has("palette_colors"): return true
	var c: Array = options.palette_colors
	if c.size() != 10: return _accept("Expected ten palette colors for " + str(piece.source_model))
	return _accept(ClassDB.class_call_static(BACKEND, &"dye", _generation, id, int(armour),
		int(c[0]), int(c[1]), int(c[2]), int(c[3]), int(c[4]),
		int(c[5]), int(c[6]), int(c[7]), int(c[8]), int(c[9])))

func _play_model(id: int, index: int, clip: String, flags: int, speed: float, start: float) -> bool:
	return _accept(ClassDB.class_call_static(BACKEND, &"play_model", _generation, id, index, clip, flags, speed, start))

func _sync_playback(id: int, index: int, current: Dictionary, playback: Dictionary) -> bool:
	# The session's combat controller owns the selected NWN clip, including
	# animation replacements, attack sides, signed rates and gait changes.
	var clip := str(playback.get("clip", ""))
	if clip == "null": clip = ""
	if not clip.is_empty() and not playback.has("base_run_flags"):
		return _accept("Missing base run flags for actor " + str(id))
	var requested := int(playback.get("base_run_flags", 0))
	var flags := requested
	var speed := float(playback.get("speed", 1.0))
	var serial := int(playback.get("play_serial", 0))
	var start := float(playback.get("base_run_start", 0.0))
	if current.clip == clip:
		if clip.is_empty(): return true
		if current.serial == serial:
			# NoReuse applies to the original request, never a rate update.
			if current.flags == flags and current.speed == speed: return true
			flags &= ~64
			start = 0.0
	if not _play_model(id, index, clip, flags, speed, start): return false
	current.clip = clip
	current.flags = requested
	current.speed = speed
	current.serial = serial
	return true

# Both lists retain the filtered attachment order. Use the original index
# even for duplicate resources and when only a few pieces have animation.
func _sync_runs(id: int, runs: Array, entry: Dictionary) -> bool:
	var models: Array = entry.models
	if runs.size() != models.size():
		return _accept("Alloy model count differs from admitted rig for " + str(id))
	for index: int in entry.animated_models:
		if runs[index] == null: runs[index] = {"clip": ""}
		if not _sync_playback(id, index, runs[index], models[index]): return false
	return true

func _sync_actors(world) -> bool:
	var combat = world.combat
	for id in _creatures:
		var instance: Variant = world.instances.get(id)
		if not _admitted(world, id, instance) or not world.motion.objects.has(id):
			if not _remove_actor(id): return false
			continue
		var owner: int = instance.get_instance_id()
		var key: String = world.installed[id]
		if _actors.has(id) and (_actors[id].owner != owner or _actors[id].key != key):
			if not _remove_actor(id): return false
		if not _actors.has(id):
			var pieces: Array = instance.get_meta(Creatures.MODEL_PLAN_META, [])
			if pieces.is_empty(): return _accept("Missing NWN model plan for creature " + str(id))
			if not _accept(ClassDB.class_call_static(BACKEND, &"actor", _generation, id)): return false
			var runs: Array = []
			runs.resize(pieces.size())
			_actors[id] = {"owner": owner, "key": key, "runs": runs}
			for piece: Dictionary in pieces:
				if not _piece(id, piece, world.catalog): return false
		var current: Dictionary = _actors[id]
		var motion: Dictionary = world.motion.objects[id]
		var point: Vector3 = motion.render
		var facing: Vector3 = motion.orientation
		var yaw := -atan2(facing.x, facing.y)
		var visual_scale: float = instance.renderer_visual_scale()
		var opacity: float = instance.renderer_disclosure_opacity()
		if not current.has("position") or current.position != point or current.yaw != yaw \
				or current.visual_scale != visual_scale or current.opacity != opacity:
			if not _accept(ClassDB.class_call_static(BACKEND, &"actor_pose", _generation, id,
					point.x, point.y, point.z, yaw, visual_scale, opacity)): return false
			current.position = point
			current.yaw = yaw
			current.visual_scale = visual_scale
			current.opacity = opacity
		if is_instance_valid(combat) and combat.rigs.targets.get(id) == instance.rigs:
			if not _sync_runs(id, current.runs, combat.rigs.entities[id]): return false
	return true

func _publish_prop(id: int, source: Dictionary, instance: Node3D) -> bool:
	var state: Dictionary = source.get("replicated", {})
	var fixed: Dictionary = source.get("staticState", source.get("lightState", {}))
	var pos: Variant = state.get("position", fixed.get("position"))
	if not pos is Array or pos.size() < 3: return _unplace(id)
	var kind := int(source.objectType)
	var point := Vector3(pos[0], pos[1], pos[2])
	var rotation := Quaternion(NWN_UP, Objects.placement_yaw(state.get("orientation", fixed.get("orientation"))))
	var uniform_scale := 1.0
	if kind == 9:
		var channels := Objects.placeable_visual_channels(state.get("visualTransform"))
		if not channels.is_empty():
			# NWN root offset is local to the placement. Its own turns are Z, X, Y.
			point += rotation * Vector3(channels[6].value, channels[7].value, channels[8].value)
			rotation *= Quaternion(NWN_UP, deg_to_rad(float(channels[3].value)))
			rotation *= Quaternion(Vector3(1, 0, 0), deg_to_rad(float(channels[4].value)))
			rotation *= Quaternion(Vector3(0, 1, 0), deg_to_rad(float(channels[5].value)))
			uniform_scale = float(channels[0].value)
	if uniform_scale == 0.0: return _unplace(id)
	if not _placed.has(id):
		var resref := str(instance.get_meta(Objects.MODEL_RESREF_META, ""))
		if resref.is_empty(): return _accept("No appearance model for object " + str(id))
		if not _accept(ClassDB.class_call_static(BACKEND, &"place", _generation, id, resref, kind)): return false
		_placed[id] = instance.get_instance_id()
	return _accept(ClassDB.class_call_static(BACKEND, &"pose", _generation, id,
		point.x, point.y, point.z, rotation.x, rotation.y, rotation.z, rotation.w, uniform_scale))

func _sync_props(world) -> bool:
	for id in _prop_dirty:
		var instance: Variant = world.instances.get(id)
		if not _admitted(world, id, instance):
			if not _unplace(id): return false
			continue
		if _placed.has(id):
			if _placed[id] == instance.get_instance_id():
				if not _prop_dirty[id]: continue
			elif not _unplace(id): return false
		if not _publish_prop(id, world.desired[id].object, instance): return false
		_prop_dirty[id] = false
	return true

# Use the same network environment sample as the rest of the client. The
# authored vector is already in NWN coordinates and both colours are raw RGB.
func _area_lights(world) -> bool:
	var lighting = world.focus_lighting
	if not is_instance_valid(lighting) or lighting.history_environment == null: return false
	var environment = lighting.history_environment.get_ref()
	if not is_instance_valid(environment) or environment.sample.is_empty(): return false
	var sample: Dictionary = environment.sample
	var fields: Dictionary = environment.source.fields
	var night: bool = sample.isNight
	var ambient: Array = sample.ambient
	var diffuse: Array = sample.diffuse
	var curve: Vector3 = lighting.enhanced_curve
	var direction: Vector3 = environment.area_to_light()
	var limits: Dictionary = environment.range_state
	if limits.is_empty(): return false
	var fog: Array = sample.fog
	var flags := int(fields["8"])
	if flags < -2147483648 or flags > 0xffffffff:
		return _accept("Invalid NWN area flag word")
	if flags > 0x7fffffff: flags -= 0x100000000
	if not _accept(ClassDB.class_call_static(BACKEND, &"area_lights", _generation,
			flags, int(night), int(bool(fields.a8 if night else fields.c8)),
			ambient[0], ambient[1], ambient[2], diffuse[0], diffuse[1], diffuse[2],
			direction.x, direction.y, direction.z, curve.x, curve.y, curve.z)): return false
	return _accept(ClassDB.class_call_static(BACKEND, &"area_fog", _generation, int(lighting.only_light_owner() != 0),
			fog[0], fog[1], fog[2], sample.amount, limits.start, limits.end, limits.near, limits.far))

# Only use the activation and pointer data belonging to this desktop.
# The shader implementation lives in CX. No Godot material is submitted.
func _sync_target(session, world) -> bool:
	var value: Dictionary = Target.current
	if _frames > 0 and value.get("enabled", false) and is_instance_valid(session.gameplay_ui):
		var desktop = session.gameplay_ui.desktop
		if is_instance_valid(desktop) and not desktop.closed and desktop.generation == _generation \
				and Target.has_activation(desktop.get_instance_id()) \
				and desktop.target_preview_scope_current() and desktop.area_id == world.area_id \
				and desktop.actor_id == world.controlled_id and has_actor(world.controlled_id):
			var point: Vector3 = value.point
			var size: Vector2 = value["size"]
			var colour: Vector4 = value.color
			_target_visible = true
			return _accept(ClassDB.class_call_static(BACKEND, &"target", _generation, value.type,
					value.shape, value.flags, value.spellId, value.featId, size.x, size.y, value.range,
					point.x, point.y, point.z, colour.x, colour.y, colour.z, colour.w))
	if not _target_visible: return true
	_target_visible = false
	return _accept(ClassDB.class_call_static(BACKEND, &"target", _generation, 0, 0, 0, 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))

func owns_glow(id: int) -> bool:
	return _glowing.has(id)

func matches_tab(members: Dictionary, roots: int) -> bool:
	if _glowing.size() != roots: return false
	for id: int in _glowing:
		if not members.has(id): return false
	return true

func _sync_highlights(world, registry, camera: Camera3D) -> bool:
	var selection = registry.native_highlight if is_instance_valid(registry) else null
	var active: bool = is_instance_valid(selection) and not selection.closed and selection.camera != null \
			and selection.camera.get_ref() == camera and selection.glow_enabled and selection.style == "glow"
	if _glowing.is_empty() and (not active or selection.scene_glow_members().is_empty()): return true
	var wanted: Dictionary[int, Vector3] = {}
	if active:
		for id: int in selection.scene_glow_members():
			var owner: Node3D = world.instances.get(id)
			if not _admitted(world, id, owner) or registry.native_owners.get(id) != owner \
					or not registry.target_reveal_admitted(id, owner):
				continue
			if not owns_prop(id, owner) and (not _actors.has(id) or _actors[id].owner != owner.get_instance_id()):
				continue
			var colour: Variant = selection.scene_glow_colour(id, owner)
			if colour is Vector3 and colour.is_finite(): wanted[id] = colour
	for id in _glowing:
		if wanted.has(id): continue
		if not _accept(ClassDB.class_call_static(BACKEND, &"highlight", _generation, id, 0, 0.0, 0.0, 0.0)):
			return false
	for id in wanted:
		var rgb: Vector3 = wanted[id]
		if _glowing.has(id) and _glowing[id] == rgb: continue
		if not _accept(ClassDB.class_call_static(BACKEND, &"highlight", _generation, id, 1, rgb.x, rgb.y, rgb.z)):
			return false
	_glowing = wanted
	return true

func _unlight(id: int) -> bool:
	if not _accept(ClassDB.class_call_static(BACKEND, &"unlight", _generation, id)): return false
	_lights.erase(id)
	return true

func _sync_lights(world) -> bool:
	var source = world.placeable_lights
	var plans: Dictionary = source.configurations if is_instance_valid(source) and not source.closed else {}
	# Area records are independent of prop disclosure. Only local offsets require
	# an admitted owner, and Alloy follows that owner's pose without a second update.
	var active := 0
	for id in plans:
		var plan: Dictionary = plans[id]
		if plan.dynamic and not _placed.has(id): continue
		active += 1
		if _lights.has(id):
			var prior: Dictionary = _lights[id]
			if is_same(plan, prior): continue
			if prior.dynamic != plan.dynamic:
				if not _unlight(id): return false
			elif prior.color == plan.color and prior.offset == plan.offset \
					and (plan.dynamic or prior.position == plan.position):
				_lights[id] = plan
				continue
		var offset: Array = plan.offset
		var point := Vector3(offset[0], offset[1], offset[2])
		if not plan.dynamic:
			var pos: Array = plan.position
			point += Vector3(pos[0], pos[1], pos[2])
		var rgb: Array = plan.color
		if not _accept(ClassDB.class_call_static(BACKEND, &"light", _generation, id, int(plan.dynamic),
				point.x, point.y, point.z, rgb[0], rgb[1], rgb[2])): return false
		_lights[id] = plan
	if active < _lights.size():
		for id in _lights.keys():
			if not plans.has(id) or (plans[id].dynamic and not _placed.has(id)):
				if not _unlight(id): return false
	return true

func retire(owner: Node = null) -> void:
	if _owner_id == 0 or (owner != null and owner.get_instance_id() != _owner_id): return
	_root.transparent_bg = false
	var world = instance_from_id(_owner_id)
	_owner_id = 0
	if is_instance_valid(world) and world.instance_ready.is_connected(_object_changed):
		world.instance_ready.disconnect(_object_changed)
		world.instance_state_changed.disconnect(_object_changed)
		world.instance_removed.disconnect(_object_removed)
	_creatures.clear()
	for id in _actors.keys():
		if not _remove_actor(id): break
	_actors.clear()
	_prop_dirty.clear()
	for id in _placed.keys():
		if not _unplace(id): break
	_placed.clear()
	for id in _lights.keys():
		if not _unlight(id): break
	_lights.clear()
	_glowing.clear()
	_generation = -1
	published_world_ms = -1
	_target_visible = false
	checked_player = -1
	_grass_mode = -1
	_grass_distance = -1.0
	_frames = 0
	_accept(ClassDB.class_call_static(BACKEND, &"retire"))

func _exit_tree() -> void:
	if not _started: return
	retire()
	_root.transparent_bg = false
	_root.transparent = false
	_accept(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_started = false

func _process(delta: float) -> void:
	var session := get_tree()
	if session.get("closing") or not _fault.is_empty(): return
	if not _root.disable_3d:
		_root.disable_3d = true
		_accept("The session re-enabled the Godot 3D viewport")
		return
	var world = session.get("world")
	if not is_instance_valid(world) or world.retiring or world.closed or world.generation != session.get("epoch"):
		retire()
		return
	if _owner_id and (_owner_id != world.get_instance_id() or _generation != world.generation):
		retire()
		if not _fault.is_empty(): return
	if not is_instance_valid(world.terrain) or world.terrain.definition.is_empty(): return
	var definition: Dictionary = world.terrain.definition
	if not _owner_id and not _begin(world, definition): return
	var settings = session.get("render_settings")
	if not is_instance_valid(settings):
		_accept("Missing session grass settings")
		return
	if _grass_mode != settings.stock_grass_mode or _grass_distance != settings.stock_grass_distance \
			or _grass_density != settings.grass_density_scale or _grass_wind != settings.grass_wind_scale \
			or _grass_parting != settings.grass_character_parting:
		_grass_mode = settings.stock_grass_mode
		_grass_distance = settings.stock_grass_distance
		_grass_density = settings.grass_density_scale
		_grass_wind = settings.grass_wind_scale
		_grass_parting = settings.grass_character_parting
		if not _accept(ClassDB.class_call_static(BACKEND, &"grass_options", _generation, _grass_mode,
				_grass_distance, GrassGeometry.NEAR_SQUARED, _grass_density, _grass_wind, int(_grass_parting))): return
	# Submit each tile once on the session thread, using SET model names and
	# the server's integer heights and quarter turns in NWN coordinates.
	if _next_tile < definition.tiles.size() and world.terrain.light_table.get("orderedRows", []).is_empty():
		if world.terrain.light_table_job < 0:
			_accept("No LightColor rows for tile lights. " + str(world.terrain.failure))
		return
	var until := Time.get_ticks_usec() + 4000
	while _next_tile < definition.tiles.size():
		var tile: Dictionary = definition.tiles[_next_tile]
		var colors := TileLights.colors(tile.main_lights, world.terrain.light_table)
		if colors.size() != 2:
			_accept("Expected two main light colors for tile " + str(tile.index))
			return
		if not _accept(ClassDB.class_call_static(BACKEND, &"tile", int(tile.index),
				str(tile.model), int(tile.height), int(tile.orientation))): return
		if not _accept(ClassDB.class_call_static(BACKEND, &"tile_lights", _generation, int(tile.index),
				colors[0][0], colors[0][1], colors[0][2], colors[1][0], colors[1][1], colors[1][2])): return
		_next_tile += 1
		if Time.get_ticks_usec() >= until: return
	var publication_start := Time.get_ticks_usec() if _profile else 0
	# A client-area event can detach the previous clock or advance its scope
	# before snapshot preparation starts. Publish nothing from a mixed pair.
	if session.snapshot_transition_waiting(): return
	var clock = session.native_clock_runtime
	if clock == null or not clock.ready:
		if session.gameplay_presentation_allowed(): _accept("Missing active world clock for Alloy")
		return
	if not clock.module_present or not clock.area_present \
			or clock.current_scope != [session.session_connection, _generation, world.area_id]: return
	if clock.current_frame != Engine.get_process_frames():
		_accept("The active Alloy world clock did not advance to the current frame")
		return
	if not _area_lights(world): return
	if not _sync_props(world) or not _sync_actors(world) or not _sync_lights(world): return
	var camera: Camera3D = session.get("camera")
	if not is_instance_valid(camera) or not camera.is_inside_tree() or camera != _root.get_camera_3d(): return
	if not world.ready_for_control() or _root.mode == Window.MODE_MINIMIZED: return
	if not _sync_highlights(world, session.registry, camera): return
	var focus: Variant = world.shadow_focus().get("position")
	if not focus is Vector3 or not focus.is_finite():
		if session.gameplay_presentation_allowed():
			_accept("No controlled actor position for Alloy point shadows")
		return
	if _root.current_screen == DisplayServer.get_primary_screen():
		_accept("World window moved onto the primary display")
		return
	if not _root.transparent:
		_root.transparent = true
		if not _root.transparent:
			_accept("The game UI window refused transparency")
			return
	var eye := camera.global_position
	var target := eye - camera.global_basis.z
	var size := _root.size
	if size.x <= 0 or size.y <= 0: return
	var vertical := camera.fov
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		vertical = rad_to_deg(2.0 * atan(tan(deg_to_rad(vertical) * .5) * size.y / size.x))
	# The phase (day, dusk, night, dawn) is not the millisecond counter used
	# by CX's wave and motion shaders. Read this frame's existing snapshot.
	var timing: Dictionary = clock.reveal_timing()
	if not timing.get("ready", false) or timing.get("source") != "native-primary-world-snapshot-v1" \
			or timing.get("frame") != clock.current_frame or not timing.get("now_ms") is int \
			or timing.now_ms < 0 or timing.now_ms >= timing.get("day_length", 0):
		_accept("Missing world timer milliseconds for Alloy")
		return
	var wind_source = world.point_wind
	if not is_instance_valid(wind_source) or wind_source.closed:
		_accept("The current area has no wind owner")
		return
	if wind_source.native_owner == null or not wind_source.failure.is_empty():
		_accept("Area wind initialization failed • " + wind_source.failure)
		return
	var signature: Array = wind_source.area_signature
	if signature.size() != 7 or not (signature[0] is int or signature[0] is float) \
			or signature[0] != int(signature[0]) or int(signature[0]) not in [0, 1, 2, 3] \
			or wind_source.parameters.get("wind", []).size() != 3:
		_accept("Invalid accepted area wind • " + str(signature))
		return
	if not _sync_target(session, world): return
	var wind: Array = wind_source.parameters.wind
	var draw_start := Time.get_ticks_usec() if _profile else 0
	if not _accept(ClassDB.class_call_static(BACKEND, &"draw", size.x, size.y,
			eye.x, -eye.z, eye.y, target.x, -target.z, target.y, vertical,
			focus.x, -focus.z, focus.y, delta, int(world.controlled_id),
			timing.now_ms, wind[0], wind[1], wind[2])): return
	published_world_ms = timing.now_ms
	if _profile:
		publication_us = draw_start - publication_start
		draw_us = Time.get_ticks_usec() - draw_start
		checked_player = -1
		var player: Node3D = world.instances.get(world.controlled_id)
		if is_instance_valid(player) and world.motion.objects.has(world.controlled_id):
			var facing: Vector3 = world.motion.objects[world.controlled_id].orientation
			checked_position = Vector3(player.position.x, -player.position.z, player.position.y)
			checked_direction = Vector2(facing.x, facing.y)
			checked_player = int(world.controlled_id)
	if _frames == 0:
		_root.transparent_bg = true
		print("ALLOY first world present ", stats())
	_frames += 1
