extends Node
## An opt-in, loopback-only exercise of the normal session owner. No offline
## object source, synthetic world snapshots, custom login or network commands.
const ENDPOINT := "127.0.0.1:5123"
const CHARACTER := "installed:wizard.bic"
const DRAIN_FRAMES := 6
const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
const Interaction = preload("res://tools/custom-renderer/live_interaction_check.gd")
const Crowd := preload("res://tools/dense_crowd.gd")
const MapCheck = preload("res://tools/custom-renderer/live_map_check.gd")

class FrameSamples extends RefCounted:
	var crowd := Crowd.new()
	var wall_us: Array[int] = []
	var process_us: Array[int] = []
	var before_draw_us: Array[int] = []
	var after_pre_us: Array[int] = []
	var physics_us: Array[int] = []
	var submit_us: Array[int] = []
	var collect_us: Array[int] = []
	var tags: Array[int] = []
	var admission_us: Array[int] = []
	var admission_stages := {}
	var actor_us: Array[int] = []
	var actor_match_us: Array[int] = []
	var actor_material_checks := 0
	var resident_actor_materials := 0
	var rebuilds: Array[Dictionary] = []
	var scenery := {}
	var by_load := {}
	var reused_frames := 0
	var viewport_cpu_us: Array[int] = []
	var viewport_gpu_us: Array[int] = []
	var slowest: Array[Dictionary] = []

	# Keep a bounded set of complete intervals before sorting the individual
	# timing arrays. Per-phase maxima need not come from the same frame.
	func observe(span: Vector4i, wall: int, load: Vector4i, renderer, tag: int, profile: Dictionary) -> void:
		var total := span.x + span.y + span.z + span.w
		var index := 0
		while index < slowest.size() and slowest[index].interval_us >= total:
			index += 1
		if index >= 3:
			return
		var row := {"sample": wall_us.size() + 1, "wall_us": wall, "interval_us": total,
				"process_us": span.x, "late_to_pre_us": span.y, "pre_to_physics_us": span.z,
				"physics_to_process_us": span.w, "instances": load.x, "shadows": load.z}
		if renderer != null:
			row.tag = tag
			row.prepare_us = renderer.prepare_usec
			row.admission_us = renderer.admission_usec
			row.actor_us = renderer.actor_usec
			row.actor_rebuild = renderer.counts.has("reused_actor_parts")
			row.scenery_reuse = renderer.counts.get("reused", false)
		if not profile.is_empty():
			# The named callback totals overlap their own subphases. Keep
			# them separate from the main-thread wall interval above.
			row.callback_ms = {}
			for key in FrameProfile.CALLBACKS:
				var cost := float(profile.get(key, 0.0))
				if cost >= 0.1:
					row.callback_ms[key] = cost
			row.unattributed_callback_ms = profile.unattributed_callback_ms
			row.callback_envelope_ms = profile.callback_envelope_ms
			row.reference_ms = float(profile.get("native_reference_publication", 0.0))
			row.shader_assignment_ms = float(profile.get("publication_material_shader_assignment_ms", 0.0))
			row.new_shaders = int(profile.get("count_material_shader_assignments_new", 0))
			row.process_frame = profile.get("dense_process_frame", -1)
		slowest.insert(index, row)
		if slowest.size() > 3:
			slowest.pop_back()

	func slow_frames(renderer) -> Array[Dictionary]:
		# Join delayed render-thread callbacks by submission ID only. Viewport
		# timings carry no ID and remain aggregate measurements.
		for row in slowest:
			if not row.has("tag"):
				continue
			if renderer.timing.has(row.tag):
				var costs: Array = renderer.timing[row.tag]
				row.world_cpu_us = costs[0]
				row.world_gpu_us = costs[1]
			if renderer.shadow_work.has(row.tag):
				var work: Vector4i = renderer.shadow_work[row.tag]
				row.static_faces = work.x
				row.actor_faces = work.y
				row.static_draws = work.z
				row.actor_draws = work.w
		return slowest

	# Never stall the scene thread for a rendering-server query. Late replies
	# belong to this window only, even if loading has since interrupted it.
	func read_viewport(rid: RID, _keep_alive: RefCounted, cohort: FrameSamples) -> void:
		var cpu := RenderingServer.viewport_get_measured_render_time_cpu(rid)
		var gpu := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		_receive.call_deferred(cpu, gpu)
		cohort._receive.call_deferred(cpu, gpu)

	func _receive(cpu_ms: float, gpu_ms: float) -> void:
		if cpu_ms > 0.0 and is_finite(cpu_ms):
			viewport_cpu_us.append(roundi(cpu_ms * 1000.0))
		if gpu_ms > 0.0 and is_finite(gpu_ms):
			viewport_gpu_us.append(roundi(gpu_ms * 1000.0))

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
var warmup_frames := 0
var idle_scope := {}
var idle := FrameSamples.new()
var viewport_rid := RID()
var filter_connection := -1
var profile_submitted := false

# Main-thread wall intervals, including engine work and waits. The
# renderer's post-draw callback can arrive in another process interval.
class LateProcess extends Node:
	var tick := 0
	func _process(_delta: float) -> void:
		tick = Time.get_ticks_usec()

var _late := LateProcess.new()
var _start := 0
var _pre := 0
var _physics := 0
var _pre_tag := 0
var _profile_row := {}
var _interval := Vector4i.ZERO

func _on_process() -> void:
	var now := Time.get_ticks_usec()
	_interval = Vector4i.ZERO
	if _start > 0 and _start <= _late.tick and _late.tick <= _pre and _pre <= now:
		var first := _physics if _physics >= _pre and _physics <= now else now
		_interval = Vector4i(_late.tick - _start, _pre - _late.tick, first - _pre, now - first)
	_start = now
	_pre = 0
	_physics = 0

func _on_pre_draw() -> void:
	_pre = Time.get_ticks_usec()
	if FrameProfile.enabled:
		result.detailed_profiling = true
		# Read only the row collected in this process frame, before the next
		# process signal starts a new profiler window. Rows are immutable.
		var profile = session.frame_profile
		if is_instance_valid(profile) and FrameProfile.collected_frame == Engine.get_process_frames() and not profile.rows.is_empty():
			_profile_row = profile.rows.back().duplicate()
			_profile_row.dense_process_frame = FrameProfile.collected_frame
			# Keep the marker frame even if warmup pushed it out of the
			# slowest three. These are totals for that whole process frame.
			for event in _publications:
				if event.frame == FrameProfile.collected_frame:
					event.reference_ms = float(_profile_row.get("native_reference_publication", 0.0))
					event.shader_assignment_ms = float(_profile_row.get("publication_material_shader_assignment_ms", 0.0))
					event.new_shaders = int(_profile_row.get("count_material_shader_assignments_new", 0))
		else:
			_profile_row = {}
	elif not _profile_row.is_empty():
		_profile_row = {}
	if custom and is_instance_valid(session._custom_renderer):
		_pre_tag = session._custom_renderer.sample_id

func _on_physics() -> void:
	if _physics == 0:
		_physics = Time.get_ticks_usec()

func _ready() -> void:
	session = get_tree()
	session.report.dense_renderer_check = result
	custom = OS.get_cmdline_user_args().has("--custom-renderer")
	result.custom = custom
	result.detailed_profiling = session.args.get("profile", "") == "true"
	result.screen = session.root.current_screen
	if DisplayServer.get_name() == "headless" or result.screen == DisplayServer.get_primary_screen():
		_fail("Secondary display required")
		return
	if not OS.get_cmdline_user_args().has("--dense-renderer-check"):
		_fail("Dense renderer trial required")
		return
	viewport_rid = session.root.get_viewport_rid()
	session.process_frame.connect(_on_process)
	session.physics_frame.connect(_on_physics)
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	_late.process_priority = 1000000
	add_child(_late)
	_advance("main menu")

func _exit_tree() -> void:
	if viewport_rid.is_valid():
		session.process_frame.disconnect(_on_process)
		session.physics_frame.disconnect(_on_physics)
		RenderingServer.frame_pre_draw.disconnect(_on_pre_draw)
		RenderingServer.viewport_set_measure_render_time(viewport_rid, false)

func _advance(next: String, seconds := 45) -> void:
	if next == "main menu":
		visit_number += 1
	if next == "enter world":
		_reset_idle()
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

func _reset_idle() -> void:
	ready_at = 0
	last_tick = 0
	warmup_frames = 0
	idle_scope = {}
	idle = FrameSamples.new()

func _world_ready(world) -> bool:
	if not is_instance_valid(world) or world.retiring or world.closed or world.generation != session.epoch or not world.ready_for_control():
		return false
	if is_instance_valid(session.loading_screen) and session.loading_screen.blocks_input():
		return false
	if custom:
		var renderer = session._custom_renderer
		if not renderer.screen.texture is Texture2DRD or renderer.counts.get("tiles", 0) == 0 or renderer.counts.get("placeables", 0) == 0:
			return false
	return world.object_visuals_complete() and world.terrain.done

func _sample_frame(samples: FrameSamples, wall_us: int) -> void:
	# Roaming creatures enter and leave replication during a single walk.
	# Retain the complete phase and matching subsets of actual sampled frames.
	var world = session.world
	var budget = session._native_point_shadow_budget()
	var active: int = budget.active if is_instance_valid(budget) else 0
	if custom:
		active = session._custom_renderer.counts.get("shadow_sources", 0)
	var lights: int = world.focus_lighting.history_draw_ids.size() if is_instance_valid(world.focus_lighting) else 0
	var emitters: int = world.particle_stream_group.members.size() if is_instance_valid(world.particle_stream_group) else 0
	if not custom: samples.crowd.observe(world, wall_us)
	var key := Vector4i(world.instances.size(), lights, active, emitters)
	if not samples.by_load.has(key):
		samples.by_load[key] = FrameSamples.new()
	var cohort: FrameSamples = samples.by_load[key]
	RenderingServer.call_on_render_thread(samples.read_viewport.bind(viewport_rid, samples, cohort))
	var renderer = session._custom_renderer if custom else null
	var tag: int = renderer.sample_id if custom else 0
	var fresh: bool = tag > 0 and (samples.tags.is_empty() or samples.tags.back() != tag)
	# A sample is attributable only if the custom submission already ran
	# when the pre-draw callback fired. Keep the original wall timer intact.
	if _interval != Vector4i.ZERO and (not custom or (fresh and _pre_tag == tag)):
		samples.process_us.append(_interval.x)
		samples.before_draw_us.append(_interval.y)
		samples.after_pre_us.append(_interval.z)
		samples.physics_us.append(_interval.w)
		samples.observe(_interval, wall_us, key, renderer, tag, _profile_row)
	if fresh:
		for stage in renderer.counts.admission_us:
			if not samples.admission_stages.has(stage):
				var times: Array[int] = []
				samples.admission_stages[stage] = times
			samples.admission_stages[stage].append(renderer.counts.admission_us[stage])
	for window: FrameSamples in [samples, cohort]:
		window.wall_us.append(wall_us)
		if fresh:
			window.tags.append(tag)
			window.submit_us.append(renderer.prepare_usec)
			window.collect_us.append(renderer.collect_usec)
			window.admission_us.append(renderer.admission_usec)
			window.actor_us.append(renderer.actor_usec)
			window.actor_match_us.append(renderer.actor_match_usec)
			if renderer.counts.has("actor_material_checks"):
				window.actor_material_checks += renderer.counts.actor_material_checks
				window.resident_actor_materials += renderer.counts.actor_materials
			if renderer.counts.has("scenery_misses") or renderer.counts.has("prop_update"):
				var changes: Dictionary = renderer.counts.get("scenery_misses", {})
				if renderer.counts.has("prop_update"):
					changes = changes.duplicate()
					changes["resident"] = renderer.counts.prop_update
				for stream in changes:
					var reason := str(stream, "/", changes[stream])
					if not window.scenery.has(reason):
						window.scenery[reason] = {"frames": 0, "total_us": 0, "max_us": 0}
					var entry: Dictionary = window.scenery[reason]
					# Inclusive time for both scenery streams on affected frames.
					var cost: int = renderer.collect_usec - renderer.admission_usec - renderer.actor_usec
					entry.frames += 1
					entry.total_us += cost
					entry.max_us = maxi(entry.max_us, cost)
			if renderer.counts.has("reused_actor_parts"):
				window.rebuilds.append({"retained": renderer.counts.reused_actor_parts, "layout": renderer.counts.layout,
					"actor_us": renderer.actor_usec, "prepare_us": renderer.prepare_usec, "frame_us": wall_us})
		if custom and renderer.counts.get("reused", false):
			window.reused_frames += 1

func _summarize(target: Dictionary, samples: FrameSamples) -> void:
	if not samples.by_load.is_empty():
		target.loads = []
		for key: Vector4i in samples.by_load:
			var cohort: FrameSamples = samples.by_load[key]
			var subset := {"instances": key.x, "admitted_lights": key.y, "shadows": key.z, "emitters": key.w, "frames": cohort.wall_us.size()}
			# For a uniform load the enclosing statistics already describe every frame.
			if samples.by_load.size() > 1:
				_summarize(subset, cohort)
			target.loads.append(subset)
	if not samples.crowd.samples.is_empty(): target.crowd = samples.crowd.samples
	target.frames = samples.wall_us.size()
	if not samples.wall_us.is_empty():
		target.wall_ms = _timing(samples.wall_us)
	if not samples.before_draw_us.is_empty():
		target.slowest_intervals = samples.slow_frames(session._custom_renderer if custom else null)
		target.boundaries = {"frames": samples.process_us.size(), "process_ms": _timing(samples.process_us),
			"late_to_pre_ms": _timing(samples.before_draw_us), "pre_to_physics_ms": _timing(samples.after_pre_us),
			"physics_to_process_ms": _timing(samples.physics_us)}
	# Viewport readings can lag. They include the world in the reference
	# renderer and only composition + UI in the custom renderer.
	target.viewport_scope = "composition + UI" if custom else "Godot world + UI"
	target.viewport_cpu_samples = samples.viewport_cpu_us.size()
	target.viewport_gpu_samples = samples.viewport_gpu_us.size()
	if not samples.viewport_cpu_us.is_empty():
		target.viewport_cpu_ms = _timing(samples.viewport_cpu_us)
	if not samples.viewport_gpu_us.is_empty():
		target.viewport_gpu_ms = _timing(samples.viewport_gpu_us)
	if not custom:
		return
	target.reused_frames = samples.reused_frames
	target.world_submissions = samples.tags.size()
	if not samples.submit_us.is_empty():
		target.prepare_ms = _timing(samples.submit_us)
		target.collect_ms = _timing(samples.collect_us)
		target.admission_ms = _timing(samples.admission_us)
		if not samples.admission_stages.is_empty():
			target.admission_stages_ms = {}
			for stage in samples.admission_stages:
				target.admission_stages_ms[stage] = _timing(samples.admission_stages[stage])
		target.actor_ms = _timing(samples.actor_us)
		target.actor_match_ms = _timing(samples.actor_match_us)
		target.actor_material_checks = samples.actor_material_checks
		target.resident_actor_materials = samples.resident_actor_materials
		if not samples.scenery.is_empty():
			target.scenery_changes = samples.scenery
		if not samples.rebuilds.is_empty():
			target.actor_changes = samples.rebuilds
	var world_cpu_us: Array[int] = []
	var world_gpu_us: Array[int] = []
	var timing: Dictionary = session._custom_renderer.timing
	for tag in samples.tags:
		if timing.has(tag):
			var pair: Array = timing[tag]
			world_cpu_us.append(pair[0])
			world_gpu_us.append(pair[1])
	target.world_samples = world_cpu_us.size()
	if not world_cpu_us.is_empty():
		target.world_cpu_ms = _timing(world_cpu_us)
		target.world_gpu_ms = _timing(world_gpu_us)

func _process(_delta: float) -> void:
	if session.closing:
		return
	if Time.get_ticks_msec() >= deadline:
		if custom and is_instance_valid(session._custom_renderer):
			result.last_draw = session._custom_renderer.counts.duplicate()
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
			_advance("enter world", 45)
			lobby.choose_native(CHARACTER, true)
		"enter world":
			var world = session.world
			if not _world_ready(world):
				if not idle_scope.is_empty():
					_reset_idle()
				return
			if not idle_scope.is_empty() and (world.get_instance_id() != idle_scope.instance_id or not _same_visit(world, idle_scope)):
				_reset_idle()
			if ready_at == 0:
				idle_scope = {"connection": session.session_connection, "epoch": session.epoch,
					"area_id": world.area_id, "instance_id": world.get_instance_id()}
				RenderingServer.viewport_set_measure_render_time(viewport_rid, true)
				if custom:
					print("DENSE_RENDER • initial draw • ", session._custom_renderer.counts)
				ready_at = Time.get_ticks_msec()
			warmup_frames += 1
			if Time.get_ticks_msec() - ready_at < 1500 or warmup_frames <= DRAIN_FRAMES:
				return
			if not custom and result.visits.is_empty() and last_tick == 0 and not idle.crowd.ready(world):
				return
			var tick := Time.get_ticks_usec()
			if last_tick > 0:
				_sample_frame(idle, tick - last_tick)
			last_tick = tick
			if idle.wall_us.size() < 120:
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
				_advance("main menu")
				return
			result.success = true
			result.step = "disconnected"
			_record()
			set_process(false)
			print("DENSE_RENDER • disconnected twice")
			session.shutdown()

func _changed_pixels(before: PackedByteArray, after: PackedByteArray, output: Dictionary) -> void:
	var changed := 0
	if before.size() == after.size():
		for offset in range(0, before.size(), 4):
			if (before.decode_u32(offset) & 0xffffff) != (after.decode_u32(offset) & 0xffffff):
				changed += 1
	output.rgb_pixels = changed

func _particle_pixels(before: PackedByteArray, after: PackedByteArray, state: Dictionary, output: Dictionary) -> void:
	_changed_pixels(before, after, output)
	output.draws = state.get("last_draws", 0)
	output.vertices = state.get("last_submitted_vertices", 0)
	output.generation = state.get("generation", 0)

func _grass(world, visit: Dictionary) -> bool:
	const Geometry = preload("res://systems/native_render/native_grass_geometry.gd")
	var settings = session.render_settings
	var enabled: bool = settings.stock_grass_mode != Geometry.DISABLED and settings.grass_density_scale > 0.0
	visit.grass = {"enabled": enabled, "mode": settings.stock_grass_mode, "density": settings.grass_density_scale}
	if not enabled or not custom:
		return true
	var evidence: Dictionary = visit.grass
	session._custom_renderer.grass_probe = _changed_pixels.bind(evidence)
	for i in 20:
		await get_tree().process_frame
		if session.closing: return false
		if not is_instance_valid(world) or session.world != world or world.retiring or world.closed:
			_fail("World changed during the grass check")
			return false
		if evidence.has("rgb_pixels"): break
	if evidence.get("rgb_pixels", 0) <= 0:
		_fail("Grass pass changed no RGB pixels")
		return false
	return true

# A simulation count alone does not prove that its packet reached the
# visible target. Read one frame outside the idle and motion intervals.
func _particles(world, visit: Dictionary) -> bool:
	var group = world.particle_stream_group
	var enabled: bool = session.particle_visibility.enabled
	visit.particles = {"enabled": enabled, "custom": custom}
	var evidence: Dictionary = visit.particles
	if not enabled:
		return true
	if not is_instance_valid(group) or group.closed or group.scope_root != world or group.custom_target != custom:
		_fail("Missing current particle stream")
		return false
	evidence.members = group.members.size()
	if custom:
		var renderer = session._custom_renderer
		renderer.particle_probe = _particle_pixels.bind(evidence)
		for i in 20:
			await get_tree().process_frame
			if session.closing: return false
			if not is_instance_valid(world) or session.world != world or world.retiring or world.closed:
				_fail("World changed during the particle check")
				return false
			if evidence.has("rgb_pixels"): break
		if evidence.get("rgb_pixels", 0) <= 0:
			_fail("Particle pass changed no RGB pixels")
			return false
	else:
		var state: Dictionary = group.renderer.call("dispatch", 2, {})
		evidence.draws = state.get("last_draws", 0)
		evidence.vertices = state.get("last_submitted_vertices", 0)
		evidence.generation = state.get("generation", 0)
	if evidence.members <= 0 or evidence.draws <= 0 or evidence.vertices <= 0 or evidence.generation <= 0:
		_fail("The DensePerf particle stream did not submit live geometry")
		return false
	return true

func _capture(world) -> void:
	# Drain deferred viewport observations and tagged GPU timestamps without
	# admitting these extra frames to the sample.
	for i in DRAIN_FRAMES:
		await RenderingServer.frame_post_draw
		if session.closing:
			return
		if not _same_visit(world, idle_scope) or session.root.disable_3d != custom:
			_fail("World or renderer changed before capture")
			return
		if not _world_ready(world):
			_advance("enter world")
			return
	var image: Image = session.root.get_texture().get_image()
	var suffix := ".world.png" if result.visits.is_empty() else ".rejoined.png"
	if image == null or image.is_empty() or image.save_png(str(session.args.report).trim_suffix(".json") + suffix) != OK:
		_fail("World capture failed")
		return
	var visit := {"connection": session.session_connection, "epoch": session.epoch, "area_id": world.area_id,
		"controlled_id": world.controlled_id,
		"width": image.get_width(), "height": image.get_height(), "disabled_3d": session.root.disable_3d,
		"instances": world.instances.size(), "terrain": world.terrain.instances.size()}
	_summarize(visit, idle)
	visit.max_fps = Engine.max_fps
	visit.vsync = DisplayServer.window_get_vsync_mode()
	visit.focused = session.root.has_focus()
	if custom:
		var renderer = session._custom_renderer
		if not renderer.screen.is_visible_in_tree() or not renderer.screen.texture is Texture2DRD or not renderer.screen.texture.texture_rd_rid.is_valid():
			_fail("Custom world is missing a presented GPU texture")
			return
		visit.draw = renderer.counts.duplicate()
	if world.has_meta("native_point_shadow_budget"):
		var budget = world.get_meta("native_point_shadow_budget").get_ref()
		if is_instance_valid(budget):
			visit.shadow_budget = budget.snapshot()
			var focus = world.focus_lighting
			for entry in visit.shadow_budget.selected:
				var id: int = entry.id
				entry.admitted = focus.history_draw_ids.has(id)
				if focus.members.has(id):
					var lamp = focus.members[id].light.get_ref()
					if is_instance_valid(lamp):
						entry.visible = lamp.is_visible_in_tree()
						entry.omni = lamp is OmniLight3D
						entry.ambient = lamp.native_state.get("ambient", false) if lamp.get("native_state") is Dictionary else null
						if lamp is OmniLight3D:
							entry.shadow_enabled = lamp.shadow_enabled
							entry.rid = lamp.get_base().get_id()
	if not await _grass(world, visit): return
	if not await _particles(world, visit): return
	result.visits.append(visit)
	print("DENSE_RENDER • ", visit)
	if visit_number == 1:
		_advance("walk", 15)
		await _walk(world, visit)
		if session.closing or not visit.get("walk", {}).get("success", false):
			return
		_advance("camera", 15)
		await _orbit(world, visit)
		if session.closing or not visit.get("orbit", {}).get("success", false):
			return
		_advance("busy", 15)
		await _busy(world, visit)
		if session.closing or not visit.get("busy", {}).get("success", false):
			return
		# Perform full material comparisons outside the timed phases.
		if custom:
			session._custom_renderer.audit_materials = true
		_advance("pick and examine", 20)
		var issue: String = await Interaction.run(self, world, visit)
		if session.closing: return
		if not issue.is_empty():
			_fail(issue)
			return
	if custom and visit_number != 1:
		session._custom_renderer.audit_materials = true
	_advance("area map", 15)
	var map_issue: String = await MapCheck.run(self, world, visit, ".map.png" if visit_number == 1 else ".rejoined.map.png")
	if session.closing: return
	if not map_issue.is_empty():
		_fail(map_issue)
		return
	if visit_number == 1:
		_advance("area transition", 60)
		await _travel(visit)
		if session.closing or not visit.get("travel", {}).get("success", false):
			return
		_advance("destination map", 15)
		map_issue = await MapCheck.run(self, session.world, visit.travel, ".travel.map.png")
		if session.closing: return
		if not map_issue.is_empty():
			_fail(map_issue)
			return
	if custom:
		session._custom_renderer.audit_materials = false
	_advance("disconnect")
	session.render_menu.open(true)

func _travel(visit: Dictionary) -> void:
	# The stock DensePerf module has one linked trigger in each area. Prefer
	# the registered trigger click. Walking into its footprint also uses
	# normal client input if the trigger has not yet entered replication.
	var previous_texture := 0
	if custom:
		previous_texture = session._custom_renderer.screen.texture.get_instance_id()
	var hit := {"double_click": true, "position": Vector3(50, 0, -20)}
	if is_instance_valid(session.transition_targets):
		for id in session.transition_targets.objects:
			var entity: Dictionary = session.registry.entities.get(id, {})
			if int(entity.get("type", -1)) == 7 and entity.get("destination") is Array:
				hit = {"double_click": true, "id": id, "entity": entity}
				break
	if not session.world_action(hit):
		_fail("Area transition click rejected")
		return
	visit.travel = {"success": false, "trigger": hit.has("id")}
	_record()
	while not session.closing:
		await get_tree().process_frame
		if session.closing:
			return
		if session.session_connection != visit.connection:
			_fail("Lost the connection during travel")
			return
		var next = session.world
		if session.epoch <= visit.epoch or not is_instance_valid(next) or next.retiring or next.closed \
				or next.generation != session.epoch or next.area_id == visit.area_id:
			continue
		if not next.ready_for_control() or not next.object_visuals_complete() or not next.terrain.done:
			continue
		if is_instance_valid(session.loading_screen) and session.loading_screen.blocks_input():
			continue
		if custom:
			var renderer = session._custom_renderer
			if not renderer.screen.texture is Texture2DRD or renderer.screen.texture.get_instance_id() == previous_texture \
					or not renderer.counts.get("player", false) or renderer.counts.get("tiles", 0) == 0 or renderer.counts.get("placeables", 0) == 0:
				continue
			visit.travel.draw = renderer.counts.duplicate()
		var next_id: int = next.area_id
		await RenderingServer.frame_post_draw
		if session.closing:
			return
		if not is_instance_valid(next) or next != session.world or next.area_id != next_id or session.root.disable_3d != custom:
			_fail("World changed during area capture")
			return
		var image: Image = session.root.get_texture().get_image()
		if image == null or image.is_empty() or image.save_png(str(session.args.report).trim_suffix(".json") + ".travel.png") != OK:
			_fail("Area capture failed")
			return
		if not await _grass(next, visit.travel): return
		if not await _particles(next, visit.travel): return
		visit.travel.merge({"success": true, "connection": session.session_connection, "area_id": next_id,
			"controlled_id": next.controlled_id,
			"epoch": session.epoch, "disabled_3d": session.root.disable_3d, "instances": next.instances.size()}, true)
		_record()
		print("DENSE_RENDER • area transition • ", visit.travel)
		return

func _same_visit(world, visit: Dictionary) -> bool:
	return is_instance_valid(world) and world == session.world and not world.closed and not world.retiring \
		and session.session_connection == visit.connection and session.epoch == visit.epoch \
		and world.generation == visit.epoch and world.area_id == visit.area_id

# Limit diagnostic work to the walk and keep no live references to owners.
# Only a material assigned to a published model can identify its shader.
const ModelMaterial = preload("res://systems/native_render/native_model_material.gd")
var _publications: Array[Dictionary] = []
var _programs_before := {}

func _published(reference, model) -> void:
	if _publications.size() >= 12:
		return
	var programs := {}
	for part in model.meshes:
		var material = part.material_override
		if material is ModelMaterial and material.shader != null:
			var key: Variant = ModelMaterial.shaders.find_key(material.shader)
			if key != null:
				programs[key] = not _programs_before.has(key)
	_publications.append({"frame": Engine.get_process_frames(), "model": reference.original_header.get("model", ""),
			"origin": reference.origin_resource, "new_since_click": programs})

func _walk(world, visit: Dictionary) -> void:
	# Leave the idle screenshot and file write outside the movement sample.
	for i in DRAIN_FRAMES:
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
	if FrameProfile.enabled:
		_programs_before = ModelMaterial.shaders.duplicate()
		_publications.clear()
		world.references.published.connect(_published)
	await session.probe_walk({"generation": visit.epoch, "position": [start.x + 1.5, start.y, start.z]})
	if session.closing:
		return
	if not _same_visit(world, visit) or not session.report.get("pointer_probe", {}).get("terrain_hit", false) \
			or int(session.report.get("pointer_commands", 0)) != commands + 1:
		_fail("Ground click was not dispatched in the captured world")
		return
	var moving := FrameSamples.new()
	var rebuilds: int = session._custom_renderer.actor_rebuilds if custom else 0
	var tints: int = session._custom_renderer.tint_updates if custom else 0
	var scenery: int = session._custom_renderer.static_faces if custom else 0
	var actors: int = session._custom_renderer.actor_faces if custom else 0
	var retained: int = session._custom_renderer.retained_faces if custom else 0
	var draws: Vector2i = session._custom_renderer.shadow_draws if custom else Vector2i.ZERO
	var lamp_start: Vector3i = session._custom_renderer.lamp_changes if custom else Vector3i.ZERO
	var budget = session._native_point_shadow_budget()
	var shadow_window := 0
	var marker_frames := 0
	var shadow_min := 4
	var shadow_max := 0
	var visibility: int = session._custom_renderer.visibility_updates if custom else 0
	var reasons: Dictionary = session._custom_renderer.rebuild_reasons.duplicate() if custom else {}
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
		var active: int = budget.active if is_instance_valid(budget) else 0
		if custom:
			active = session._custom_renderer.counts.get("shadow_sources", 0)
		shadow_min = mini(shadow_min, active)
		shadow_max = maxi(shadow_max, active)
		shadow_window += 1
		if custom and session._custom_renderer.counts.get("walk_marker_parts", 0) > 0:
			marker_frames += 1
		if Vector2(pose.x - prior.x, pose.z - prior.z).length_squared() > 0.00000001:
			last_motion = tick
			if prior_tick > 0:
				_sample_frame(moving, tick - prior_tick)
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
		for i in DRAIN_FRAMES:
			await get_tree().process_frame
			if session.closing:
				return
			if not _same_visit(world, visit):
				_fail("World changed before walk timing completed")
				return
		var walk := {"success": true, "requested_distance": 1.5, "server_distance": server_distance,
			"display_distance": display_distance}
		if world.references.published.is_connected(_published):
			world.references.published.disconnect(_published)
			walk.reference_publications = _publications.duplicate()
			_publications.clear()
			_programs_before.clear()
		_summarize(walk, moving)
		walk.shadow_min = shadow_min
		walk.shadow_max = shadow_max
		walk.shadow_window = shadow_window
		if custom:
			walk.marker_frames = marker_frames
			walk.first_marker_draws = session._custom_renderer.marker_draws
			if marker_frames > 0 and walk.first_marker_draws <= 0:
				_fail("The walk marker was admitted without a color submission")
				return
			walk.actor_rebuilds = session._custom_renderer.actor_rebuilds - rebuilds
			walk.tint_updates = session._custom_renderer.tint_updates - tints
			walk.static_faces = session._custom_renderer.static_faces - scenery
			walk.actor_faces = session._custom_renderer.actor_faces - actors
			walk.retained_actor_faces = session._custom_renderer.retained_faces - retained
			var added: Vector2i = session._custom_renderer.shadow_draws - draws
			walk.static_shadow_draws = added.x
			walk.actor_shadow_draws = added.y
			var changed: Vector3i = session._custom_renderer.lamp_changes - lamp_start
			walk.shadow_slots_added = changed.x
			walk.shadow_positions_changed = changed.y
			walk.shadow_ranges_only = changed.z
			walk.visibility_updates = session._custom_renderer.visibility_updates - visibility
			walk.rebuild_reasons = {}
			for reason in session._custom_renderer.rebuild_reasons:
				var changes: int = session._custom_renderer.rebuild_reasons[reason] - int(reasons.get(reason, 0))
				if changes > 0:
					walk.rebuild_reasons[reason] = changes
		visit.walk = walk
		print("DENSE_RENDER • walk • ", walk)
		return

func _orbit(world, visit: Dictionary) -> void:
	# Exercise the normal follow controller without capturing the OS cursor.
	# Apply the same physical mouse deltas on each renderer. Require the
	# observed camera pose to move and reverse before accepting timings.
	var controller = session.controller
	var camera: Camera3D = session.camera
	if not is_instance_valid(controller) or controller.camera != camera or controller.follow_state == null:
		_fail("Missing live follow camera")
		return
	for i in DRAIN_FRAMES:
		await get_tree().process_frame
		if session.closing: return
	if not _same_visit(world, visit) or not is_instance_valid(camera):
		_fail("World changed before orbit")
		return
	var initial := camera.get_camera_transform().basis.x
	var previous := initial
	var peak := 0.0
	var changed := 0
	var samples := FrameSamples.new()
	var budget = session._native_point_shadow_budget()
	var report := {"instances": world.instances.size(), "shadow_min": 4, "shadow_max": 0}
	var scenery: int = session._custom_renderer.static_faces if custom else 0
	var shadow_draws: Vector2i = session._custom_renderer.shadow_draws if custom else Vector2i.ZERO
	var last := Time.get_ticks_usec()
	for i in 120:
		controller.orbit(Vector2(4.0 if i < 60 else -4.0, 0.0))
		await get_tree().process_frame
		if session.closing: return
		if not _same_visit(world, visit) or camera != session.camera or not is_instance_valid(camera) \
				or camera != session.root.get_camera_3d() or controller != session.controller:
			_fail("World or camera changed during orbit")
			return
		var tick := Time.get_ticks_usec()
		_sample_frame(samples, tick - last)
		last = tick
		var current := camera.get_camera_transform().basis.x
		peak = maxf(peak, initial.angle_to(current))
		if previous.angle_to(current) > 0.00001:
			changed += 1
		previous = current
		var active: int = budget.active if is_instance_valid(budget) else 0
		if custom:
			active = session._custom_renderer.counts.get("shadow_sources", 0)
		report.shadow_min = mini(report.shadow_min, active)
		report.shadow_max = maxi(report.shadow_max, active)
	report.changed_frames = changed
	report.peak_degrees = rad_to_deg(peak)
	report.end_degrees = rad_to_deg(initial.angle_to(previous))
	if custom:
		report.static_faces = session._custom_renderer.static_faces - scenery
		var added: Vector2i = session._custom_renderer.shadow_draws - shadow_draws
		report.static_shadow_draws = added.x
		report.actor_shadow_draws = added.y
	for i in DRAIN_FRAMES:
		await get_tree().process_frame
		if session.closing: return
		if not _same_visit(world, visit):
			_fail("World changed before camera timing completed")
			return
	_summarize(report, samples)
	visit.orbit = report
	if changed < 100 or peak < deg_to_rad(1.0) or report.end_degrees >= report.peak_degrees * 0.5:
		_fail("Camera did not complete the out-and-back orbit")
		return
	report.success = true
	print("DENSE_RENDER • orbit • ", report)

func _busy(world, visit: Dictionary) -> void:
	# Follow the lane between brazier rows back through the spawn point.
	# Drive the same orbit by distance so slower clients see the same sweep.
	const DISTANCE := 3.0
	for i in DRAIN_FRAMES:
		await get_tree().process_frame
		if session.closing: return
	var initial: Dictionary = session.keyboard_context()
	var controller = session.controller
	var camera: Camera3D = session.camera
	if not _same_visit(world, visit) or initial.is_empty() or not world.instances.has(initial.id) \
			or not is_instance_valid(controller) or controller.follow_state == null \
			or not is_instance_valid(camera) or controller.camera != camera:
		_fail("Missing live actor or follow camera before busy walk")
		return
	var start: Vector3 = initial.position
	var origin: Vector3 = world.instances[initial.id].position
	var prior := origin
	var initial_axis := camera.get_camera_transform().basis.x
	var previous_axis := initial_axis
	var peak := 0.0
	var progress := 0.0
	var pixels := 0.0
	var budget = session._native_point_shadow_budget()
	var samples := FrameSamples.new()
	var report := {"moving_frames": 0, "shadow_min": 4, "shadow_max": 0,
		"instances_min": world.instances.size(), "instances_max": world.instances.size()}
	var group = world.particle_stream_group
	var particles: Dictionary = {}
	if visit.particles.enabled:
		if not is_instance_valid(group) or group.closed or group.scope_root != world:
			_fail("Missing particle stream before busy walk")
			return
		particles = group.renderer.call("dispatch", 2, {})
		report.particle_members = group.members.size()
	var draws: Vector2i = session._custom_renderer.shadow_draws if custom else Vector2i.ZERO
	var commands := int(session.report.get("pointer_commands", 0))
	var hit := {"position": Vector3(start.x - DISTANCE, start.z, -start.y), "shift_pressed": not session.invert_shift_walk}
	if not session.world_action(hit) or int(session.report.get("pointer_commands", 0)) != commands + 1:
		_fail("Busy walk waypoint rejected")
		return
	var last := Time.get_ticks_usec()
	var last_motion := last
	var settled := 0
	while not session.closing:
		await get_tree().process_frame
		if session.closing: return
		var current: Dictionary = session.keyboard_context()
		if not _same_visit(world, visit) or current.get("identity") != initial.identity or not world.instances.has(initial.id) \
				or not is_instance_valid(camera) or camera != session.camera or camera != session.root.get_camera_3d() \
				or not is_instance_valid(controller) or controller != session.controller or controller.camera != camera:
			_fail("World, actor or camera changed during busy walk")
			return
		var tick := Time.get_ticks_usec()
		var pose: Vector3 = world.instances[initial.id].position
		var axis := camera.get_camera_transform().basis.x
		peak = maxf(peak, initial_axis.angle_to(axis))
		if Vector2(pose.x - prior.x, pose.z - prior.z).length_squared() > 0.00000001:
			last_motion = tick
			settled = 0
			report.moving_frames += 1
			# Follow consumes each queued yaw on the next frame. Time only
			# intervals where both the actor and camera actually changed.
			if previous_axis.angle_to(axis) > 0.00001:
				_sample_frame(samples, tick - last)
				var active: int = budget.active if is_instance_valid(budget) else 0
				if custom: active = session._custom_renderer.counts.get("shadow_sources", 0)
				report.shadow_min = mini(report.shadow_min, active)
				report.shadow_max = maxi(report.shadow_max, active)
				report.instances_min = mini(report.instances_min, world.instances.size())
				report.instances_max = maxi(report.instances_max, world.instances.size())
			progress = clampf((origin.x - pose.x) / DISTANCE, progress, 1.0)
			var next := 240.0 * (1.0 - absf(2.0 * progress - 1.0))
			controller.orbit(Vector2(next - pixels, 0.0))
			pixels = next
		last = tick
		previous_axis = axis
		prior = pose
		var received: Vector3 = current.position
		settled += 1
		if settled <= DRAIN_FRAMES or tick - last_motion < 300000 or start.x - received.x < DISTANCE - 0.25 or origin.x - pose.x < DISTANCE - 0.25:
			continue
		report.server_distance = Vector2(received.x - start.x, received.y - start.y).length()
		report.display_distance = Vector2(pose.x - origin.x, pose.z - origin.z).length()
		report.peak_degrees = rad_to_deg(peak)
		report.end_degrees = rad_to_deg(initial_axis.angle_to(axis))
		if custom:
			var added: Vector2i = session._custom_renderer.shadow_draws - draws
			report.static_shadow_draws = added.x
			report.actor_shadow_draws = added.y
		if visit.particles.enabled:
			if not is_instance_valid(group) or group.closed or group != world.particle_stream_group:
				_fail("Particle stream changed during busy walk")
				return
			var state: Dictionary = group.renderer.call("dispatch", 2, {})
			report.particle_draws = state.draws - particles.draws
			report.particle_vertices = state.submitted_vertices - particles.submitted_vertices
			report.particle_generations = state.generation - particles.generation
		_summarize(report, samples)
		visit.busy = report
		if report.frames < 15 or peak < deg_to_rad(1.0) or report.end_degrees >= report.peak_degrees * 0.5:
			_fail("Insufficient simultaneous movement and camera rotation")
			return
		report.success = true
		print("DENSE_RENDER • busy • ", report)
		return

func _timing(samples: Array[int]) -> Dictionary:
	samples.sort()
	var sum := 0
	for value in samples:
		sum += value
	return {"mean": float(sum) / (samples.size() * 1000), "p95": samples[ceili(samples.size() * 0.95) - 1] / 1000.0,
		"p99": samples[ceili(samples.size() * 0.99) - 1] / 1000.0}
