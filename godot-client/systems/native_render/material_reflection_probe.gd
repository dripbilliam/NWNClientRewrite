extends Node

signal probe_updated

const State := preload("res://systems/native_render/material_detail_state.gd")
const Capture := preload("res://systems/native_render/material_reflection_capture.gd")
const Receivers := preload("res://systems/native_render/material_reflection_receivers.gd")
const Profile := preload("res://systems/native_render/frame_profile.gd")
const CapturePalette := preload("res://systems/native_render/native_light_palette.gd")
const CAMERA_MASK := (1 << 18) | 1
const SETTLE_SECONDS := 1.0
const MIN_CAPTURE_INTERVAL := 3.0
const MOVE_DISTANCE := 22.0
const FACE_GAP := 0.035
const RECEIVER_RETRY_SECONDS := 0.25
const DIRECTIONS := [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
const UPS := [Vector3.UP, Vector3.UP, Vector3.FORWARD, Vector3.BACK, Vector3.UP, Vector3.UP]

var _viewport: SubViewport
var _camera: Camera3D
var _capture: Capture
var _sample_scene: Callable
var _receivers := Receivers.new()
var _receiver_retry := 0.0
var _published: TextureCubemapRD
var _published_diffuse: Texture2DRD
var _origin := Vector3.ZERO
var _target := Vector3.ZERO
var _seconds_since_capture := MIN_CAPTURE_INTERVAL
var _settle_seconds := 0.0
var _light_count := -1
var _environment: Texture
var _face := -1
var _wait := 0.0
var _awaiting := false
var _closed := false
var _captures := 0
var _faces := 0
var _failure := ""

func configure(world: Node3D, sample_scene: Callable, display_color := false) -> void:
	_sample_scene = sample_scene
	_receivers.configure(world)
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(Capture.SIZE, Capture.SIZE)
	_viewport.world_3d = world.get_world_3d()
	_viewport.canvas_cull_mask = 0
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)
	_camera = Camera3D.new()
	_camera.fov = 90.0
	_camera.near = Capture.NEAR
	_camera.far = Capture.FAR
	_camera.cull_mask = CAMERA_MASK
	_capture = Capture.new()
	_capture.display_color = display_color
	var compositor := Compositor.new()
	compositor.compositor_effects = [_capture]
	_camera.compositor = compositor
	_viewport.add_child(_camera)
	_camera.make_current()
	State.claim_probe(self)
	set_process(true)

func _process(delta: float) -> void:
	_receivers.discover()
	_receiver_retry = maxf(_receiver_retry - delta, 0.0)
	var scene: Variant = _sample_scene.call()
	if not scene is Vector3 or not scene.is_finite():
		_settle_seconds = 0.0
		return
	_seconds_since_capture += delta
	if _face >= 0:
		_step_capture(delta)
		return
	var lights := CapturePalette.active.size()
	if lights != _light_count:
		_light_count = lights
		_settle_seconds = 0.0
	else:
		_settle_seconds += delta
	var scene_environment: Texture = CapturePalette.environment_cube if CapturePalette.environment_cube != CapturePalette.empty_environment_cube else CapturePalette.environment_texture
	var composition_changed := scene_environment != _environment
	if (_settle_seconds < SETTLE_SECONDS or _seconds_since_capture < MIN_CAPTURE_INTERVAL
		or (_published != null and not composition_changed and _origin.distance_squared_to(scene) <= MOVE_DISTANCE * MOVE_DISTANCE)):
		return
	if _receiver_retry > 0.0:
		return
	if not _receivers.has_nearby(scene):
		_receiver_retry = RECEIVER_RETRY_SECONDS
		return
	_environment = scene_environment
	_target = scene
	_face = 0
	_wait = 0.0
	_step_capture(0.0)

func _step_capture(delta: float) -> void:
	if _awaiting:
		var receipt := _capture.take_receipt()
		if not str(receipt.failure).is_empty():
			_fail(receipt.failure)
			return
		if int(receipt.face) != _face:
			_wait += delta
			if _wait > 1.0:
				_fail("No color frame from the local reflection camera.")
			return
		_faces += 1
		_awaiting = false
		_wait = FACE_GAP
		if _face == 5:
			_publish(receipt.cube, receipt.diffuse)
			_face = -1
			_seconds_since_capture = 0.0
			return
		_face += 1
	_wait = maxf(0.0, _wait - delta)
	if _wait > 0.0:
		return
	var began := Profile.begin()
	_camera.global_transform = Transform3D(Basis.looking_at(DIRECTIONS[_face], UPS[_face]), _target)
	_capture.arm(_face)
	RenderingServer.viewport_set_update_mode(_viewport.get_viewport_rid(), RenderingServer.VIEWPORT_UPDATE_ONCE)
	_awaiting = true
	Profile.finish("material_reflection_capture_submit_ms", began)

func _publish(handle: RID, diffuse: RID) -> void:
	if not handle.is_valid() or not diffuse.is_valid():
		_fail("Local light capture returned incomplete textures.")
		return
	var cube := TextureCubemapRD.new()
	cube.texture_rd_rid = handle
	var irradiance := Texture2DRD.new()
	irradiance.texture_rd_rid = diffuse
	if not State.publish_probe(self, cube, _target, irradiance):
		_release_capture(cube, irradiance)
		return
	_release_capture(_published, _published_diffuse)
	_published = cube
	_published_diffuse = irradiance
	_origin = _target
	_captures += 1
	probe_updated.emit()

func _release_capture(cube: TextureCubemapRD, diffuse: Texture2DRD) -> void:
	if cube != null or diffuse != null:
		RenderingServer.call_on_render_thread(_free_capture.bind(cube, diffuse))

func _free_capture(cube: TextureCubemapRD, diffuse: Texture2DRD) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	if cube != null and cube.texture_rd_rid.is_valid():
		var handle := cube.texture_rd_rid
		cube.texture_rd_rid = RID()
		rd.free_rid(handle)
	if diffuse != null and diffuse.texture_rd_rid.is_valid():
		var handle := diffuse.texture_rd_rid
		diffuse.texture_rd_rid = RID()
		rd.free_rid(handle)

func _fail(reason: String) -> void:
	_failure = reason
	push_warning(reason)
	set_process(false)

func status() -> Dictionary:
	return {"captures": _captures, "faces": _faces, "origin": _origin, "ready": _published != null,
		"face_size": Capture.SIZE, "mips": Capture.MIPS, "diffuse_ready": _published_diffuse != null,
		"diffuse_coefficients": Capture.DIFFUSE_COEFFICIENTS, "failure": _failure}.merged(_receivers.status())

func close() -> void:
	if _closed:
		return
	_closed = true
	set_process(false)
	_receivers.close()
	State.clear_probe(self)
	_release_capture(_published, _published_diffuse)
	_published = null
	_published_diffuse = null
	if _capture != null:
		_capture.close()

func _exit_tree() -> void:
	close()

