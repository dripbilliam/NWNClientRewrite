extends "res://tools/alloy/pose_gameplay_check.gd"

# Installed content, real client windows and input. No network session.
const Presenter := preload("res://tools/alloy/live_world.gd")
const BACKEND := Presenter.BACKEND
const Terrain := preload("res://tools/alloy/window_terrain.gd")
const Props := preload("res://tools/alloy/window_placeables.gd")
const Retirement := preload("res://systems/native_render/world_retirement.gd")
const AreaEnvironment := preload("res://systems/area_environment.gd")
var _clock: AreaEnvironment
var _header := {}
const LightPolicy := preload("res://systems/native_render/native_light_policy.gd")
const STOCK_FOV := 45.0
var _presenter: Presenter
var _cover := preload("res://systems/native_loading_screen.gd").new()
var controller := preload("res://systems/camera_controller.gd").new()
var camera_cutscene := false
# This window has a test HUD, no gameplay menus and no software cursor.
var gameplay_ui: Node
var pregame_pointer: Node
var _camera := Camera3D.new()
var _keyhole := preload("res://systems/native_render/native_keyhole_policy.gd").new()
var _hud := Button.new()
var _clicks := 0
var _walked := 0.0
var _initial_ui := 0
var _area := ""
var _start := Vector3(5, 5, 0)

func playing_options_blocks_gameplay() -> bool:
	return false

func _creature(id: int) -> Dictionary:
	var row := super._creature(id)
	row.areaId = _world.area_id
	if id == WIZARD_ID:
		row.replicated.position = [_start.x, _start.y, _start.z]
		row.replicated.field700 = 0 # This fixture walks outside combat.
	return row

func _step_motion(seconds: float) -> void:
	_world._profile_process(seconds)
	for owner in _world.instances.values():
		if owner is Actor: owner.rigs._update(seconds)

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("The window check requires a graphical Alloy session")
		quit(1)
		return
	root.set_flag(Window.FLAG_NO_FOCUS, true)
	root.title = "NWNAnalog Alloy window check"
	# The terrain and actors need their area header before _open_window.
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"):
			quit(1)
			return
	if "--dense" in OS.get_cmdline_user_args():
		_area = "dense_b" if "--area-b" in OS.get_cmdline_user_args() else "dense_a"
		_start = Vector3(50,40,0)
		var staged := "--staged-dense" in OS.get_cmdline_user_args()
		var home := ".cache/alloy-host/denseperf" if staged else "runtime-logs/dense-performance-server"
		var module := ProjectSettings.globalize_path("res://../" + home + "/modules/DensePerf.mod").simplify_path()
		if not _check(_catalog.mount_erf(module, 4000000), "DensePerf module " + _catalog.failure):
			quit(1)
			return
		if staged: print("ALLOY staged terrain ", FileAccess.get_sha256(module))
	await super._run()

func _ok(error: String) -> bool:
	return _check(error.is_empty(), error)

func _load_population() -> bool:
	if ClassDB.class_call_static(BACKEND, &"area_clock_version") == 18:
		var packet_path := OS.get_environment("NWNANALOG_WINDOW_AREAS")
		if not _check(not _area.is_empty() and FileAccess.file_exists(packet_path),
				"CX window check requires --dense and its ClientArea messages"): return false
		var packets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(packet_path))
		var index: int = _world.generation - GENERATION
		if not _check(packets.moduleName == "DensePerf.mod" and packets.areas.size() == 3 and index in [0, 1, 2],
				"wrong DensePerf area packet sequence"): return false
		var visit: Dictionary = packets.areas[index]
		if not _check(visit.name == _area and visit.generation == index + 1, "wrong DensePerf visit"): return false
		_header = visit.area
		_world.area_id = int(_header.id)
		_world.set_meta(&"alloy_area_clock", 18)
	if not _area.is_empty() and not _ok(await Terrain.prepare(self, _world, _catalog, _area)): return false
	if not await super._load_population(): return false
	var focus = _world.focus_lighting
	return _check(not focus.has_method("enable_history") and not focus.has_method("disable_history")
			and not focus.has_method("history_frame") and not focus.has_method("set_blind_lights")
			and not focus.has_method("only_light_owner") and not focus.has_method("set_stock_full_light_sink")
			and not focus.has_method("set_stock_legacy_water_sink") and "blind_light_owner" not in focus
			and "history" not in focus and "history_result" not in focus and "history_environment" not in focus,
			"blind light ownership or duplicate light history")

func _open_window() -> bool:
	_presenter = Presenter.new()
	if not _ok(_presenter.configure(root)): return false
	# present_world reads this window's session and GUI lifetime. The test
	# advances the scene itself so only one owner can request a draw.
	root.add_child(_presenter)
	_presenter.set_process(false)
	root.add_child(_cover)
	_cover.require_world_present(true)
	_cover.set_show_world_while_loading(true)
	_cover.begin(_world.generation, _area)
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, root.get_window_id())
	_initial_ui = hwnd
	if not _ok(ClassDB.class_call_static(BACKEND, &"start", hwnd, 4)): return false
	_presenter._started = true
	return await _open_area()

func _open_area() -> bool:
	var generation := _world.generation
	_presenter._generation = generation
	_presenter._owner_id = _world.get_instance_id()
	if not _area.is_empty():
		if not _ok(await Terrain.publish(self, _world, _area, generation)): return false
	else:
		if not _ok(ClassDB.class_call_static(BACKEND, &"begin_area", generation, 1, 2, 5.0, 0, _catalog)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"grass_options", generation, 0, 900.0, 225.0, 0.0, 0.0, 0)): return false
		var tiles := []
		for i in 2:
			if not _ok(ClassDB.class_call_static(BACKEND, &"place_tile", generation, i, "ttr01_p03_01", 0, 0,
					0.0, 0.0, 0.0, 0.0, 0.0, 0.0, "", 0, 0, 0)): return false
			tiles.append({"model":"ttr01_p03_01", "orientation":0, "position":Vector3(5,0,-5-10*i)})
		_world.catalog = _catalog
		_world._terrain_definition_ready({"width":1, "height":2, "models":{"ttr01_p03_01":[0,1]}, "tiles":tiles})
		var deadline := Time.get_ticks_msec() + 15000
		while not _world.surface.done and Time.get_ticks_msec() < deadline: await process_frame
	if not _check(_world.surface.ready(), "window walkmesh " + str(_world.surface.stats.errors)): return false
	_presenter.bind_camera(_camera, _registry, _world)
	_registry.register_walkmesh(_world.surface)
	if _presenter.area_clock_version == 18:
		var definition: Dictionary = _world.terrain.definition
		if not _check(_header.resRef == _area and _header.tileset == definition.tileset_name
				and _header.width == definition.width and _header.height == definition.height
				and _header.fields["8"] == definition.area.Flags, "DensePerf header mismatch"): return false
		_clock = AreaEnvironment.new()
		_world.add_child(_clock)
		_clock.configure({}, _world)
		_clock.set_process(false)
		_clock.camera = _camera
		_clock.controller = controller
		if not _check(_clock.receive({"revision":1, "state":{"fields":_header.fields,
				"time":{"timeOfDay":1, "transition":0}, "minutesPerHour":1, "elapsed":0}}),
				"CX area header rejected"): return false
	else:
		var curve := LightPolicy.DEFAULT_CURVE
		if not _ok(ClassDB.class_call_static(BACKEND, &"area_lights", generation, 0, 0, 1,
				0.35, 0.35, 0.35, 0.65, 0.65, 0.65, 0.5, -0.45, 1.0, curve.x, curve.y, curve.z)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"area_fog", generation, 0.0, 0.0, 0.0, 0.0, 40.0, 60.0, 0.5, 80.0)): return false
		if not _ok(ClassDB.class_call_static(BACKEND, &"tile_time", generation, 1, 1, 0, 0.0, 60.0)): return false
	_world.catalog = _catalog
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	if not _check(_presenter._bind_objects(_world), "world publication " + _presenter._fault): return false
	if not _area.is_empty():
		if not _ok(await Props.publish(self, _world, _presenter, _catalog, _area)): return false
	return true

func _frame() -> bool:
	var dt := minf(root.get_process_delta_time(), 0.05)
	_step_motion(dt)
	if is_instance_valid(_clock):
		_clock.advance(dt)
		if not _ok(_clock.sample_cx_lighting(_world, _world.generation, dt)): return false
		if not _ok(_clock.publish_alloy_environment(_world, _world.generation)): return false
	var motion: Dictionary = _world.motion.objects[WIZARD_ID]
	var previous := int(_presenter._follow_receipt.solves) if _presenter._follow_ready else 0
	controller.follow_frame(_actor, dt, 1.0, {}, {})
	if not _check(_presenter._sync_props(_world) and _presenter._sync_actors(_world, dt, motion.render,
			Presenter.SecondStory.DEFAULT, self, STOCK_FOV), "world publication " + _presenter._fault): return false
	# CX admits new bodies after the scene walk. Wait for its first follow solve.
	if not _presenter._follow_ready:
		_check(previous == 0 and _presenter.owns_actor(WIZARD_ID, _actor), "lost CX follow owner")
		return false
	var follow: Dictionary = _presenter._follow_receipt
	if not _check(follow.generation == _world.generation and follow.controlled == WIZARD_ID
			and follow.attached == WIZARD_ID and follow.lifetime == motion.lifetime
			and follow.solves == previous + 1 and controller.follow_valid(_actor.position)
			and is_equal_approx(_camera.fov, follow.fov), "stale or duplicate CX camera solve"): return false
	if not _ok(Presenter.publish_keyhole_inputs(_world.generation, _presenter.free_active(), camera_cutscene, _keyhole)): return false
	if not _ok(_world.placeable_lights.publish_alloy(_world.generation, _presenter._placed)): return false
	var shown := _presenter.present_world(dt, WIZARD_ID, Time.get_ticks_msec(), [0.0, 0.0, 0.0])
	_ok(_presenter._fault)
	return shown

func _advance_cover(shown: bool) -> bool:
	var generation := _world.generation
	var presented := _presenter.world_presented(_world, generation)
	if not _check(presented == shown and not _presenter.world_presented(_world, generation - 1),
			"first present belongs to the wrong area"): return false
	_cover.advance(generation, {"terrain":_area.is_empty() or _world.terrain.alloy_tiles_ready,
		"player":_world.instances.get(WIZARD_ID) == _actor, "camera":root.get_camera_3d() == _camera,
		"entities":_world.batches.is_empty(), "presented":presented})
	if not shown:
		return _check(_cover.world_ready() and _cover.blocks_input() and not _cover.has_opaque_loading_cover(generation),
			"world revealed before first present")
	return _check(not _cover.active and not _cover.blocks_input() and not _cover.has_opaque_loading_cover(generation),
		"loading cover retained after first present")

func _hold(stage: String, mode: Window.Mode, screen: int) -> bool:
	_hud.text = "Orbit camera   •   " + stage
	if _cover.active:
		# This fixture has no loading panel draw. Only the world can release input.
		await process_frame
		if not _advance_cover(false): return false
		_cover.dismiss_early()
		if not _advance_cover(false): return false
		if not _check(_cover.blocks_input(), "early dismissal before presentation"): return false
	var hidden := mode == Window.MODE_MINIMIZED
	var deadline := Time.get_ticks_msec() + 12500
	print("ALLOY window entering ", stage, " mode=", root.mode, " size=", root.size)
	var last_info := 0
	var stable := -1
	var initial := -1
	var previous_presents := -1
	var previous_waits := -1
	var held_frames := 0
	while not _failed and Time.get_ticks_msec() < deadline:
		await process_frame
		var shown := _frame()
		if _failed: return false
		var state := _presenter.stats()
		if not _check(state.generation == _world.generation and state.faults == 0 and state.skipped == 0
				and state.frames == state.presents, "lost frame during " + stage): return false
		if _cover.active:
			if shown and not _check(state.presents > 0 and state.surfaceVisible and state.surfaceAligned
					and root.transparent_bg, "first frame did not reach the game window"): return false
			if not _advance_cover(shown): return false
			if shown: print("ALLOY first reveal verified ", stage, " generation=", _world.generation)
		# During a first-use texture wait CX keeps the previous image visible.
		# No new frame may be counted. Require a fresh present before passing.
		var waits := int(state.streaming.loadingTicks)
		var held: bool = not hidden and not shown and stable >= 0 and waits > previous_waits \
			and int(state.presents) == previous_presents and state.streaming.failed == 0
		previous_waits = waits
		previous_presents = int(state.presents)
		var ready := root.mode == mode
		if hidden:
			ready = ready and not shown and not state.surfaceVisible and not root.transparent_bg \
				and not _presenter.world_presented(_world, _world.generation)
		else:
			ready = ready and (shown or held) and root.current_screen == screen and state.surfaceVisible and state.surfaceAligned \
				and _presenter.world_presented(_world, _world.generation) \
				and root.transparent and root.transparent_bg and root.disable_3d and _hud.is_visible_in_tree() \
				and Presenter.window_sizes_match(state, root.size) and state.draws > 0 \
				and is_equal_approx(state.guiScale, root.content_scale_factor) \
				and (mode != Window.MODE_FULLSCREEN or root.size == DisplayServer.screen_get_size(screen))
		if not hidden and not _area.is_empty():
			var shadows: Dictionary = state.shadows
			# CX keeps the previous lights bound for its shadow fade during movement.
			ready = ready and state.tiles == 100 and state.props == 80 and state.placeableLights == 48 \
				and state.actors == (49 if "--crowd" in OS.get_cmdline_user_args() else 1) \
				and state.poseArmed and state.poseOwners == state.pieces and not shadows.warming \
				and shadows.requested == 4 and shadows.currentBound == 4 \
				and shadows.departing >= 0 and shadows.departing <= shadows.fadeReserve \
				and state.shadowLights == shadows.boundMaps and shadows.boundMaps == 4 + shadows.departing \
				and shadows.queuedViews == shadows.bakedViews and shadows.areaViews > 0
		if not ready:
			if stable >= 0 or Time.get_ticks_msec() - last_info > 2500:
				last_info = Time.get_ticks_msec()
				print("ALLOY window pending ", stage, " mode=", root.mode, " UI=", root.size,
					" world=", [state.width, state.height], " swap=", [state.swapWidth, state.swapHeight],
					" shown=", shown, " visible=", state.surfaceVisible, " aligned=", state.surfaceAligned, " presents=", state.presents, " flags=", [root.visible, root.transparent, root.transparent_bg],
					" hwnd=", [_initial_ui, DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, root.get_window_id())],
					" tiles/props/actors/lamps/shadows=", [state.tiles,state.props,state.actors,state.placeableLights,state.shadowLights,state.shadows.boundMaps], " shadow status=", state.shadows,
					" pose=", [state.poseOwners, state.pieces], " streaming=", state.streaming)
			if stable >= 0: return _check(false, "lost stable surface " + stage)
			continue
		if held:
			held_frames += 1
			continue
		if stable < 0:
			stable = Time.get_ticks_msec()
			initial = int(state.presents)
			print("ALLOY window stable ", stage, " screen=", screen, " size=", root.size, " presents=", initial,
				" area=", _area, " tiles/props/actors/lamps/shadows=", [state.tiles,state.props,state.actors,state.placeableLights,state.shadows.boundMaps])
		if hidden:
			if not _check(state.presents == initial, "presented while minimized"): return false
		else:
			var p: Vector3 = _world.motion.objects[WIZARD_ID].render
			if not _check(state.controlled.id == WIZARD_ID and Vector3(state.controlled.x, state.controlled.y,
					state.controlled.z).distance_to(p) < 0.001, "wrong player in " + stage): return false
			_walked = maxf(_walked, p.y - _start.y)
		if Time.get_ticks_msec() - stable >= 1200 and (hidden or state.presents >= initial + 8):
			print("ALLOY window verified ", stage, " presents=", int(state.presents) - initial,
				" texture waits with image retained=", held_frames, " current=", state.shadows.currentBound, " peak departing=", state.shadows.peakDeparting,
				" frames at budget=", state.shadows.framesAtBudget, " baked views=", state.shadows.areaViews)
			return true
	return _check(false, "window timeout " + stage)

func _click_hud() -> void:
	# Route a client-local click through the actual viewport, leaving the OS cursor untouched.
	var hover := InputEventMouseMotion.new()
	hover.position = _hud.get_global_rect().get_center()
	hover.global_position = hover.position
	root.push_input(hover, true)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = hover.position
		event.global_position = hover.position
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)

func _input_check() -> void:
	var before := _clicks
	_click_hud()
	_check(_clicks == before + 1, "HUD click")
	var point := _actor.global_position + Vector3.UP * 0.9
	const GuiPoint = preload("res://systems/native_data/gui_projection.gd")
	if not _check(_camera.has_meta(&"alloy_map_to_screen") and _registry.alloy_pointer_bound,
			"unbound CX viewport"): return
	var player_pixel := GuiPoint.world_point(_camera, point, true)
	if not _check(player_pixel.is_finite() and _registry.pick(_camera, player_pixel).get("id") == WIZARD_ID,
			"player pick through the presented CX viewport"): return
	if _area.is_empty(): return
	# Let CX project the target and resolve the hit against its own model.
	for i in Props.LAMPS:
		var id: int = Props.FIRST_ID + i
		var prop: Node3D = _world.instances[id]
		var target := prop.global_position + Vector3.UP * 0.75
		var screen := GuiPoint.world_point(_camera, target, true)
		if not screen.is_finite() or not root.get_visible_rect().has_point(screen): continue
		if _hud.get_global_rect().has_point(screen): continue
		if _registry.pick(_camera, screen).get("id") == id and _presenter.owns_prop(id, prop):
			print("ALLOY window selected brazier ", id, " in ", _area, " generation=", _world.generation)
			return
	_check(false, "no visible DensePerf brazier selectable")

func _sequence() -> void:
	if not await _open_window(): return
	root.add_child(_camera)
	root.add_child(controller)
	root.add_child(_hud)
	_hud.position = Vector2(24, 24)
	_hud.size = Vector2(260, 44)
	_hud.pressed.connect(func():
		_clicks += 1
		controller.orbit(Vector2(32, 0)))
	var focus := _actor.global_position + Vector3.UP
	_camera.global_position = focus + Vector3(2, 3, 4)
	_camera.look_at(focus)
	_camera.fov = STOCK_FOV
	controller.configure(_camera, focus)
	controller.enable_follow(1, _actor.position)
	var original := root.current_screen
	var pos := root.position
	var size := root.size
	if not await _hold("windowed", Window.MODE_WINDOWED, original): return
	_input_check()
	if _failed: return
	_movement(1, WIZARD_ID, {"position":[_start.x,_start.y,0], "animation":2, "orientation":[0,1,0],
		"path":[[_start.x,_start.y,0],[_start.x,_start.y+6,0]]})
	var other := original
	for screen in DisplayServer.get_screen_count():
		if screen == original or screen == DisplayServer.get_primary_screen(): continue
		var room := DisplayServer.screen_get_usable_rect(screen).size - size
		if room.x >= 32 and room.y >= 80:
			other = screen
			break
	var usable := DisplayServer.screen_get_usable_rect(other)
	root.position = usable.get_center() - size / 2
	if other == original and root.position == pos: root.position.x += 16
	if not await _hold("move", Window.MODE_WINDOWED, other): return
	var previous_mode := root.content_scale_mode
	var previous_size := root.content_scale_size
	var previous_scale := root.content_scale_factor
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size = size
	root.content_scale_factor = 1.5
	# No draw has run with the changed UI transform yet. The previous world
	# cannot authorize a loading dismissal, a projected point or a click.
	var owner: WeakRef = weakref(_world)
	if not _check(root.size == size and not _presenter.world_presented(_world, _world.generation)
			and not _presenter.map_to_screen(_camera, _actor.global_position, false, owner).is_finite()
			and _presenter.pick_segment(_camera, root.get_visible_rect().get_center(), owner).is_empty(),
			"stale viewport remained available during UI scale change"): return
	if not await _hold("GUI 150%", Window.MODE_WINDOWED, other): return
	if not _check(root.size == size, "GUI scaling resized physical target"): return
	_input_check()
	if _failed: return
	root.content_scale_factor = previous_scale
	root.content_scale_size = previous_size
	root.content_scale_mode = previous_mode
	root.mode = Window.MODE_MAXIMIZED
	if not await _hold("maximize", Window.MODE_MAXIMIZED, other): return
	if not _check(root.size != size, "maximize did not resize the client"): return
	_input_check()
	if _failed: return
	root.mode = Window.MODE_FULLSCREEN
	if not await _hold("fullscreen", Window.MODE_FULLSCREEN, other): return
	_input_check()
	if _failed: return
	root.mode = Window.MODE_MINIMIZED
	if not await _hold("minimize", Window.MODE_MINIMIZED, other): return
	root.mode = Window.MODE_WINDOWED
	root.size = size
	root.position = pos
	if not await _hold("restore", Window.MODE_WINDOWED, original): return
	_check(root.size == size and _walked > 0.25 and _presenter.stats().actorMoves > 1, "restore or walking")
	_input_check()
	if _failed or _area.is_empty(): return
	var first := _area
	var second := "dense_b" if first == "dense_a" else "dense_a"
	var retirement := Retirement.new()
	root.add_child(retirement)
	if await _change_area(retirement, second, "enter ", original):
		await _change_area(retirement, first, "reenter ", original)
	retirement.free()

func _retire_area() -> bool:
	if not _check(not _world.focus_lighting.has_method("input_registry_snapshot")
			and "_input_registry" not in _world.focus_lighting,
			"Godot light registry remained connected at retirement"): return false
	var count := int(_presenter.stats().retired)
	_presenter.retire(_world)
	if not _ok(_presenter._fault): return false
	var state := _presenter.stats()
	if not _check(state.generation == -1 and state.retired == count + 1 and not state.surfaceVisible
			and not _presenter._follow_ready and not _presenter.world_presented(_world, _world.generation)
			and not root.transparent_bg and state.catalog == null and state.controlled == null
			and state.tiles == 0 and state.actors == 0 and state.pieces == 0 and state.poseOwners == 0
			and state.props == 0 and state.placeableLights == 0 and state.textureReferences == 0
			and state.streaming.inFlight == 0 and state.streaming.receipts == 0
			and _presenter.actor_count() == 0 and _presenter.prop_count() == 0,
			"area retained after retirement " + str(state)): return false
	var models: Dictionary = state.modelRetirement
	print("ALLOY window retired ", _area, " generation=", _world.generation, " models=", models)
	return _check(models.before > 0 and models.evicted == models.before and models.remaining == 0
			and models.indexed == 0, "models retained at area retirement")

func _change_area(retirement: Retirement, next: String, stage: String, screen: int) -> bool:
	# Release a populated world before reusing object IDs, as on a session area change.
	var generation := _world.generation + 1
	var area_id := AREA_ID + int(_world.area_id == AREA_ID)
	var remembered := controller.remembered_pose()
	var window := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, root.get_window_id())
	var old := [_world.get_instance_id(), _registry.get_instance_id(), _actor.get_instance_id(),
			_world.instances[Props.FIRST_ID].get_instance_id()]
	var actors := _presenter.actor_count()
	_cover.begin(generation, next)
	if not _check(not _presenter.world_presented(_world, generation), "old world admitted for " + next): return false
	if not _retire_area(): return false
	_registry.process_mode = Node.PROCESS_MODE_DISABLED
	_registry.queue_free()
	retirement.retire(_world)
	_world = World.new()
	_registry = Registry.new()
	_area = next
	_prepare_pose_world(generation, area_id)
	if not await _load_population(): return false
	if not await _open_area(): return false
	var state := _presenter.stats()
	if not _check(state.generation == generation and state.frames == 0 and state.presents == 0
			and not state.surfaceVisible and not root.transparent_bg, "previous area shown before " + next): return false
	controller.enable_follow(1, _actor.position, 1.0, remembered)
	if not await _hold(stage + next, Window.MODE_WINDOWED, screen): return false
	_input_check()
	var deadline := Time.get_ticks_msec() + 3000
	while not retirement.worlds.is_empty() and Time.get_ticks_msec() < deadline: await process_frame
	await process_frame
	var released := retirement.snapshot()
	return _check(released.pending_worlds == 0 and released.pending_workers == 0 and released.forced_drains == 0
			and released.released == generation - GENERATION and old.all(func(id): return not is_instance_id_valid(id))
			and window == DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, root.get_window_id())
			and _presenter.actor_count() == actors and _presenter.owns_actor(WIZARD_ID, _actor)
			and _presenter.owns_prop(Props.FIRST_ID, _world.instances[Props.FIRST_ID]),
			"area ownership after " + next + " " + str(released)) and not _failed

func _pose_removed() -> void:
	# Windowed, UI scaled, maximized, fullscreen, restored, then both area changes.
	if not _failed: _check(_clicks == (5 if _area.is_empty() else 7) and _walked > 0.25,
			"window sequence incomplete, clicks=%d walked=%s" % [_clicks, _walked])
	if _presenter._started:
		if _failed: _presenter.retire(_world)
		else: _retire_area()
		root.remove_child(_presenter)
		_ok(_presenter._fault)
	root.transparent = false
	_cover.free()
	_presenter.free()
	controller.free()
	_camera.free()
	_hud.free()
	if not _failed: print("ALLOY window check passed, walking=", _walked, " HUD clicks=", _clicks)
