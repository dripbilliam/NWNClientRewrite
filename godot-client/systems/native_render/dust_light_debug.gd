extends MeshInstance3D

const LIGHT_COLOR := Color(0.18, 0.88, 1.0)
const DUST_COLOR := Color(1.0, 0.68, 0.18)
const REJECTED_COLOR := Color(0.68, 0.31, 0.37, 0.65)
const LIGHT_MARKER_SIZE := Vector3(0.34, 0.34, 0.34)
const BOX_EDGES := [
	Vector2i(0, 1), Vector2i(1, 2), Vector2i(2, 3), Vector2i(3, 0),
	Vector2i(4, 5), Vector2i(5, 6), Vector2i(6, 7), Vector2i(7, 4),
	Vector2i(0, 4), Vector2i(1, 5), Vector2i(2, 6), Vector2i(3, 7),
]

var _read_sources: Callable
var _lines := ImmediateMesh.new()
var _material := StandardMaterial3D.new()
var _previous_sources: Array[Dictionary] = []

func configure(read_sources: Callable) -> void:
	_read_sources = read_sources

func _ready() -> void:
	# The simulation publishes world-space positions. Process after its update.
	top_level = true
	global_transform = Transform3D.IDENTITY
	process_priority = 96
	set_meta(&"native_nonblocking_effect", true)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.vertex_color_use_as_albedo = true
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_material.no_depth_test = true
	_material.disable_fog = true
	mesh = _lines

func _process(_delta: float) -> void:
	var sources: Array[Dictionary] = _read_sources.call() if _read_sources.is_valid() else []
	if sources == _previous_sources:
		return
	_previous_sources = sources.duplicate(true)
	_lines.clear_surfaces()
	var drawing := false
	for source in sources:
		var emits_dust: bool = source.get("emits_dust", false)
		var placement_rejected: bool = source.get("placement_rejected", false)
		if not emits_dust and not placement_rejected:
			continue
		var light: Vector3 = source.get("origin", Vector3.INF)
		if not light.is_finite():
			continue
		if not drawing:
			_lines.surface_begin(Mesh.PRIMITIVE_LINES, _material)
			drawing = true
		_box(AABB(light - LIGHT_MARKER_SIZE * 0.5, LIGHT_MARKER_SIZE), LIGHT_COLOR if emits_dust else REJECTED_COLOR)
		if not emits_dust:
			continue
		var bounds: AABB = source.get("dust_bounds", AABB())
		if bounds.is_finite() and bounds.has_volume():
			_box(bounds, DUST_COLOR)
		var dust: Vector3 = source.get("dust_origin", light)
		if dust.is_finite() and not light.is_equal_approx(dust):
			_line(light, dust, DUST_COLOR)
	if drawing:
		_lines.surface_end()

func retire() -> void:
	set_process(false)
	hide()
	_lines.clear_surfaces()
	_previous_sources.clear()
	_read_sources = Callable()

func _box(bounds: AABB, color: Color) -> void:
	var low := bounds.position
	var high := bounds.end
	var corners := PackedVector3Array([
		low, Vector3(high.x, low.y, low.z), Vector3(high.x, low.y, high.z),
		Vector3(low.x, low.y, high.z), Vector3(low.x, high.y, low.z),
		Vector3(high.x, high.y, low.z), high, Vector3(low.x, high.y, high.z),
	])
	for edge: Vector2i in BOX_EDGES:
		_line(corners[edge.x], corners[edge.y], color)

func _line(start: Vector3, end: Vector3, color: Color) -> void:
	_lines.surface_set_color(color)
	_lines.surface_add_vertex(start)
	_lines.surface_add_vertex(end)
