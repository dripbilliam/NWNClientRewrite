extends CanvasLayer
## The session remains responsible for its world and camera. This layer only
## submits the currently admitted geometry, below the normal 2D controls.
signal failed(reason: String)

const Surfaces = preload("res://tools/custom-renderer/admitted_surfaces.gd")
const Cache = preload("res://tools/custom-renderer/admitted_cache.gd")
const WorldPass = preload("res://tools/custom-renderer/admitted_pass.gd")
const Extent = preload("res://systems/native_render/spatial_render_extent.gd")

var screen := TextureRect.new()
var counts := {}
var prepare_usec := 0
var collect_usec := 0
var _source := Surfaces.new()
var _terrain_cache := Cache.new()
var _prop_cache := Cache.new()
var _pass: WorldPass
var _size: Vector2i
var _world_id := 0
var _epoch := -1
var _white: ImageTexture
var _meshes := {}
var _uploads := {}
var _next_id := 0
var _groups: Array[Dictionary] = [{}, {}, {}]
var _error := ""

func _ready() -> void:
	layer = -1
	add_child(screen)
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_SCALE
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	_white = ImageTexture.create_from_image(image)
	print("Custom world • terrain and placeables only • basic diffuse lighting • no actors, effects or shadows yet")
	RenderingServer.frame_pre_draw.connect(_submit)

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
	_source = Surfaces.new()
	_terrain_cache = Cache.new()
	_prop_cache = Cache.new()
	_uploads = {}
	_next_id = 0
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
	if _pass == null or size != _size or _world_id != world.get_instance_id() or _epoch != world.generation:
		_clear()
		_pass = WorldPass.new()
		_size = size
		_world_id = world.get_instance_id()
		_epoch = world.generation
	var started := Time.get_ticks_usec()
	counts = _source.collect(world, camera)
	var updates := {}
	counts.surfaces = 0
	counts.draws = 0
	_prepare(updates, 0, _source.tiles, _terrain_cache)
	_prepare(updates, 1, _source.props, _prop_cache)
	counts.reused = updates.is_empty()
	counts.terrain_reused = not updates.has(0)
	counts.props_reused = not updates.has(1)
	collect_usec = Time.get_ticks_usec() - started
	if not _error.is_empty():
		_fail(_error, _pass)
		return
	var clip := camera.get_camera_projection() * Projection(camera.get_camera_transform().affine_inverse())
	var view := PackedFloat32Array()
	for column in [clip.x, clip.y, clip.z, clip.w]:
		view.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	view.resize(20) # the last 16 bytes hold the batch offset and padding
	counts.uploads = _uploads.size()
	var frame := {"size": size, "uploads": _uploads, "updates": updates, "view": view.to_byte_array()}
	_uploads = {}
	prepare_usec = Time.get_ticks_usec() - started
	RenderingServer.call_on_render_thread(_pass.draw.bind(frame, _present.bind(_pass), _fail.bind(_pass)))

func _prepare(updates: Dictionary, index: int, nodes: Array[MeshInstance3D], cache: Cache) -> void:
	if cache != null and cache.matches(nodes):
		counts.surfaces += cache.surfaces
		counts.draws += cache.draws
		return
	for node in nodes:
		_append_instance(node)
		if not _error.is_empty():
			return
	var poses := PackedFloat32Array()
	var batches: Array[Dictionary] = []
	# Opaque and cutout surfaces establish depth before water and other blends.
	for mode in [0, 2, 1]:
		var groups := _groups[mode]
		for id in groups:
			for texture in groups[id]:
				var group: PackedFloat32Array = groups[id][texture]
				batches.append({"id": id, "texture": texture, "mode": mode, "offset": poses.size() / 16, "count": group.size() / 16})
				poses.append_array(group)
		groups.clear()
	var surfaces := poses.size() / 16
	if cache != null:
		cache.capture(nodes, {"draws": batches.size(), "surfaces": surfaces})
	counts.surfaces += surfaces
	counts.draws += batches.size()
	updates[index] = {"batches": batches, "poses": poses.to_byte_array()}

func _append_instance(node: MeshInstance3D) -> void:
	var mesh := node.mesh as ArrayMesh
	if mesh == null:
		_error = "Expected an ArrayMesh for " + str(node.name)
		return
	if not _meshes.has(mesh):
		var ids: Array[int] = []
		for i in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(i)
			if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES or arrays.is_empty() \
					or arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_NORMAL] == null or arrays[Mesh.ARRAY_TEX_UV] == null:
				_error = "Unsupported triangle data in " + str(node.name)
				return
			var id := _next_id
			_next_id += 1
			_uploads[id] = arrays
			ids.append(id)
		_meshes[mesh] = ids
	var pose := node.global_transform
	var b := pose.basis
	var p := pose.origin
	for i in mesh.get_surface_count():
		var mat := node.get_active_material(i)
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
		tint.a *= 1.0 - node.transparency
		if tint.a < 1.0:
			mode = 1
		var id: int = _meshes[mesh][i]
		var groups := _groups[mode]
		if not groups.has(id):
			groups[id] = {}
		if not groups[id].has(texture):
			groups[id][texture] = PackedFloat32Array()
		groups[id][texture].append_array(PackedFloat32Array([
			b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z,
			tint.r, tint.g, tint.b, tint.a]))
