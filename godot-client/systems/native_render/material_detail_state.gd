extends RefCounted

const ORIGINAL := 0
const MATERIALS := 1
const LOCAL_REFLECTIONS := 2
const SCREEN_SPACE_REFLECTIONS := 3

static var _empty_probe: Cubemap
static var _empty_diffuse: Texture2D
static var _probe_texture: TextureLayered
static var _probe_origin := Vector3.ZERO
static var _probe_owner := 0
# Chosen once before the client publishes materials or starts pipeline warmup.
# Shader variants and the scene color target must agree for the full session.
static var hdr_pbr := false
static var _quality := ORIGINAL
static var _probe_ready := false

static func ensure() -> void:
	if _empty_probe != null:
		return
	var black := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	black.fill(Color.BLACK)
	var faces: Array[Image] = [black, black, black, black, black, black]
	_empty_probe = Cubemap.new()
	_empty_probe.create_from_images(faces)
	_empty_diffuse = ImageTexture.create_from_image(Image.create(9, 1, false, Image.FORMAT_RGBAH))
	RenderingServer.global_shader_parameter_add(&"nwn_material_detail", RenderingServer.GLOBAL_VAR_TYPE_INT, _quality)
	RenderingServer.global_shader_parameter_add(&"nwn_material_local_probe", RenderingServer.GLOBAL_VAR_TYPE_SAMPLERCUBE, _empty_probe)
	RenderingServer.global_shader_parameter_add(&"nwn_material_local_probe_origin", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	RenderingServer.global_shader_parameter_add(&"nwn_material_local_probe_ready", RenderingServer.GLOBAL_VAR_TYPE_BOOL, false)
	RenderingServer.global_shader_parameter_add(&"nwn_material_diffuse_probe", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _empty_diffuse)
	RenderingServer.global_shader_parameter_add(&"nwn_material_diffuse_probe_origin", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	RenderingServer.global_shader_parameter_add(&"nwn_material_diffuse_probe_ready", RenderingServer.GLOBAL_VAR_TYPE_BOOL, false)

static func set_quality(value: int) -> void:
	if _quality == value:
		return
	_quality = value
	ensure()
	RenderingServer.global_shader_parameter_set(&"nwn_material_detail", value)
	if value < LOCAL_REFLECTIONS:
		_reset_probe()

static func quality() -> int:
	return _quality

static func claim_probe(owner: Object) -> void:
	ensure()
	_reset_probe()
	_probe_owner = owner.get_instance_id()

static func publish_probe(owner: Object, cube: TextureLayered, origin: Vector3, diffuse: Texture2D = null) -> bool:
	if _probe_owner != owner.get_instance_id() or _quality < LOCAL_REFLECTIONS:
		return false
	_probe_texture = cube
	_probe_origin = origin
	RenderingServer.global_shader_parameter_set(&"nwn_material_local_probe", cube)
	RenderingServer.global_shader_parameter_set(&"nwn_material_local_probe_origin", origin)
	RenderingServer.global_shader_parameter_set(&"nwn_material_local_probe_ready", true)
	RenderingServer.global_shader_parameter_set(&"nwn_material_diffuse_probe", diffuse if diffuse != null else _empty_diffuse)
	RenderingServer.global_shader_parameter_set(&"nwn_material_diffuse_probe_origin", origin)
	RenderingServer.global_shader_parameter_set(&"nwn_material_diffuse_probe_ready", diffuse != null)
	_probe_ready = true
	return true

# Main-thread snapshot for the screen-space compositor's off-screen fallback.
static func probe_sample() -> Dictionary:
	return {"cube": _probe_texture, "origin": _probe_origin} if _probe_ready else {}

static func clear_probe(owner: Object) -> void:
	if _probe_owner != owner.get_instance_id():
		return
	_reset_probe()
	_probe_owner = 0

static func _reset_probe() -> void:
	if not _probe_ready:
		return
	RenderingServer.global_shader_parameter_set(&"nwn_material_local_probe_ready", false)
	RenderingServer.global_shader_parameter_set(&"nwn_material_local_probe", _empty_probe)
	RenderingServer.global_shader_parameter_set(&"nwn_material_diffuse_probe_ready", false)
	RenderingServer.global_shader_parameter_set(&"nwn_material_diffuse_probe", _empty_diffuse)
	_probe_ready = false
	_probe_texture = null
	_probe_origin = Vector3.ZERO

