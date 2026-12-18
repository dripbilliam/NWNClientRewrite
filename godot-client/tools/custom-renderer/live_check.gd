extends Node
## An opt-in, loopback-only exercise of the normal session owner. No offline
## object source, synthetic world snapshots, custom login or network commands.
const ENDPOINT := "127.0.0.1:5123"
const CHARACTER := "installed:wizard.bic"
var session
var step := ""
var deadline := 0
var changed_at := 0
var custom := false
var result := {"success": false, "visits": []}
var prior_view := -1
var previous_connection := -1
var visit_number := 0
var ready_at := 0
var last_tick := 0
var frame_us: Array[int] = []
var submit_us: Array[int] = []
var reused_frames := 0
var filter_connection := -1
var profile_submitted := false

func _ready() -> void:
	session = get_tree()
	session.report.dense_renderer_check = result
	custom = OS.get_cmdline_user_args().has("--custom-renderer")
	result.custom = custom
	result.screen = session.root.current_screen
	if DisplayServer.get_name() == "headless" or result.screen == DisplayServer.get_primary_screen():
		_fail("Secondary display required")
		return
	_advance("main menu")

func _advance(next: String, seconds := 45) -> void:
	if next == "main menu":
		visit_number += 1
	step = next
	changed_at = Time.get_ticks_msec()
	deadline = changed_at + seconds * 1000
	result.step = step
	_record()
	print("DENSE_RENDER • ", step, " • visit ", visit_number)

func _record() -> void:
	# Preserve completed visits even if the native process exits before the
	# final session report. Only the host can accept a completed clean run.
	var path := str(session.args.report).trim_suffix(".json") + ".dense.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(result))
		file.close()

func _fail(reason: String) -> void:
	set_process(false)
	result.failure = reason
	_record()
	session.fail("DensePerf client check • " + step + " • " + reason)

func _process(_delta: float) -> void:
	if session.closing:
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Timed out")
		return
	if session.root.current_screen == DisplayServer.get_primary_screen():
		_fail("Lost the secondary display")
		return
	if session.root.disable_3d != custom or is_instance_valid(session._custom_renderer) != custom:
		_fail("Renderer ownership changed")
		return
	var menu = session.render_menu
	var browser = session.server_browser
	var lobby = session.character_lobby
	match step:
		"main menu":
			if not session.report.get("startup_menu", {}).get("ready", false) or not is_instance_valid(menu) or not is_instance_valid(menu.pregame):
				return
			if not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree():
				return
			prior_view = browser.view_id
			profile_submitted = false
			_advance("multiplayer")
			menu.pregame.main.buttons.multibutton.pressed.emit()
		"multiplayer":
			if browser.view_id <= prior_view or browser.state.get("busy", true):
				return
			if browser.profile_first:
				var dialog = browser.profile_dialog
				if not profile_submitted and is_instance_valid(dialog) and dialog.layout_ready and dialog.is_visible_in_tree() and not dialog.pending:
					profile_submitted = true
					dialog.edits.pnameeditbox.text = "DenseRendererCheck"
					dialog.buttons.passwordcheck.set_pressed_no_signal(false)
					dialog.invoke("okbutton")
				return
			if not is_instance_valid(browser.entry_menu) or not browser.entry_menu.layout_ready or not browser.entry_menu.is_visible_in_tree():
				return
			if not browser.state.get("localOnly", false) or browser.state.get("canDiscover", true):
				_fail("Expected an isolated local browser")
				return
			if browser.entry_menu.buttons.dirconnectbutton.disabled:
				return
			_advance("direct connect")
			browser.entry_menu.buttons.dirconnectbutton.pressed.emit()
		"direct connect":
			if not is_instance_valid(browser.direct_dialog) or not browser.direct_dialog.is_visible_in_tree() or browser.state.get("busy", true):
				return
			_advance("character chooser", 75)
			browser.direct_dialog.edits.ipeditbox.text = ENDPOINT
			browser.direct_dialog.invoke("okbutton")
		"character chooser":
			if not lobby.state.get("connected", false) and not lobby.state.get("busy", false) and not str(lobby.state.get("error", "")).is_empty():
				_fail("The local server connection was rejected")
				return
			if lobby.connection != session.session_connection or not lobby.can_select():
				return
			var chooser = lobby.native_chooser
			if not is_instance_valid(chooser) or not chooser.layout_ready or not chooser.is_visible_in_tree():
				return
			if not lobby.state.get("choices", []).any(func(row): return row.get("key") == CHARACTER):
				_fail("Installed test wizard is unavailable")
				return
			if not chooser.row_keys.has(CHARACTER):
				if not chooser.show_pregenerated and not chooser.pregen.disabled and filter_connection != lobby.connection:
					filter_connection = lobby.connection
					session.expose_local_fixture(chooser, lobby.connection)
				return
			if not chooser.automatic_selection.is_empty() or not lobby.native_selection.is_empty():
				return
			if lobby.connection == previous_connection:
				_fail("Reused the previous connection")
				return
			previous_connection = lobby.connection
			_advance("enter world", 90)
			lobby.choose_native(CHARACTER, true)
		"enter world":
			var world = session.world
			if not is_instance_valid(world) or world.retiring or world.closed or world.generation != session.epoch or not world.ready_for_control():
				return
			if is_instance_valid(session.loading_screen) and session.loading_screen.blocks_input():
				return
			if custom:
				var renderer = session._custom_renderer
				if not renderer.screen.texture is Texture2DRD or renderer.counts.get("tiles", 0) == 0 or renderer.counts.get("placeables", 0) == 0:
					return
			if ready_at == 0:
				ready_at = Time.get_ticks_msec()
			if Time.get_ticks_msec() - ready_at < 1500:
				return
			var tick := Time.get_ticks_usec()
			if last_tick > 0:
				frame_us.append(tick - last_tick)
				if custom:
					submit_us.append(session._custom_renderer.prepare_usec)
					if session._custom_renderer.counts.get("reused", false):
						reused_frames += 1
			last_tick = tick
			if frame_us.size() < 120:
				return
			_advance("capture")
			_capture(world)
		"disconnect":
			if not menu.modal_lease.admits() or lobby.state.get("phase") != "playing":
				return
			_advance("return to menu")
			menu.choose("disconnect", false)
		"return to menu":
			if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false):
				return
			if is_instance_valid(session.world) or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree():
				return
			if custom and session._custom_renderer.screen.texture != null:
				_fail("A retired world is still visible")
				return
			if result.visits.size() < 2:
				ready_at = 0
				last_tick = 0
				frame_us.clear()
				submit_us.clear()
				reused_frames = 0
				_advance("main menu")
				return
			result.success = true
			result.step = "disconnected"
			_record()
			set_process(false)
			print("DENSE_RENDER • disconnected twice")
			session.shutdown()

func _capture(world) -> void:
	await RenderingServer.frame_post_draw
	if not is_instance_valid(world) or world != session.world or world.generation != session.epoch or session.root.disable_3d != custom:
		_fail("World or renderer changed before capture")
		return
	var image: Image = session.root.get_texture().get_image()
	var suffix := ".world.png" if result.visits.is_empty() else ".rejoined.png"
	if image == null or image.is_empty() or image.save_png(str(session.args.report).trim_suffix(".json") + suffix) != OK:
		_fail("World capture failed")
		return
	var visit := {"connection": session.session_connection, "epoch": session.epoch, "area_id": world.area_id,
		"width": image.get_width(), "height": image.get_height(), "disabled_3d": session.root.disable_3d,
		"instances": world.instances.size(), "terrain": world.terrain.instances.size()}
	visit.frames = frame_us.size()
	visit.wall_ms = _timing(frame_us)
	visit.max_fps = Engine.max_fps
	visit.vsync = DisplayServer.window_get_vsync_mode()
	visit.focused = session.root.has_focus()
	if custom:
		visit.reused_frames = reused_frames
		visit.prepare_ms = _timing(submit_us)
		var renderer = session._custom_renderer
		if not renderer.screen.is_visible_in_tree() or not renderer.screen.texture is Texture2DRD or not renderer.screen.texture.texture_rd_rid.is_valid():
			_fail("Custom world is missing a presented GPU texture")
			return
		visit.draw = renderer.counts.duplicate()
	result.visits.append(visit)
	print("DENSE_RENDER • ", visit)
	if visit_number == 1:
		_advance("walk", 15)
		await _walk(world, visit)
		if session.closing or not visit.get("walk", {}).get("success", false):
			return
	_advance("disconnect")
	session.render_menu.open(true)

func _same_visit(world, visit: Dictionary) -> bool:
	return is_instance_valid(world) and world == session.world and not world.closed and not world.retiring \
		and session.session_connection == visit.connection and session.epoch == visit.epoch \
		and world.generation == visit.epoch and world.area_id == visit.area_id

func _walk(world, visit: Dictionary) -> void:
	# Leave the idle screenshot and file write outside the movement sample.
	await get_tree().process_frame
	if session.closing:
		return
	var initial: Dictionary = session.keyboard_context()
	if not _same_visit(world, visit) or initial.is_empty() or not world.instances.has(initial.id):
		_fail("No current controlled actor for the walk")
		return
	# keyboard_context.position comes from the server's replicated object.
	# The actor instance moves independently through client prediction.
	var start: Vector3 = initial.position
	var origin: Vector3 = world.instances[initial.id].position
	var commands := int(session.report.get("pointer_commands", 0))
	await session.probe_walk({"generation": visit.epoch, "position": [start.x + 1.5, start.y, start.z]})
	if session.closing:
		return
	if not _same_visit(world, visit) or not session.report.get("pointer_probe", {}).get("terrain_hit", false) \
			or int(session.report.get("pointer_commands", 0)) != commands + 1:
		_fail("Ground click was not dispatched in the captured world")
		return
	var moving_us: Array[int] = []
	var moving_submit_us: Array[int] = []
	var started := Time.get_ticks_usec()
	var last_motion := started
	var prior := origin
	var prior_tick := 0
	while not session.closing:
		await get_tree().process_frame
		if session.closing:
			return
		var current: Dictionary = session.keyboard_context()
		if not _same_visit(world, visit) or current.get("identity") != initial.identity or not world.instances.has(initial.id):
			_fail("World or controlled actor changed during the walk")
			return
		var tick := Time.get_ticks_usec()
		var pose: Vector3 = world.instances[initial.id].position
		if Vector2(pose.x - prior.x, pose.z - prior.z).length_squared() > 0.00000001:
			last_motion = tick
			if prior_tick > 0:
				moving_us.append(tick - prior_tick)
				if custom:
					moving_submit_us.append(session._custom_renderer.prepare_usec)
		prior = pose
		prior_tick = tick
		if tick - started < 2000000 or tick - last_motion < 300000:
			continue
		var received: Vector3 = current.position
		var server_distance := Vector2(received.x - start.x, received.y - start.y).length()
		var display_distance := Vector2(pose.x - origin.x, pose.z - origin.z).length()
		if server_distance <= 0.2 or display_distance <= 0.2:
			continue
		if server_distance >= 2.0 or display_distance >= 2.0:
			_fail("Unexpected displacement after short ground click")
			return
		var walk := {"success": true, "requested_distance": 1.5, "server_distance": server_distance,
			"display_distance": display_distance, "frames": moving_us.size()}
		if not moving_us.is_empty():
			walk.wall_ms = _timing(moving_us)
		if not moving_submit_us.is_empty():
			walk.prepare_ms = _timing(moving_submit_us)
		visit.walk = walk
		print("DENSE_RENDER • walk • ", walk)
		return

func _timing(samples: Array[int]) -> Dictionary:
	samples.sort()
	var sum := 0
	for value in samples:
		sum += value
	return {"mean": float(sum) / (samples.size() * 1000), "p95": samples[ceili(samples.size() * 0.95) - 1] / 1000.0,
		"p99": samples[ceili(samples.size() * 0.99) - 1] / 1000.0}
