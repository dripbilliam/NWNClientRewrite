extends RefCounted
## One retained impression field for an active snowy area; contacts own no scene nodes.

const BOUNDS := &"native_snow_track_bounds"
const CLOCK := &"native_snow_track_clock"
const TRACK_TEXTURE := &"native_snow_track_texture"
const SIZE := 512
const TEXELS_PER_METRE := 24.0
const ORIGIN_STEP := 128
const RETAINED_STAMPS := 192
const STAMP_LIFETIME := 55.0
const FLUSH_INTERVAL := 0.125
const ROTATIONS := 16
const MAX_BRUSHES := 96

static var _registered := false
static var _owner: WeakRef
static var _empty_texture: ImageTexture
static var _brushes: Dictionary

var _snow_active := false
var _closed := false
var _dirty := false
var _bounds_dirty := false
var _clock := 0.0
var _flush_wait := 0.0
var _origin_cell := Vector2i.ZERO
var _height_origin := 0.0
var _image: Image
var _texture: ImageTexture
var _stamps: Array[Dictionary] = []

static func ensure() -> void:
	if _registered:
		return
	var blank := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	blank.fill(Color(0.0, 0.0, 0.0, 0.0))
	_empty_texture = ImageTexture.create_from_image(blank)
	RenderingServer.global_shader_parameter_add(BOUNDS, RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)
	RenderingServer.global_shader_parameter_add(CLOCK, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	RenderingServer.global_shader_parameter_add(TRACK_TEXTURE, RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _empty_texture)
	_registered = true

func update(delta: float, focus: Vector3, snow: float, wetness: float = 0.0) -> void:
	if _closed:
		return
	if not (snow >= 0.04) or not focus.is_finite():
		if _snow_active:
			_release()
		return
	var focus_cell := Vector2i((Vector2(focus.x, focus.z) * TEXELS_PER_METRE).floor())
	if not _snow_active:
		ensure()
		_snow_active = true
		_height_origin = snappedf(focus.y, 8.0)
		_origin_cell = _aligned_origin(focus_cell)
		# A retired world's late cleanup must not unbind a newer owner's texture.
		if _owner != null and _owner.get_ref() != self:
			_unpublish()
		_owner = weakref(self)
	if not _owns_texture():
		return
	if _image == null:
		_origin_cell = _aligned_origin(focus_cell)
		_clock = 0.0
		return
	var frame_delta := clampf(delta, 0.0, 0.25)
	_clock += frame_delta * (1.0 + 2.0 * clampf(wetness, 0.0, 1.0))
	_flush_wait -= frame_delta
	var local := focus_cell - _origin_cell
	var near_edge := local.x < ORIGIN_STEP or local.y < ORIGIN_STEP \
		or local.x >= SIZE - ORIGIN_STEP or local.y >= SIZE - ORIGIN_STEP
	if near_edge:
		_origin_cell = _aligned_origin(focus_cell)
		_bounds_dirty = true
	if _clock >= 256.0:
		_clock -= 128.0
		for contact in _stamps:
			contact.time -= 128.0
		_rebuild()
	elif near_edge:
		_rebuild()
	if _stamps.is_empty() or _clock - float(_stamps.back().time) >= STAMP_LIFETIME:
		_unpublish()
		_clear_field()
		return
	if _flush_wait <= 0.0:
		_publish()
		_flush_wait = FLUSH_INTERVAL

func stamp(position: Vector3, direction: Vector2, size: Vector2, kind: StringName = &"sole",
		outline: PackedVector2Array = PackedVector2Array(), outlines: Array[PackedVector2Array] = []) -> void:
	if not _snow_active or not _owns_texture() or not position.is_finite() \
		or not direction.is_finite() or not size.is_finite() or size.x <= 0.0 or size.y <= 0.0:
		return
	var cell := Vector2i((Vector2(position.x, position.z) * TEXELS_PER_METRE).floor())
	var relative_height := position.y - _height_origin
	if not Rect2i(_origin_cell, Vector2i(SIZE, SIZE)).has_point(cell) or absf(relative_height) > 128.0:
		return
	var brush := _brush(direction, size, kind, outline, outlines)
	if _image == null:
		_allocate_field()
	if _stamps.size() == RETAINED_STAMPS:
		_stamps.pop_front()
	var contact := {"cell": cell, "height": relative_height, "time": _clock, "brush": brush}
	_stamps.append(contact)
	_paint(contact)

func close() -> void:
	_release()
	_closed = true

func _allocate_field() -> void:
	_image = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBAH)
	_dirty = true
	_bounds_dirty = true

func _owns_texture() -> bool:
	return _owner != null and _owner.get_ref() == self

func _release() -> void:
	if _owns_texture():
		_unpublish()
		_owner = null
	_clear_field()
	_snow_active = false
	_clock = 0.0
	_flush_wait = 0.0

func _clear_field() -> void:
	_image = null
	_texture = null
	_stamps.clear()
	_dirty = false
	_bounds_dirty = false

static func _unpublish() -> void:
	RenderingServer.global_shader_parameter_set(BOUNDS, Vector4.ZERO)
	RenderingServer.global_shader_parameter_set(TRACK_TEXTURE, _empty_texture)

func _publish() -> void:
	if _dirty:
		# ImageTexture uploads may be queued while the next contacts paint _image.
		var snapshot := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBAH, _image.get_data())
		if _texture == null:
			_texture = ImageTexture.create_from_image(snapshot)
			RenderingServer.global_shader_parameter_set(TRACK_TEXTURE, _texture)
		else:
			_texture.update(snapshot)
		_dirty = false
	if _bounds_dirty:
		var origin := Vector2(_origin_cell) / TEXELS_PER_METRE
		RenderingServer.global_shader_parameter_set(BOUNDS, Vector4(origin.x, origin.y, _height_origin, TEXELS_PER_METRE / SIZE))
		_bounds_dirty = false
	RenderingServer.global_shader_parameter_set(CLOCK, _clock)

func _rebuild() -> void:
	_image.fill(Color(0.0, 0.0, 0.0, 0.0))
	while not _stamps.is_empty() and _clock - float(_stamps.front().time) >= STAMP_LIFETIME:
		_stamps.pop_front()
	for contact in _stamps:
		_paint(contact)
	_dirty = true

func _paint(contact: Dictionary) -> void:
	var center: Vector2i = contact.cell - _origin_cell
	var brush: PackedVector3Array = contact.brush
	var height: float = contact.height
	var born: float = contact.time
	for mark in brush:
		var pixel := center + Vector2i(int(mark.x), int(mark.y))
		if pixel.x < 0 or pixel.x >= SIZE or pixel.y < 0 or pixel.y >= SIZE:
			continue
		# Weighted alpha, height and timestamp allow one bilinear lookup.
		_image.set_pixelv(pixel, Color(mark.z, mark.z * height, mark.z * born, 0.0))
	_dirty = true

static func _aligned_origin(focus: Vector2i) -> Vector2i:
	return Vector2i((Vector2(focus) / ORIGIN_STEP).round()) * ORIGIN_STEP - Vector2i(SIZE / 2, SIZE / 2)

static func _brush(direction: Vector2, size: Vector2, kind: StringName,
		outline: PackedVector2Array = PackedVector2Array(), outlines: Array[PackedVector2Array] = []) -> PackedVector3Array:
	var step := TAU / ROTATIONS
	var heading := posmod(roundi(direction.angle() / step), ROTATIONS)
	if not outlines.is_empty():
		var measured := _compound_outline_brush(outlines, heading, step)
		if not measured.is_empty():
			return measured
	if outline.size() >= 3 and outline.size() <= 24:
		var measured := _outline_brush(outline, heading, step)
		if not measured.is_empty():
			return measured
	var length := clampi(roundi(size.x * TEXELS_PER_METRE), 2, 60)
	var width := clampi(roundi(size.y * TEXELS_PER_METRE), 2, 30)
	var form := 1 if kind == &"pad" else 2 if kind == &"hoof" else 0
	var key := Vector4i(heading, length, width, form)
	if _brushes.has(key):
		return _brushes[key]
	var heading_axis := Vector2.from_angle(heading * step)
	var across_axis := heading_axis.orthogonal()
	var half_size := Vector2(length, width) * 0.5
	var radius := ceili(half_size.length() + 1.0)
	var edge := maxf(half_size.y, 1.0)
	var marks := PackedVector3Array()
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var offset := Vector2(x, y)
			var local := Vector2(offset.dot(heading_axis), offset.dot(across_axis)) / half_size
			var amount := _foot_profile(local, edge, form)
			if amount > 0.02:
				marks.append(Vector3(x, y, amount))
	_store_brush(key, marks)
	return marks

static func _compound_outline_brush(outlines: Array[PackedVector2Array], heading: int,
		rotation_step: float) -> PackedVector3Array:
	var key := [heading, outlines]
	if _brushes.has(key):
		return _brushes[key]
	var coverage: Dictionary[Vector2i, float] = {}
	for outline in outlines:
		if outline.size() < 3 or outline.size() > 24:
			continue
		for mark in _outline_brush(outline, heading, rotation_step, false):
			var pixel := Vector2i(int(mark.x), int(mark.y))
			var previous: float = coverage.get(pixel, 0.0)
			if mark.z > previous:
				coverage[pixel] = mark.z
	if coverage.is_empty():
		return PackedVector3Array()
	var marks := PackedVector3Array()
	marks.resize(coverage.size())
	var index := 0
	for pixel: Vector2i in coverage:
		marks[index] = Vector3(pixel.x, pixel.y, coverage[pixel])
		index += 1
	# Cache the entire contact once, without spending entries on its individual parts.
	var cached_outlines: Array[PackedVector2Array] = []
	for outline in outlines:
		cached_outlines.append(outline.duplicate())
	_store_brush([heading, cached_outlines], marks)
	return marks

## Simple ordered silhouette vertices are in metres along and across the contact direction.
static func _outline_brush(outline: PackedVector2Array, heading: int, rotation_step: float,
		cache_result: bool = true) -> PackedVector3Array:
	var pixels := PackedVector2Array()
	var authored := PackedVector2Array()
	var radius := 0.0
	# Quarter-texel quantization reuses model shapes across small pose changes.
	for vertex in outline:
		if not vertex.is_finite() or vertex.length_squared() > 6.25:
			return PackedVector3Array()
		var pixel := (vertex * (TEXELS_PER_METRE * 4.0)).round() * 0.25
		if pixels.is_empty() or pixel != pixels[-1]:
			pixels.append(pixel)
			authored.append(vertex)
			radius = maxf(radius, pixel.length())
	if pixels.size() < 3:
		return PackedVector3Array()
	if pixels[0] == pixels[-1]:
		pixels.remove_at(pixels.size() - 1)
		authored.remove_at(authored.size() - 1)
	if pixels.size() < 3:
		return PackedVector3Array()
	# Classify the source outline so quantization cannot divert an originally
	# convex boot off the existing raster. Cache the selected raster with it.
	var concave := _outline_is_concave(authored)
	var key := [heading, pixels, concave]
	if _brushes.has(key):
		return _brushes[key]
	var signed_area := 0.0
	for i in pixels.size():
		signed_area += pixels[i].cross(pixels[(i + 1) % pixels.size()])
	if absf(signed_area) < 1.0:
		return PackedVector3Array()
	var heading_axis := Vector2.from_angle(heading * rotation_step)
	# A measured outline stores positive lateral distance to the foot's right.
	var across_axis := -heading_axis.orthogonal()
	var extent := ceili(radius + 0.5)
	if concave:
		var contour := pixels
		if signed_area < 0.0:
			contour = pixels.duplicate()
			contour.reverse()
		var concave_marks := _concave_outline_marks(contour, heading_axis, across_axis, extent)
		if cache_result:
			_store_brush(key, concave_marks)
		return concave_marks
	var edges := PackedVector3Array()
	for i in pixels.size():
		var edge := pixels[(i + 1) % pixels.size()] - pixels[i]
		var inward := -edge.orthogonal().normalized() * signf(signed_area)
		edges.append(Vector3(inward.x, inward.y, -inward.dot(pixels[i])))
	var marks := PackedVector3Array()
	for y in range(-extent, extent + 1):
		for x in range(-extent, extent + 1):
			var offset := Vector2(x, y)
			var local := Vector3(offset.dot(heading_axis), offset.dot(across_axis), 1.0)
			var inside_distance := 1.0
			for edge in edges:
				inside_distance = minf(inside_distance, edge.dot(local))
				if inside_distance <= -0.5:
					break
			if inside_distance > -0.5:
				marks.append(Vector3(x, y, minf(inside_distance + 0.5, 1.0)))
	if cache_result:
		_store_brush(key, marks)
	return marks

static func _outline_is_concave(outline: PackedVector2Array) -> bool:
	var turn := 0.0
	for i in outline.size():
		var first := outline[(i + 1) % outline.size()] - outline[i]
		var second := outline[(i + 2) % outline.size()] - outline[(i + 1) % outline.size()]
		var cross := first.cross(second)
		if absf(cross) <= 0.00000001:
			continue
		if turn * cross < 0.0:
			return true
		turn = cross
	return false

static func _concave_outline_marks(pixels: PackedVector2Array, heading: Vector2, across: Vector2,
		extent: int) -> PackedVector3Array:
	var edges := PackedVector2Array()
	var inverse_lengths := PackedFloat32Array()
	var slopes := PackedFloat32Array()
	for i in pixels.size():
		var edge := pixels[(i + 1) % pixels.size()] - pixels[i]
		edges.append(edge)
		inverse_lengths.append(1.0 / edge.length_squared())
		slopes.append(edge.x / edge.y if edge.y != 0.0 else 0.0)
	var marks := PackedVector3Array()
	for y in range(-extent, extent + 1):
		for x in range(-extent, extent + 1):
			var offset := Vector2(x, y)
			var local := Vector2(offset.dot(heading), offset.dot(across))
			var inside := false
			var nearest_squared := 1.0
			for i in edges.size():
				var relative := local - pixels[i]
				var edge := edges[i]
				var t := clampf(relative.dot(edge) * inverse_lengths[i], 0.0, 1.0)
				nearest_squared = minf(nearest_squared, (relative - edge * t).length_squared())
				# The half-open vertical test counts a shared vertex only once.
				if (relative.y >= 0.0) != (relative.y >= edge.y) and relative.x < relative.y * slopes[i]:
					inside = not inside
			var distance := sqrt(nearest_squared)
			var amount := 0.5 + (distance if inside else -distance)
			if amount > 0.0:
				marks.append(Vector3(x, y, minf(amount, 1.0)))
	return marks

static func _store_brush(key: Variant, marks: PackedVector3Array) -> void:
	if _brushes.size() >= MAX_BRUSHES:
		_brushes.clear()
	_brushes[key] = marks

static func _foot_profile(local: Vector2, edge: float, form: int) -> float:
	if form == 1:
		return _oval(local, Vector2.ZERO, Vector2(1.0, 0.90), edge)
	if form == 2:
		var left := _oval(local, Vector2(0.0, -0.44), Vector2(0.93, 0.46), edge)
		var right := _oval(local, Vector2(0.0, 0.44), Vector2(0.93, 0.46), edge)
		return maxf(left, right)
	var toes := _oval(local, Vector2(0.32, 0.0), Vector2(0.70, 0.94), edge)
	var heel := _oval(local, Vector2(-0.50, 0.0), Vector2(0.52, 0.71), edge)
	return maxf(toes, heel)

static func _oval(local: Vector2, center: Vector2, radii: Vector2, edge: float) -> float:
	return clampf(0.5 + (1.0 - ((local - center) / radii).length()) * edge, 0.0, 1.0)
