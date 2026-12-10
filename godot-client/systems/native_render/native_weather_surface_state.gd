extends RefCounted

const AMOUNTS := &"native_weather_surface_amounts"
const COVER_VALID := &"native_weather_surface_cover_valid"
const COVER_DEPTH := &"native_weather_surface_cover_depth"
const COVER_MATRIX := &"native_weather_surface_cover_matrix"
const SKY := &"native_weather_surface_sky"
const RAIN := &"native_weather_rain_intensity"
const LOW_COST := &"native_weather_surface_low_cost"

static var registered := false
static var active_owner: WeakRef
static var amounts := Vector3.ZERO
static var cover_matrix := Projection()
static var sky_color := Vector3.ZERO
static var rain_intensity := 0.0
static var low_cost := false
static var cover_depth := RID()
static var cover_texture: Texture2DRD
static var dry_texture: ImageTexture

static func supports_renderer() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus" \
		and RenderingServer.get_rendering_device() != null

static func ensure() -> void:
	if registered:
		return
	preload("res://systems/native_render/native_snow_track_map.gd").ensure()
	var empty_depth := Image.create_empty(1, 1, false, Image.FORMAT_L8)
	empty_depth.fill(Color.BLACK)
	dry_texture = ImageTexture.create_from_image(empty_depth)
	RenderingServer.global_shader_parameter_add(AMOUNTS, RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	RenderingServer.global_shader_parameter_add(COVER_VALID, RenderingServer.GLOBAL_VAR_TYPE_BOOL, false)
	RenderingServer.global_shader_parameter_add(COVER_DEPTH, RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, dry_texture)
	RenderingServer.global_shader_parameter_add(COVER_MATRIX, RenderingServer.GLOBAL_VAR_TYPE_MAT4, Projection())
	RenderingServer.global_shader_parameter_add(SKY, RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	RenderingServer.global_shader_parameter_add(RAIN, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	RenderingServer.global_shader_parameter_add(LOW_COST, RenderingServer.GLOBAL_VAR_TYPE_BOOL, false)
	registered = true

static func owns(owner: Object) -> bool:
	return is_instance_valid(owner) and active_owner != null and active_owner.get_ref() == owner

static func claim(owner: Object) -> void:
	if not is_instance_valid(owner) or owns(owner):
		return
	ensure()
	_clear_cover()
	active_owner = weakref(owner)

static func reset(owner: Object) -> void:
	if owns(owner):
		_clear_cover()
		active_owner = null

static func publish(owner: Object, wetness: float, snow: float, depth: RID, matrix: Projection,
		sky: Vector3 = Vector3.ZERO, rain: float = 0.0, inexpensive: bool = false, puddle_fill: float = -1.0) -> void:
	if not owns(owner):
		return
	var pool := wetness if puddle_fill < 0.0 else puddle_fill
	var next := Vector3(wetness, snow, pool).clamp(Vector3.ZERO, Vector3.ONE).snapped(Vector3.ONE / 255.0)
	if not next.is_finite() or next == Vector3.ZERO or not depth.is_valid():
		_clear_cover()
		return
	var next_rain := snappedf(clampf(rain, 0.0, 1.0), 1.0 / 255.0) if is_finite(rain) and not inexpensive else 0.0
	_set_presentation(next_rain, inexpensive)
	if cover_matrix != matrix:
		cover_matrix = matrix
		RenderingServer.global_shader_parameter_set(COVER_MATRIX, matrix)
	if cover_depth != depth:
		# The compositor owns this RD texture. The wrapper only borrows its RID.
		var next_texture := Texture2DRD.new()
		next_texture.texture_rd_rid = depth
		RenderingServer.global_shader_parameter_set(COVER_DEPTH, next_texture)
		cover_texture = next_texture
		cover_depth = depth
		RenderingServer.global_shader_parameter_set(COVER_VALID, true)
	var next_sky := sky.clamp(Vector3.ZERO, Vector3.ONE * 4.0).snapped(Vector3.ONE / 255.0) if sky.is_finite() else Vector3.ZERO
	if next_sky != sky_color:
		sky_color = next_sky
		RenderingServer.global_shader_parameter_set(SKY, sky_color)
	if amounts != next:
		amounts = next
		RenderingServer.global_shader_parameter_set(AMOUNTS, amounts)

static func _set_presentation(rain: float, inexpensive: bool) -> void:
	if rain_intensity != rain:
		rain_intensity = rain
		RenderingServer.global_shader_parameter_set(RAIN, rain_intensity)
	if low_cost != inexpensive:
		low_cost = inexpensive
		RenderingServer.global_shader_parameter_set(LOW_COST, low_cost)

static func _clear_cover() -> void:
	_set_presentation(0.0, false)
	if sky_color != Vector3.ZERO:
		sky_color = Vector3.ZERO
		RenderingServer.global_shader_parameter_set(SKY, sky_color)
	if cover_depth.is_valid():
		RenderingServer.global_shader_parameter_set(COVER_VALID, false)
		RenderingServer.global_shader_parameter_set(COVER_DEPTH, dry_texture)
		cover_texture = null
		cover_depth = RID()
	if amounts != Vector3.ZERO:
		amounts = Vector3.ZERO
		RenderingServer.global_shader_parameter_set(AMOUNTS, amounts)
