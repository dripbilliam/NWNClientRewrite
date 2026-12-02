extends RefCounted

# Stock CNWArea::NoNonWalkPolysDetailed (140297c50) and its door lane
# (140298700), adapted from the existing Godot-only port. The caller owns the
# resident polygon data and supplies candidates in engine publication order.
const Surface = preload("tile_surface.gd")

static func intersect_area_segments(start: Array, end: Array, edge_start: Array, edge_end: Array) -> Variant:
	var x1 := Surface.f(float(start[0]))
	var y1 := Surface.f(float(start[1]))
	var x2 := Surface.f(float(end[0]))
	var y2 := Surface.f(float(end[1]))
	var x3 := Surface.f(float(edge_start[0]))
	var y3 := Surface.f(float(edge_start[1]))
	var x4 := Surface.f(float(edge_end[0]))
	var y4 := Surface.f(float(edge_end[1]))
	var x := 0.0
	var y := 0.0
	if x1 == x2:
		if x3 == x4: return null
		x = x1
		var slope := Surface.f(Surface.f(y4 - y3) / Surface.f(x4 - x3))
		y = Surface.f(Surface.f(y3 - Surface.f(slope * x3)) + Surface.f(slope * x1))
		if not _between(y,y3,y4) or not _between(x,x3,x4) or not _between(y,y1,y2): return null
	else:
		var slope := Surface.f(Surface.f(y2 - y1) / Surface.f(x2 - x1))
		if x3 == x4:
			x = x3
			y = Surface.f(Surface.f(y1 - Surface.f(slope * x1)) + Surface.f(slope * x3))
			if not _between(y,y1,y2) or not _between(x,x1,x2) or not _between(y,y3,y4): return null
		else:
			var edge_slope := Surface.f(Surface.f(y4 - y3) / Surface.f(x4 - x3))
			var difference := Surface.f(slope - edge_slope)
			if difference == 0.0: return null
			var constant := Surface.f(y3 - Surface.f(edge_slope * x3))
			x = Surface.f(Surface.f(constant - Surface.f(y1 - Surface.f(slope * x1))) * Surface.f(1.0 / difference))
			y = Surface.f(Surface.f(x * edge_slope) + constant)
			if not _between(x,x3,x4) or not _between(x,x1,x2): return null
	return [x,y]

static func _between(value: float, first: float, last: float) -> bool:
	return value >= minf(first,last) and value <= maxf(first,last)

static func _overlaps(minimum: Vector3, maximum: Vector3, low: Vector3, high: Vector3) -> bool:
	return minimum.x <= high.x and low.x <= maximum.x and minimum.y <= high.y and low.y <= maximum.y and minimum.z <= high.z and low.z <= maximum.z

static func _point_inside_edge(a: Vector3, b: Vector3, x: float, y: float) -> bool:
	return Surface.f(Surface.f(Surface.f(b.x - a.x) * Surface.f(y - a.y)) + Surface.f(Surface.f(x - a.x) * Surface.f(a.y - b.y))) >= 0.0

static func _triangle_blocks(triangle: Dictionary, entry: Vector2, ux: float, uy: float, radius: float, reach: float, rectangle: Array) -> bool:
	var a: Vector3 = triangle.a
	var b: Vector3 = triangle.b
	var c: Vector3 = triangle.c
	var vertices := [a,b,c]
	var offsets: Array[Vector2] = []
	var masks := [0,0,0,0]
	var middle := 0
	for index in 3:
		var p: Vector3 = vertices[index]
		var offset := Vector2(Surface.f(p.x - entry.x),Surface.f(p.y - entry.y))
		offsets.append(offset)
		var distance := Surface.f(Surface.f(offset.x * -uy) + Surface.f(offset.y * ux))
		if distance > radius: masks[0] |= 1 << index
		elif distance < -radius: masks[2] |= 1 << index
		else: middle |= 1 << index
	if masks[0] == 7 or masks[2] == 7: return false
	for index in 3:
		var offset := offsets[index]
		var forward := Surface.f(Surface.f(uy * offset.y) + Surface.f(ux * offset.x))
		if forward > reach: masks[1] |= 1 << index
		elif forward < 0.0: masks[3] |= 1 << index
		elif middle & (1 << index): return true
	if masks[1] == 7 or masks[3] == 7: return false
	for index in 3:
		var next := (index + 1) % 3
		var bits := (1 << index) ^ (1 << next)
		for edge in 4:
			if not masks[edge] & bits: continue
			var from: Vector3 = vertices[index]
			var to: Vector3 = vertices[next]
			if intersect_area_segments([from.x,from.y],[to.x,to.y],rectangle[edge],rectangle[(edge + 1) & 3]) != null: return true
	var x := float(rectangle[0][0])
	var y := float(rectangle[0][1])
	return _point_inside_edge(a,b,x,y) and _point_inside_edge(b,c,x,y) and _point_inside_edge(c,a,x,y)

static func no_non_walk_polys(entry: Vector2, exit: Vector2, low: float, high: float, radius: float, candidates: Callable) -> int:
	low = Surface.f(low)
	high = Surface.f(high)
	radius = Surface.f(radius)
	if not entry.is_finite() or not exit.is_finite() or not is_finite(low) or not is_finite(high) or not is_finite(radius) or radius < 0.0: return -1
	if entry == exit or low > high: return 1
	if radius > Surface.f(0.1) and radius <= Surface.f(0.65): radius = Surface.f(0.1)
	var dx := Surface.f(exit.x - entry.x)
	var dy := Surface.f(exit.y - entry.y)
	var length := Surface.f(sqrt(Surface.f(Surface.f(dx * dx) + Surface.f(dy * dy))))
	if not is_finite(length) or length == 0.0: return -1
	var ux := Surface.f(dx / length)
	var uy := Surface.f(dy / length)
	var sx := Surface.f(ux * radius)
	var sy := Surface.f(uy * radius)
	var reach := Surface.f(length + radius)
	var rectangle := [
		[Surface.f(entry.x - sy),Surface.f(sx + entry.y)],
		[Surface.f(Surface.f(exit.x - sy) + sx),Surface.f(Surface.f(sx + exit.y) + sy)],
		[Surface.f(Surface.f(sy + exit.x) + sx),Surface.f(Surface.f(exit.y - sx) + sy)],
		[Surface.f(sy + entry.x),Surface.f(entry.y - sx)]
	]
	var quadrant := int(entry.y <= exit.y)
	if exit.x < entry.x: quadrant = 3 if exit.y < entry.y else 2
	var placeable_min := Vector3(rectangle[(quadrant - 1) & 3][0],rectangle[(quadrant - 2) & 3][1],low)
	var placeable_max := Vector3(rectangle[(quadrant + 1) & 3][0],rectangle[quadrant][1],high)
	var door_min := Vector3(Surface.f(minf(entry.x,exit.x) - radius),Surface.f(minf(entry.y,exit.y) - radius),low)
	var door_max := Vector3(Surface.f(maxf(entry.x,exit.x) + radius),Surface.f(maxf(entry.y,exit.y) + radius),high)
	var selected: Dictionary = candidates.call(placeable_min.min(door_min),placeable_max.max(door_max))
	if not selected.ready: return -1
	for shape: Dictionary in selected.placeables:
		if not _overlaps(shape.min,shape.max,placeable_min,placeable_max): continue
		for triangle: Dictionary in shape.triangles:
			var a: Vector3 = triangle.a
			var b: Vector3 = triangle.b
			var c: Vector3 = triangle.c
			if _overlaps(a.min(b).min(c),a.max(b).max(c),placeable_min,placeable_max) and _triangle_blocks(triangle,entry,ux,uy,radius,reach,rectangle): return 0
	for door: Dictionary in selected.doors:
		if not _overlaps(door.min,door.max,door_min,door_max): continue
		var result: int = door.clear.call(entry,exit,low,high,radius)
		if result != 1: return result
	return 1
