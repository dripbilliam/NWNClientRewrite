extends CanvasLayer
## The session remains responsible for its world and camera. This layer only
## submits the currently admitted geometry, below the normal 2D controls.
signal failed(reason: String)

const Surfaces = preload("res://tools/custom-renderer/admitted_surfaces.gd")
const Cache = preload("res://tools/custom-renderer/admitted_cache.gd")
const PropLayout = preload("res://tools/custom-renderer/admitted_props.gd")
const Palette = preload("res://systems/native_render/native_light_palette.gd")
const Anisotropy = preload("res://systems/native_render/native_texture_anisotropy.gd")
const Sampling = preload("res://tools/custom-renderer/admitted_sampling.gd")
const SkinData = preload("res://tools/custom-renderer/admitted_skin.gd")
const WorldPass = preload("res://tools/custom-renderer/admitted_pass.gd")
const Particles = preload("res://tools/custom-renderer/admitted_particles.gd")
const Extent = preload("res://systems/native_render/spatial_render_extent.gd")
const SurfaceState = preload("res://systems/native_render/native_surface_state.gd")
const GrassSource = preload("res://tools/custom-renderer/admitted_grass_source.gd")
const Highlight = preload("res://tools/custom-renderer/admitted_highlight.gd")

var screen := TextureRect.new()
var counts := {}
var prepare_usec := 0
var audit_materials := false
var timing := {}
var shadow_work := {}
var marker_draws := 0
var sample_id := 0
var particle_probe := Callable()
var grass_probe := Callable()
var highlight_probe := Callable()
var highlight_target := -1
var tab_probe := Callable()
var _measure := OS.get_cmdline_user_args().has("--dense-renderer-check")
var collect_usec := 0
var admission_usec := 0
var actor_usec := 0
var actor_match_usec := 0
var _source := Surfaces.new()
var _terrain_cache := Cache.new()
var _prop_cache := Cache.new()
var _prop_layout := PropLayout.new()
var _actor_cache := Cache.new()
var _pose_order: Array[MeshInstance3D] = []
var _actor_batches: Array[Dictionary] = []
var _excluded := {}
var _actor_casters := {}
var _caster_slots := PackedInt64Array()
var actor_rebuilds := 0
var visibility_updates := 0
var rebuild_reasons := {}
var tint_updates := 0
var static_faces := 0
var actor_faces := 0
var retained_faces := 0
var lamp_changes := Vector3i.ZERO
var shadow_draws := Vector2i.ZERO
var _poses := PackedFloat32Array()

class Group:
	var poses := PackedFloat32Array()
	var parts: Array[MeshInstance3D] = []
	var materials: Array[Material] = []
var _pass: WorldPass
var _size: Vector2i
var _world_id := 0
var _epoch := -1
var _white: ImageTexture
var _meshes := {}
var _skin_support := {}
var shadow_bounds_enabled := true
var batch_actor_shadows := true
var batch_scenery_shadows := true
var _solid_sent := {}
var _solid_uploads := {}
var _uploads := {}
var _next_id := 0
var _stride: Array[int] = []
var _had_actors := false
var _marker_cache := Cache.new()
var _had_marker := false
var _groups: Array[Dictionary] = [{}, {}, {}]
var _error := ""

func _ready() -> void:
	Palette.ensure()
	layer = -1
	add_child(screen)
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_SCALE
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	_white = ImageTexture.create_from_image(image)
	print("Custom world • terrain, placeables and actors • area and local light • split point shadows • native particles")
	RenderingServer.frame_pre_draw.connect(_submit)
	if not GDExtensionManager.is_extension_loaded(Surfaces.READER):
		GDExtensionManager.load_extension(Surfaces.READER)
	if not ClassDB.class_exists(&"NwnCustomTerrain") or not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_terrain_snapshot") \
			or not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_terrain_matches"):
		_fail("Custom terrain extension is unavailable", _pass)
	elif not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_actor_packet"):
		_fail("Custom actor reader is unavailable", _pass)
	elif not ClassDB.class_has_method(&"NwnCustomTerrain", &"custom_submit_batch"):
		_fail("Custom draw recorder is unavailable", _pass)

func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_submit)
	_clear()

func _clear() -> void:
	var previous := screen.texture as Texture2DRD
	screen.texture = null
	if previous != null:
		previous.texture_rd_rid = RID()
	if _pass != null:
		# A callable alone doesn't retain its target across the thread boundary.
		RenderingServer.call_on_render_thread(_release_pass.bind(_pass))
		_pass = null
	_meshes.clear()
	_solid_sent.clear()
	_solid_uploads = {}
	_skin_support.clear()
	_source = Surfaces.new()
	_terrain_cache = Cache.new()
	_prop_cache = Cache.new()
	_prop_layout = PropLayout.new()
	_actor_cache = Cache.new()
	_actor_batches.clear()
	_excluded.clear()
	_actor_casters = {}
	_caster_slots.clear()
	actor_rebuilds = 0
	visibility_updates = 0
	rebuild_reasons.clear()
	tint_updates = 0
	static_faces = 0
	actor_faces = 0
	retained_faces = 0
	lamp_changes = Vector3i.ZERO
	shadow_draws = Vector2i.ZERO
	highlight_probe = Callable()
	highlight_target = -1
	tab_probe = Callable()
	_pose_order.clear()
	_poses.clear()
	_uploads = {}
	_next_id = 0
	_stride.clear()
	_had_actors = false
	_marker_cache = Cache.new()
	_had_marker = false
	timing.clear()
	shadow_work.clear()
	marker_draws = 0
	for groups in _groups:
		groups.clear()
	counts = {}

static func _release_pass(owner: WorldPass) -> void:
	owner.release()

func _fail(reason: String, sender: WorldPass) -> void:
	if sender != _pass or not is_inside_tree():
		return
	_error = reason
	_clear()
	# The session owns the disconnect, error report and shutdown sequence.
	var message := "Custom world stopped • " + reason
	if failed.get_connections().is_empty():
		push_error(message)
		get_tree().quit(1)
	else:
		failed.emit(message)

func _present(handle: RID, sender: WorldPass) -> void:
	if sender != _pass or not is_inside_tree():
		return
	var output := Texture2DRD.new()
	# Texture2DRD emits changed on the render thread when the RID is installed.
	# Attach to the Control only after that work has completed.
	output.texture_rd_rid = handle
	RenderingServer.call_on_render_thread(_queue_attach.bind(output, sender))

func _queue_attach(output: Texture2DRD, sender: WorldPass) -> void:
	_attach.call_deferred(output, sender)

func _attach(output: Texture2DRD, sender: WorldPass) -> void:
	if sender != _pass or not is_inside_tree():
		return
	screen.texture = output
	print("Custom world • viewport 3D disabled • epoch %d • %s • %s" % [_epoch, _size, counts])

func _submit() -> void:
	if not _error.is_empty():
		return
	var session := get_tree()
	var root := session.root
	if not root.disable_3d:
		root.disable_3d = true
		_fail("3D viewport was re-enabled", _pass)
		return
	var world = session.get("world")
	var camera: Camera3D = session.get("camera")
	if session.get("closing") or not is_instance_valid(world) or world.closed or world.retiring \
			or world.generation != session.get("epoch") or not is_instance_valid(camera) \
			or not camera.is_inside_tree() or camera != root.get_camera_3d():
		if _pass != null:
			_clear()
		return
	var size := Extent.viewport_internal_size(root, true)
	if size == Vector2i.ZERO:
		if root.size.x > 0 and root.size.y > 0:
			_fail("Unsupported viewport size or scaling", _pass)
		return
	# Native surface output already transfers lighting into display space.
	# Standard scenes use a linear-light attachment for mesh blending.
	var linear_blend := not bool(world.get_meta("native_surface_output", false))
	if _pass == null or size != _size or _world_id != world.get_instance_id() or _epoch != world.generation \
			or _pass.linear_blend != linear_blend:
		_clear()
		_pass = WorldPass.new()
		_pass.linear_blend = linear_blend
		_size = size
		_world_id = world.get_instance_id()
		_epoch = world.generation
	var started := Time.get_ticks_usec()
	counts = _source.collect(world, camera, _poses, _measure)
	if _measure:
		admission_usec = Time.get_ticks_usec() - started
	var updates := {}
	counts.surfaces = 0
	counts.draws = 0
	_prepare(updates, 0, _source.tiles, _terrain_cache)
	_prepare(updates, 1, _source.props, _prop_cache)
	counts.reused = updates.is_empty()
	counts.terrain_reused = not updates.has(0)
	counts.props_reused = not updates.has(1)
	# Actors own a separate instance stream. The final empty update removes
	# all actor draws even when the remaining world has not changed.
	counts.skinned = 0
	counts.actor_parts = _source.actors.size() - _source.outside.size()
	var begin_actor := Time.get_ticks_usec() if _measure else 0
	actor_match_usec = 0
	if _had_actors or not _source.actors.is_empty():
		_prepare(updates, 2, _source.actors, _actor_cache)
	if _measure:
		actor_usec = Time.get_ticks_usec() - begin_actor
	_had_actors = not _source.actors.is_empty()
	# A marker update must not re-pack the replicated actor stream. Send
	# the empty list once on withdrawal, including when a click is canceled.
	counts.walk_marker_parts = _source.walk_marker.size()
	if _had_marker or not _source.walk_marker.is_empty():
		_prepare(updates, 3, _source.walk_marker, _marker_cache)
	_had_marker = not _source.walk_marker.is_empty()
	if audit_materials and _error.is_empty():
		for stream in [_terrain_cache, _prop_cache, _actor_cache, _marker_cache]:
			if not stream.verify_materials():
				_fail("Stale custom surface after material update", _pass)
				return
	counts.native_materials = _terrain_cache.native_materials + _prop_cache.native_materials + _actor_cache.native_materials + _marker_cache.native_materials
	counts.standard_materials = _terrain_cache.standard_materials + _prop_cache.standard_materials + _actor_cache.standard_materials + _marker_cache.standard_materials
	counts.base_lit_materials = _terrain_cache.base_lit_materials + _prop_cache.base_lit_materials + _actor_cache.base_lit_materials + _marker_cache.base_lit_materials
	counts.base_unshaded_materials = _terrain_cache.base_unshaded_materials + _prop_cache.base_unshaded_materials + _actor_cache.base_unshaded_materials + _marker_cache.base_unshaded_materials
	counts.linear_blend = linear_blend
	counts.actor_rebuilds = actor_rebuilds
	if _measure:
		counts.actor_materials = _actor_cache._materials.size()
		counts.actor_emission_readers = _actor_cache.emission_readers
	counts.visibility_updates = visibility_updates
	collect_usec = Time.get_ticks_usec() - started
	if not _error.is_empty():
		_fail(_error, _pass)
		return
	var projection := Particles.projection(camera)
	var eye := camera.get_camera_transform()
	var camera_view := Projection(eye.affine_inverse())
	var clip := projection * camera_view
	var view := PackedFloat32Array()
	for column in [clip.x, clip.y, clip.z, clip.w]:
		view.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	view.resize(20) # the last 16 bytes hold the batch offset and padding
	counts.uploads = _uploads.size()
	var frame := {"size": size, "uploads": _uploads, "updates": updates, "view": view.to_byte_array()}
	# AreaEnvironment publishes the scene background in sRGB. Native
	# surface output carries its linear value into the final color stage.
	var environment = session.get("environment")
	frame.background = Color.BLACK
	if is_instance_valid(environment) and environment.lighting_world != null \
			and environment.lighting_world.get_ref() == world and environment.environment != null:
		var area: Environment = environment.environment
		if area.background_mode == Environment.BG_COLOR:
			frame.background = area.background_color.srgb_to_linear() if environment.native_surface_output or linear_blend else area.background_color
	var gamma = session.get("gamma_controller")
	if is_instance_valid(gamma) and gamma.camera == camera:
		frame.output_effect = gamma.effect
		frame.projection = projection
	counts.output_effect = frame.has("output_effect")
	var fog := PackedFloat32Array(SurfaceState.packet(world))
	if fog.is_empty():
		fog.resize(8)
	counts.surface_fog = fog[7] != 0.0
	fog.append_array(PackedFloat32Array([-camera_view.x.z, -camera_view.y.z, -camera_view.z.z, -camera_view.w.z]))
	# Retain the exact pair used by this frame through render-thread submission.
	frame.environment_map = Palette.environment_texture
	frame.environment_cube = Palette.environment_cube
	frame.anisotropy = Anisotropy.LEVELS[root.anisotropic_filtering_level]
	frame.mip_bias = Sampling.bias(root)
	frame.environment_filtered = Palette.environment_anisotropic
	counts.environment_anisotropy = frame.anisotropy if frame.environment_filtered else 1
	counts.albedo_anisotropy = frame.anisotropy
	counts.anisotropic_materials = _terrain_cache.anisotropic_materials + _prop_cache.anisotropic_materials + _actor_cache.anisotropic_materials + _marker_cache.anisotropic_materials
	var environment_kind := 2 if Palette.environment_cube != Palette.empty_environment_cube else int(Palette.environment_texture != Palette.empty_environment)
	counts.environment_kind = environment_kind
	var p := eye.origin
	var x := eye.basis.x
	var y := eye.basis.y
	fog.append_array(PackedFloat32Array([p.x, p.y, p.z, environment_kind, x.x, x.y, x.z, 0, y.x, y.y, y.z, 0]))
	frame.fog = fog.to_byte_array()
	var grass_error := GrassSource.collect(world, camera, frame, counts)
	if not grass_error.is_empty():
		_fail(grass_error, _pass)
		return
	if _measure and grass_probe.is_valid() and counts.grass_draws > 0:
		frame.grass_probe = grass_probe
		grass_probe = Callable()
	var particle_error := Particles.collect(world, _source.admitted, camera, projection, camera_view, frame)
	if not particle_error.is_empty():
		_fail(particle_error, _pass)
		return
	counts.particle_stream = frame.has("particles")
	counts.glow_parts = Highlight.collect(session.get("registry"), world, camera, _source.admitted, frame)
	if _measure and highlight_probe.is_valid() and frame.has("highlight") and frame.highlight.owners == [highlight_target]:
		frame.highlight_probe = highlight_probe
		highlight_probe = Callable()
	elif _measure and tab_probe.is_valid() and frame.has("highlight") and frame.highlight.owners.size() > 1:
		var selection = session.get("registry").native_highlight
		if selection.hovered == -1 and selection.tab_members.size() > 1:
			frame.highlight_probe = tab_probe
			tab_probe = Callable()
	if _measure and particle_probe.is_valid() and counts.particle_stream:
		frame.particle_probe = particle_probe
		particle_probe = Callable()
	# Share the client's ordered, faded light data. The world shader reads
	# only the lighting values. The last 8 bytes per lamp are opaque IDs.
	var focus = world.get("focus_lighting")
	var lights := PackedByteArray()
	if is_instance_valid(focus) and not focus.closed and focus.world == world:
		lights = focus.custom_world_lighting()
	if lights.is_empty():
		lights.resize(48)
	if lights.size() < 48 or lights.size() % 48 != 0 or lights.decode_float(44) != float(lights.size() / 48 - 1):
		_fail("Invalid area light data", _pass)
		return
	counts.lights = lights.size() / 48 - 1
	counts.shadow_sources = int(lights.decode_float(28))
	frame.lights = lights
	frame.base_lighting = counts.base_lit_materials > 0 and lights.decode_float(12) > 0.5
	frame.bounds = _source.actor_bounds if shadow_bounds_enabled else {}
	frame.cull = shadow_bounds_enabled
	frame.batch_actor_shadows = batch_actor_shadows
	frame.batch_scenery_shadows = batch_scenery_shadows
	frame.solid_uploads = _solid_uploads
	_solid_uploads = {}
	if _measure:
		sample_id += 1
		frame.tag = sample_id
		frame.receive = _receive.bind(_pass)
		if _had_marker and marker_draws == 0:
			frame.marker_probe = _marker_submitted.bind(_pass)
	frame.report_faces = _report_faces.bind(_pass, sample_id)
	_uploads = {}
	prepare_usec = Time.get_ticks_usec() - started
	RenderingServer.call_on_render_thread(_pass.draw.bind(frame, _present.bind(_pass), _fail.bind(_pass)))

func _report_faces(scenery: int, movers: int, changes: Vector3i, draws: Vector2i, retained: int, sender: WorldPass, tag: int) -> void:
	if sender == _pass and is_inside_tree():
		if _measure:
			shadow_work[tag] = Vector4i(scenery, movers, draws.x, draws.y)
		shadow_draws += draws
		static_faces += scenery
		actor_faces += movers
		retained_faces += retained
		lamp_changes += changes

func _marker_submitted(draws: int, sender: WorldPass) -> void:
	if sender == _pass and is_inside_tree():
		marker_draws = draws

func _receive(tag: int, cpu_usec: int, gpu_usec: int, sender: WorldPass) -> void:
	if sender == _pass and is_inside_tree():
		timing[tag] = [cpu_usec, gpu_usec]

# Separate resident records from per-view draws as in Alloy's RouteParts.
# One shared mesh can have both visible and excluded instances. Preserve
# their offsets and split only at the gaps. Never share mutable descriptors
# between the main-thread templates and the render-thread draw list.
func _visible_batches() -> Array[Dictionary]:
	var visible: Array[Dictionary] = []
	_excluded = _source.outside.duplicate()
	var part := 0
	var surfaces := 0
	for batch in _actor_batches:
		var length: int = batch.count
		if length == 1:
			if not _excluded.has(_pose_order[part]):
				var mode := _actor_cache.modes[part]
				if batch.mode == mode:
					visible.append(batch)
				else:
					var row := batch.duplicate()
					row.mode = mode
					visible.append(row)
				surfaces += 1
			part += 1
			continue
		var start := 0
		while start < length:
			if _excluded.has(_pose_order[part + start]):
				start += 1
				continue
			var mode := _actor_cache.modes[part + start]
			var end := start + 1
			while end < length and _actor_cache.modes[part + end] == mode and not _excluded.has(_pose_order[part + end]):
				end += 1
			if start == 0 and end == length and mode == batch.mode:
				visible.append(batch)
			else:
				var run := batch.duplicate()
				run.offset += start * run.stride
				run.count = end - start
				run.mode = mode
				visible.append(run)
			surfaces += end - start
			start = end
		part += length
	_actor_cache.surfaces = surfaces
	_actor_cache.draws = visible.size()
	return visible

# Draw order is stable across pose changes. Keep the material and surface
# groups on the render thread and refresh only the rows animation owns.
func _animate() -> PackedByteArray:
	var i := 0
	var packet := _source.packet
	for j in (packet.manual_draws.size() if packet.valid else _pose_order.size()):
		var part := packet.manual_draws[j] if packet.valid else j
		if packet.valid:
			i = packet.pose_offsets[part]
		var node := _pose_order[part]
		var pose := node.global_transform
		var b := pose.basis
		var p := pose.origin
		_poses[i] = b.x.x
		_poses[i+1] = b.y.x
		_poses[i+2] = b.z.x
		_poses[i+3] = p.x
		_poses[i+4] = b.x.y
		_poses[i+5] = b.y.y
		_poses[i+6] = b.z.y
		_poses[i+7] = p.y
		_poses[i+8] = b.x.z
		_poses[i+9] = b.y.z
		_poses[i+10] = b.z.z
		_poses[i+11] = p.z
		i += 16
		if node.skin != null:
			var palette := SkinData.palette(node)
			if palette.is_empty():
				_error = "Invalid skin palette in " + str(node.name)
				return PackedByteArray()
			_bound_skin(node, palette)
			for value in palette:
				_poses[i] = value
				i += 1
			counts.skinned += 1
	return _poses.to_byte_array()

func _bound_skin(node: MeshInstance3D, palette: PackedFloat32Array) -> void:
	var support: SkinData.Support = _skin_support.get(node.mesh)
	if support != null:
		_source.actor_bounds[-node.get_instance_id()] = support.projected(palette, node.global_transform)

func _prepare(updates: Dictionary, index: int, nodes: Array[MeshInstance3D], cache: Cache) -> void:
	var animated := index == 2
	var packet := _source.packet if animated else null
	var verified := (index == 0 and _source.verified_tiles) or (index == 1 and _source.verified_props)
	var before_match := Time.get_ticks_usec() if _measure and animated else 0
	var prop_tints := index == 1 and not _prop_layout.poses.is_empty()
	var checks := cache._pending.size() if _measure and animated else 0
	var reuse := cache.materials_match(prop_tints) if verified else cache.matches(nodes, animated, packet, prop_tints)
	if _measure and animated:
		actor_match_usec = Time.get_ticks_usec() - before_match
		if reuse:
			counts.actor_material_checks = checks
	if reuse:
		if animated:
			if packet.valid:
				_poses = packet.poses
				# The next packet reads our updated pose template. Drop the
				# duplicate reference before tint and skin writes detach it.
				packet.poses = PackedFloat32Array()
			var update := {}
			tint_updates += cache.update_tints(_poses)
			var modes_changed := not cache.mode_changes.is_empty()
			if modes_changed:
				update.casters = _casters(_actor_batches, _pose_order, index, cache.mode_changes)
			if _excluded != _source.outside or modes_changed:
				visibility_updates += 1
				update.batches = _visible_batches()
			update.poses = _animate()
			updates[index] = update
			counts.pose_only = not update.has("batches")
		elif prop_tints and not cache._changed.is_empty():
			cache.update_tints(_prop_layout.poses)
			var update := {"poses": _prop_layout.poses.to_byte_array()}
			if not cache.mode_changes.is_empty():
				_prop_layout.regroup(cache.modes)
				cache.draws = _prop_layout.batches.size()
				update.batches = _prop_layout.batches
				update.casters = _casters(_prop_layout.batches, _prop_layout.parts, index)
			updates[index] = update
			if _measure:
				counts.prop_update = "regroup" if update.has("batches") else "tint"
		if not cache._light_changes.is_empty():
			if not updates.has(index):
				updates[index] = {}
			updates[index].response = cache.refresh_response()
		counts.surfaces += cache.surfaces
		counts.draws += cache.draws
		return
	if _measure and index < 2:
		if not counts.has("scenery_misses"):
			counts.scenery_misses = {}
		counts.scenery_misses["terrain" if index == 0 else "props"] = cache.miss
	var trace := animated and _measure
	var started := Time.get_ticks_usec() if trace else 0
	var profile := {}
	var retained: Dictionary = packet.retained() if animated else {}
	# Current native proof covers handles, membership and transforms.
	# Check mutable material values independently before borrowing a draw.
	var refreshed := not retained.is_empty() and cache.materials_match(true)
	var singles := refreshed and _actor_batches.size() == _pose_order.size()
	if refreshed:
		tint_updates += cache.update_tints(packet.poses)
	if trace:
		profile.retained = Time.get_ticks_usec() - started
	if animated:
		counts.reused_actor_parts = retained.size()
		_pose_order.clear()
		actor_rebuilds += 1
		if _measure:
			rebuild_reasons[cache.miss] = int(rebuild_reasons.get(cache.miss, 0)) + 1
		counts.pose_only = false
	for node in nodes:
		if retained.has(node):
			var old: Vector2i = retained[node]
			var part := cache.part_at(old.x)
			if singles:
				var surface := part.surface
				if surface.used == 1:
					var index_in_draw := surface.indices[0]
					var draw := _actor_batches[index_in_draw]
					var mode := cache.modes[index_in_draw]
					var groups := _groups[mode]
					if not groups.has(draw.id):
						groups[draw.id] = {}
					var textures: Dictionary = groups[draw.id]
					if not textures.has(draw.texture):
						part.previous_draw = index_in_draw
						textures[draw.texture] = part
						continue
			_append_instance(node, index, part, old.y)
		else:
			_append_instance(node, index)
		if not _error.is_empty():
			return
	if trace:
		profile.groups = Time.get_ticks_usec() - started
	var poses := PackedFloat32Array()
	var surfaces := 0
	var batches: Array[Dictionary] = []
	var parts: Array[MeshInstance3D] = []
	# Adjacent surviving draws can copy one range of the validated pose
	# packet. Flush before a gap, a new group or the end of the stream.
	var prior: PackedFloat32Array = packet.poses if singles else PackedFloat32Array()
	# Preserve owner slots only for parts proved by the native packet.
	# New actors and manual parts still need the current ownership map.
	var direct := singles and cache._materials.size() == _actor_batches.size()
	var owners := _source.caster_owners(true) if direct else {}
	var slots := PackedInt64Array()
	# Grouping has finished reading the previous material destinations.
	# Register new destinations as we write the compact pose stream.
	cache.capture(nodes, retained, refreshed)
	if trace:
		profile.materials = Time.get_ticks_usec() - started
	var run_start := 0
	var run_end := 0
	var runs := 0
	# Opaque and cutout surfaces establish depth before water and other blends.
	for mode in [0, 2, 1]:
		var groups := _groups[mode]
		for id in groups:
			for texture in groups[id]:
				var item: Variant = groups[id][texture]
				if item is Cache.Part:
					var part := item as Cache.Part
					var draw := _actor_batches[part.previous_draw]
					var begin: int = draw.offset * 4
					if begin != run_end:
						if run_end > run_start:
							poses.append_array(prior.slice(run_start, run_end))
							runs += 1
						run_start = begin
						run_end = begin
					var destination := poses.size() + run_end - run_start
					if begin != destination or draw.mode != mode:
						draw = draw.duplicate()
						draw.offset = destination / 4
						draw.mode = mode
					batches.append(draw)
					parts.append(part.node)
					var binding := part.surface
					if binding.used == 0:
						# Native validation confirmed the same mesh transparency.
						# The single slot still holds its original opacity.
						binding.indices[0] = surfaces
						binding.offsets[0] = destination + 12
						binding.used = 1
						cache.modes.append(mode)
					else:
						# A new, earlier draw can share this material.
						cache.track_tint(part.override, destination + 12, 1.0 - part.transparency, mode)
					if direct:
						slots.append(_caster_slots[part.previous_draw])
					run_end += 16
					surfaces += 1
					continue
				if run_end > run_start:
					poses.append_array(prior.slice(run_start, run_end))
					runs += 1
					run_start = run_end
				var group: Group = item
				var stride := _stride[id]
				var instances := group.poses.size() / (4 * stride)
				if direct:
					var node := group.parts[0]
					# A shared group needs the general run splitter below.
					if instances != 1 or not owners.has(node):
						direct = false
					elif node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
						slots.append(0)
					else:
						slots.append(-node.get_instance_id() if node.skin != null else owners[node])
				# Keep the existing instance order (especially for blends). A
				# shared albedo needs a new draw only at a sampler boundary.
				var first := 0
				while first < instances:
					var sampling := cache.sampling_for(group.materials[first])
					var end := first + 1
					while end < instances and cache.sampling_for(group.materials[end]) == sampling:
						end += 1
					batches.append({"id": id, "texture": texture, "sampling": sampling, "mode": mode,
						"offset": poses.size() / 4 + first * stride, "stride": stride, "count": end - first, "stream": index})
					first = end
				for i in instances:
					var opacity := 1.0 - group.parts[i].transparency if index != 0 else 1.0
					cache.track_tint(group.materials[i], poses.size() + 4 * i * stride + 12, opacity, mode)
				surfaces += instances
				poses.append_array(group.poses)
				parts.append_array(group.parts)
		groups.clear()
	if run_end > run_start:
		poses.append_array(prior.slice(run_start, run_end))
		runs += 1
	if trace:
		profile.packed = Time.get_ticks_usec() - started
	if animated:
		_poses = poses
		_pose_order = parts
		_actor_batches = batches
		_source.capture_actors(parts, batches)
	if trace:
		profile.packet = Time.get_ticks_usec() - started
	cache.draws = batches.size()
	cache.surfaces = surfaces
	if index == 1:
		_prop_layout = PropLayout.new()
		_prop_layout.capture(nodes, parts, batches, poses, _meshes)
	if animated:
		if _source.outside.is_empty():
			_excluded.clear()
		else:
			batches = _visible_batches()
			surfaces = _actor_cache.surfaces
	if trace:
		profile.color = Time.get_ticks_usec() - started
	counts.surfaces += surfaces
	counts.draws += batches.size()
	updates[index] = {"batches": batches, "poses": poses.to_byte_array(), "response": cache.capture_response(poses.size())}
	if index != 3:
		updates[index].casters = _single_casters(slots) if direct else _casters(_actor_batches if animated else batches, parts, index)
	if trace:
		profile.casters = Time.get_ticks_usec() - started
		counts.layout = {"elapsed_us": profile, "parts": parts.size(), "batches": _actor_batches.size(),
			"materials": cache._materials.size(), "manual": packet.manual_parts.size(), "pose_runs": runs, "direct": direct}

# The color rows here are immutable and already have their final offsets.
# The render thread can keep a recorded group only when every row matches.
func _single_casters(slots: PackedInt64Array) -> Dictionary:
	var current := {}
	for i in slots.size():
		var key := slots[i]
		if key == 0:
			continue
		if not current.has(key):
			current[key] = []
		var row := _actor_batches[i]
		if row.mode != 1:
			current[key].append(row)
	for key in current:
		if current[key] == _actor_casters.get(key):
			current[key] = _actor_casters[key]
	_actor_casters = current
	_caster_slots = slots
	return current

# Keep color culling out of the lamp view. Each run references the same
# instance/skin rows and mesh buffers as the corresponding color draw.
func _casters(batches: Array[Dictionary], parts: Array[MeshInstance3D], stream: int, changes := PackedInt32Array()) -> Dictionary:
	# A layout change replaces the whole index. A fade only affects the
	# owner of each changed part. Never mutate a list held by a queued draw.
	var animated := stream == 2
	var partial := animated and not changes.is_empty()
	var dirty := {}
	var owners := {}
	var by_owner := {}
	if partial:
		by_owner = _actor_casters.duplicate()
		for index in changes:
			var key := _caster_slots[index]
			if key != 0 and not dirty.has(key):
				dirty[key] = true
				by_owner[key] = []
	elif animated:
		owners = _source.caster_owners()
		_caster_slots.resize(parts.size())
	var part := 0
	for batch in batches:
		var run := {}
		var previous := -1
		for i in batch.count:
			var cursor := part
			part += 1
			var owner := 0
			if partial:
				owner = _caster_slots[cursor]
				if not dirty.has(owner):
					previous = -1
					continue
			else:
				var node := parts[cursor]
				if node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					if animated:
						_caster_slots[cursor] = 0
					previous = -1
					continue
				if animated:
					# Negative IDs address deforming parts separately.
					owner = -node.get_instance_id() if node.skin != null else owners[node]
					_caster_slots[cursor] = owner
				if not by_owner.has(owner):
					by_owner[owner] = []
			var mode: int = _actor_cache.modes[cursor] if animated else batch.mode
			if mode == 1:
				previous = -1
				continue
			if batch.count == 1 and batch.mode == mode:
				# A single draw is already an immutable one-owner shadow run.
				by_owner[owner].append(batch)
				continue
			if previous == owner and run.mode == mode:
				run.count += 1
				continue
			run = batch.duplicate()
			run.offset += i * batch.stride
			run.count = 1
			run.mode = mode
			by_owner[owner].append(run)
			previous = owner
	if animated:
		_actor_casters = by_owner
	return by_owner

func _append_instance(node: MeshInstance3D, stream: int, previous: Cache.Part = null, offset := 0) -> void:
	var mesh := (previous.geometry if previous != null else node.mesh) as ArrayMesh
	if mesh == null:
		_error = "Expected an ArrayMesh for " + str(node.name)
		return
	var palette := PackedFloat32Array()
	var skinned := previous == null and node.skin != null
	if skinned:
		palette = SkinData.palette(node)
		if palette.is_empty():
			_error = "Invalid skin palette in " + str(node.name)
			return
		counts.skinned += 1
	var stride := 4 + palette.size() / 4
	if not _meshes.has(mesh):
		var ids: Array[int] = []
		if skinned:
			_skin_support[mesh] = SkinData.Support.new()
		for i in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(i)
			if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES or arrays.is_empty() \
					or arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_NORMAL] == null or arrays[Mesh.ARRAY_TEX_UV] == null:
				_error = "Unsupported triangle data in " + str(node.name)
				return
			var id := _next_id
			_next_id += 1
			var weights := PackedByteArray()
			if skinned:
				weights = SkinData.weights(arrays, node.skin.get_bind_count(), _skin_support[mesh])
				if weights.is_empty():
					_error = "Unsupported skin weights in " + str(node.name)
					return
			_stride.append(stride)
			_uploads[id] = {"arrays": arrays, "weights": weights}
			ids.append(id)
		_meshes[mesh] = ids
	if stream == 2 and skinned and not _meshes[mesh].is_empty() and _stride[_meshes[mesh][0]] == stride:
		_bound_skin(node, palette)
	var pose := node.global_transform if previous == null else Transform3D.IDENTITY
	for i in mesh.get_surface_count():
		# The packet validates material identity, never its mutable properties.
		var mat := previous.override if previous != null else node.get_active_material(i)
		var tint := Color.WHITE
		var texture: Texture2D
		var mode := 0
		if mat != null:
			if not ("albedo_color" in mat and "albedo_texture" in mat and "transparency" in mat):
				_error = "Unsupported surface material in " + str(node.name)
				return
			texture = mat.get("albedo_texture")
			tint = mat.get("albedo_color")
			match mat.get("transparency"):
				BaseMaterial3D.TRANSPARENCY_ALPHA: mode = 1
				BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR: mode = 2
				BaseMaterial3D.TRANSPARENCY_DISABLED: pass
				_:
					_error = "Unsupported transparency in " + str(node.name)
					return
		if texture == null:
			texture = _white
		tint.a *= 1.0 - (previous.transparency if previous != null else node.transparency)
		if tint.a < 1.0:
			mode = 1
		var id: int = _meshes[mesh][i]
		# A blended prop can become opaque without another mesh upload.
		# Keep one position/index range per rigid surface across streams.
		if stream != 3 and stride == 4 and not _solid_sent.has(id):
			var source: Array = _uploads[id].arrays if _uploads.has(id) else mesh.surface_get_arrays(i)
			_solid_uploads[id] = [source[Mesh.ARRAY_VERTEX], source[Mesh.ARRAY_INDEX]]
			_solid_sent[id] = true
		if stride != _stride[id]:
			_error = "Mesh reused with an incompatible skin in " + str(node.name)
			return
		var groups := _groups[mode]
		if not groups.has(id):
			groups[id] = {}
		var textures: Dictionary = groups[id]
		var current: Variant = textures.get(texture)
		var group := current as Group
		if group == null:
			group = Group.new()
			# An arrival can turn a previous single into a shared draw.
			# Materialize its first member before appending the newcomer.
			if current is Cache.Part:
				var part := current as Cache.Part
				var begin: int = 4 * _actor_batches[part.previous_draw].offset
				group.parts.append(part.node)
				group.materials.append(part.override)
				group.poses = _source.packet.poses.slice(begin, begin + 16)
			textures[texture] = group
		group.parts.append(node)
		group.materials.append(mat)
		if previous != null:
			var row := _source.packet.poses.slice(offset, offset + 16)
			row[12] = tint.r
			row[13] = tint.g
			row[14] = tint.b
			row[15] = tint.a
			group.poses.append_array(row)
			continue
		var b := pose.basis
		var p := pose.origin
		group.poses.append_array(PackedFloat32Array([
			b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z,
			tint.r, tint.g, tint.b, tint.a]))
		if not palette.is_empty():
			group.poses.append_array(palette)
