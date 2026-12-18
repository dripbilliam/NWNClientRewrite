extends RefCounted
## Static point-shadow inputs. Each bitmap owns a contiguous span of vertices.
const Geometry = preload("res://tools/custom-renderer/tile_geometry.gd")
const MAX_VERTICES := 1_000_000
const VERTEX_FLOATS := 12
const CASTER_BYTES := 48

var offsets := PackedInt32Array()
var bitmaps: Array[String] = []
var vertices := PackedFloat32Array()
var casters := PackedByteArray()

func build(models: Dictionary, instances: Dictionary) -> bool:
	if not bitmaps.is_empty():
		return false
	# Count expanded triangle corners before allocating any per-placement data.
	var counts := {}
	var vertex_count := 0
	var caster_count := 0
	for name in instances:
		var geometry: Geometry = models.get(name)
		if geometry == null:
			return false
		var copies: int = instances[name].size()
		if copies == 0:
			continue
		for surface: Dictionary in geometry.surfaces:
			if not surface.caster:
				continue
			var count: int = surface.count
			if count <= 0 or count % 3 != 0 or count > (MAX_VERTICES - vertex_count) / copies:
				return false
			var bitmap: String = surface.bitmap
			counts[bitmap] = counts.get(bitmap, 0) + count * copies
			vertex_count += count * copies
			caster_count += copies
	if vertex_count == 0:
		return false
	var groups := {}
	var start := 0
	for bitmap: String in counts:
		groups[bitmap] = bitmaps.size()
		bitmaps.append(bitmap)
		offsets.append(start)
		start += counts[bitmap]
	var cursors := offsets.duplicate()
	vertices.resize(vertex_count * VERTEX_FLOATS)
	casters.resize(caster_count * CASTER_BYTES)
	var row := 0
	for name in instances:
		var geometry: Geometry = models[name]
		var source := geometry.vertices
		for pose: Transform3D in instances[name]:
			for surface: Dictionary in geometry.surfaces:
				if not surface.caster:
					continue
				var group: int = groups[surface.bitmap]
				var first := cursors[group]
				var dst := first * VERTEX_FLOATS
				var low := Vector3.INF
				var high := -Vector3.INF
				for corner in range(surface.first, surface.first + surface.count):
					var src := geometry.indices[corner] * Geometry.STRIDE
					var local := Vector3(source[src], source[src + 1], source[src + 2])
					var world := pose * local
					low = low.min(world)
					high = high.max(world)
					vertices[dst] = local.x
					vertices[dst + 1] = local.y
					vertices[dst + 2] = local.z
					vertices[dst + 3] = surface.opacity
					vertices[dst + 4] = source[src + 6]
					vertices[dst + 5] = source[src + 7]
					vertices[dst + 6] = pose.basis.x.x
					vertices[dst + 7] = pose.basis.z.x
					vertices[dst + 8] = pose.origin.x
					vertices[dst + 9] = pose.origin.y
					vertices[dst + 10] = pose.origin.z
					vertices[dst + 11] = 0.0
					dst += VERTEX_FLOATS
				# std430: two padded vec4 bounds followed by one uvec4 draw range.
				for axis in 3:
					casters.encode_float(row + axis * 4, low[axis])
					casters.encode_float(row + 16 + axis * 4, high[axis])
				casters.encode_u32(row + 32, first)
				casters.encode_u32(row + 36, surface.count)
				casters.encode_u32(row + 40, group)
				casters.encode_u32(row + 44, 0)
				cursors[group] += surface.count
				row += CASTER_BYTES
	return row == casters.size()
