extends Node
## The active session supplies its own area definition and camera. No draw lists
## or Godot geometry are collected. Alloy owns its own Vulkan world window.
signal failed(reason: String)
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const BACKEND := &"NwnAlloy"

var _started := false
var _fault := ""
var _owner_id := 0
var _generation := -1
var _frames := 0
var _next_tile := 0
var _root: Window

func configure(viewport: Window) -> String:
	if DisplayServer.get_name() == "headless" or viewport.current_screen == DisplayServer.get_primary_screen():
		return "Alloy requires a secondary display"
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			return "Could not load the Alloy backend"
	for method in [&"start", &"begin_area", &"tile", &"draw", &"retire", &"shutdown", &"stats"]:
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
	return _accept(ClassDB.class_call_static(BACKEND, &"begin_area", _generation,
		int(definition.width), int(definition.height), float(definition.transition)))

func retire(owner: Node = null) -> void:
	if _owner_id == 0 or (owner != null and owner.get_instance_id() != _owner_id): return
	_root.transparent_bg = false
	_owner_id = 0
	_generation = -1
	_frames = 0
	_accept(ClassDB.class_call_static(BACKEND, &"retire"))

func _exit_tree() -> void:
	if not _started: return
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
	var until := Time.get_ticks_usec() + 4000
	while _next_tile < definition.tiles.size():
		var tile: Dictionary = definition.tiles[_next_tile]
		if not _accept(ClassDB.class_call_static(BACKEND, &"tile", int(tile.index),
				str(tile.model), int(tile.height), int(tile.orientation))): return
		_next_tile += 1
		if Time.get_ticks_usec() >= until: return
	var camera: Camera3D = session.get("camera")
	if not is_instance_valid(camera) or not camera.is_inside_tree() or camera != _root.get_camera_3d(): return
	if not world.ready_for_control() or _root.mode == Window.MODE_MINIMIZED: return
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
			eye.x, -eye.z, eye.y, target.x, -target.z, target.y, vertical)): return
	if _frames == 0:
		_root.transparent_bg = true
		print("ALLOY first world present ", stats())
	_frames += 1
