extends Node
## The active session supplies its own area definition and camera. No draw lists
## or Godot geometry are collected. Alloy owns its own Vulkan world window.
signal failed(reason: String)
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const BACKEND := &"NwnAlloy"
const Objects := preload("res://systems/native_render/object_stream.gd")
const TileLights := preload("res://systems/native_render/tile_lights.gd")
const NWN_UP := Vector3(0, 0, 1)

var _started := false
var _fault := ""
var _owner_id := 0
var _generation := -1
var _frames := 0
var _next_tile := 0
var _root: Window
# Only object-stream publications enter this set. A hidden prop stays a candidate
# because disclosure and tree visibility can change between network messages.
var _prop_dirty: Dictionary[int, bool] = {}
var _placed: Dictionary[int, int] = {}
# PlaceableLights replaces its published plans rather than mutating them.
var _lights: Dictionary[int, Dictionary] = {}

func configure(viewport: Window) -> String:
	if DisplayServer.get_name() == "headless" or viewport.current_screen == DisplayServer.get_primary_screen():
		return "Alloy requires a secondary display"
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			return "Could not load the Alloy backend"
	for method in [&"start", &"begin_area", &"tile", &"tile_lights", &"place", &"pose", &"remove",
			&"light", &"unlight", &"draw", &"retire", &"shutdown", &"stats"]:
		if not ClassDB.class_has_method(BACKEND, method):
			return "Alloy is missing " + str(method)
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

func stats() -> Dictionary:
	if not _started: return {}
	var raw: Variant = ClassDB.class_call_static(BACKEND, &"stats")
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
			int(get_tree().native_point_shadow_limit()))):
		return false
	world.instance_ready.connect(_prop_changed)
	world.instance_state_changed.connect(_prop_changed)
	world.instance_removed.connect(_prop_removed)
	# The terrain definition may arrive after the first object publications.
	for id in world.instances:
		if world.desired.has(id): _prop_changed(id, world.desired[id].object)
	return true

func prop_count() -> int:
	return _placed.size()

func _prop_changed(id: int, source: Dictionary, _instance: Node3D = null) -> void:
	var kind := int(source.get("objectType", -1))
	if kind == 9 or kind == 10:
		_prop_dirty[id] = true
	elif _prop_dirty.has(id):
		_prop_removed(id)

func _prop_removed(id: int) -> void:
	if _prop_dirty.erase(id): _unplace(id)

func _unplace(id: int) -> bool:
	if not _placed.has(id): return true
	if _lights.has(id) and _lights[id].dynamic and not _unlight(id): return false
	if not _accept(ClassDB.class_call_static(BACKEND, &"remove", _generation, id)): return false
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
	return kind == 9 or (kind == 10 and instance.get("object_id") == id and instance.get("failure") == "" \
			and instance.get("installation_complete") == true and instance.get("rigs") != null)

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
	if is_instance_valid(world) and world.instance_ready.is_connected(_prop_changed):
		world.instance_ready.disconnect(_prop_changed)
		world.instance_state_changed.disconnect(_prop_changed)
		world.instance_removed.disconnect(_prop_removed)
	_prop_dirty.clear()
	for id in _placed.keys():
		if not _unplace(id): break
	_placed.clear()
	for id in _lights.keys():
		if not _unlight(id): break
	_lights.clear()
	_generation = -1
	_frames = 0
	_accept(ClassDB.class_call_static(BACKEND, &"retire"))

func _exit_tree() -> void:
	if not _started: return
	retire()
	_root.transparent_bg = false
	_root.transparent = false
	_accept(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_started = false

func _process(_delta: float) -> void:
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
	if not _sync_props(world) or not _sync_lights(world): return
	var camera: Camera3D = session.get("camera")
	if not is_instance_valid(camera) or not camera.is_inside_tree() or camera != _root.get_camera_3d(): return
	if not world.ready_for_control() or _root.mode == Window.MODE_MINIMIZED: return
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
	if not _accept(ClassDB.class_call_static(BACKEND, &"draw", size.x, size.y,
			eye.x, -eye.z, eye.y, target.x, -target.z, target.y, vertical,
			focus.x, -focus.z, focus.y)): return
	if _frames == 0:
		_root.transparent_bg = true
		print("ALLOY first world present ", stats())
	_frames += 1
