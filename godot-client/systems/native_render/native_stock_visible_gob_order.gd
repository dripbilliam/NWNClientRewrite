extends RefCounted

const Bsp = preload("res://systems/native_render/visibility/bsp_collector.gd")
const Sphere = preload("res://systems/native_data/native_model_lod_sphere.gd")

static func _group(flags: int) -> int:
	return (0 if flags & 4 else 4) | ((flags & 1) << 1) | ((flags & 8) >> 3)

static func _outside(center: Vector3, radius: float, plane: Array) -> bool:
	var signed := Sphere.f32(Sphere.f32(Sphere.f32(Sphere.f32(center.x * plane[0]) + plane[3]) + Sphere.f32(center.y * plane[1])) + Sphere.f32(center.z * plane[2]))
	return Sphere.f32(signed - radius) > 0.0

static func _distance(camera: Vector3, center: Vector3) -> float:
	var delta := camera - center
	return Sphere.f32(Sphere.f32(Sphere.f32(delta.y * delta.y) + Sphere.f32(delta.x * delta.x)) + Sphere.f32(delta.z * delta.z))

# Rows arrive in Scene registration order. The caller owns exact retained Gob
# bounds/pose; these are independent from controller-adjusted Part transforms.
static func collect(bsp: Bsp, visits: Dictionary, planes: Array, eye: Vector3, registered: Array) -> Dictionary:
	var nodes: Array = visits.get("node_indices", [])
	var subsets: Array = visits.get("callback_plane_indices", [])
	if bsp == null or not visits.get("available", false) or nodes.size() != subsets.size() or not eye.is_finite():
		return {}
	var tested := {}
	for i in nodes.size():
		if not nodes[i] is int or tested.has(nodes[i]) or not subsets[i] is Array:
			return {}
		tested[nodes[i]] = subsets[i]
	if not planes.all(func(plane): return Bsp.point(plane, 4)):
		return {}
	var identities := {}
	var visible: Array[Dictionary] = []
	for value in registered:
		if not value is Dictionary:
			return {}
		var row: Dictionary = value
		if not row.get("id") is int or row.id == 0 or identities.has(row.id) or not row.get("flags") is int or row.flags < 0 or row.flags > 255:
			return {}
		identities[row.id] = true
		for key in ["model_radius", "retained_radius"]:
			if not row.get(key) is float or not is_finite(row[key]) or row[key] < 0.0:
				return {}
		for key in ["raw_origin", "adjusted_origin", "retained_center"]:
			if not row.get(key) is Vector3 or not row[key].is_finite():
				return {}
		for key in ["raw_rotation", "adjusted_rotation"]:
			if not row.get(key) is Quaternion or not row[key].is_finite():
				return {}
		var origin: Vector3 = row.raw_origin
		var node := bsp.fit_sphere([origin.x, origin.y, origin.z], row.model_radius)
		if node < 0:
			return {}
		if not tested.has(node):
			continue
		var adjusted: Vector3 = row.adjusted_origin + Sphere.rotate(row.adjusted_rotation, row.retained_center)
		var culled := false
		for index in tested[node]:
			if not index is int or index < 0 or index >= planes.size():
				return {}
			if _outside(adjusted, row.retained_radius, planes[index]):
				culled = true
				break
		if culled:
			continue
		var raw_center: Vector3 = origin + Sphere.rotate(row.raw_rotation, row.retained_center)
		var distance := _distance(eye, raw_center)
		if not is_finite(distance):
			return {}
		visible.append({"id":row.id,"group":_group(row.flags),"distance":distance,"ordinal":visible.size()})
	if visible.size() > 32:
		_stock_sort(visible, 0, visible.size(), visible.size())
	else:
		# The original insertion branch keeps equal keys in registration order.
		visible.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a.group != b.group:
				return a.group < b.group
			if a.distance != b.distance:
				return a.distance > b.distance
			return a.ordinal < b.ordinal)
	return {"available":true,"ids":visible.map(func(row): return row.id)}

static func _before(a: Dictionary, b: Dictionary) -> bool:
	if a.group != b.group:
		return a.group < b.group
	return a.distance > b.distance

static func _swap(rows: Array[Dictionary], a: int, b: int) -> void:
	var value := rows[a]
	rows[a] = rows[b]
	rows[b] = value

static func _median_three(rows: Array[Dictionary], first: int, middle: int, last: int) -> void:
	if _before(rows[middle], rows[first]):
		_swap(rows, middle, first)
	if _before(rows[last], rows[middle]):
		_swap(rows, last, middle)
		if _before(rows[middle], rows[first]):
			_swap(rows, middle, first)

static func _partition(rows: Array[Dictionary], first: int, last: int) -> Vector2i:
	var count := last - first
	var middle := first + (count >> 1)
	if count > 41:
		var step := count >> 3
		_median_three(rows, first, first + step, first + 2 * step)
		_median_three(rows, middle - step, middle, middle + step)
		_median_three(rows, last - 1 - 2 * step, last - 1 - step, last - 1)
		_median_three(rows, first + step, middle, last - 1 - step)
	else:
		_median_three(rows, first, middle, last - 1)

	# These boundaries enclose the equal-key block. The stock swaps inside
	# and around that block matter to the subsequent Part traversal.
	var low := middle
	var high := middle + 1
	while first < low and not _before(rows[low - 1], rows[low]) and not _before(rows[low], rows[low - 1]):
		low -= 1
	while high < last and not _before(rows[high], rows[low]) and not _before(rows[low], rows[high]):
		high += 1
	var right := high
	var left := low
	while true:
		while right < last:
			if not _before(rows[low], rows[right]):
				if _before(rows[right], rows[low]):
					break
				if high != right:
					_swap(rows, high, right)
				high += 1
			right += 1
		while first < left:
			if not _before(rows[left - 1], rows[low]):
				if _before(rows[low], rows[left - 1]):
					break
				low -= 1
				if low != left - 1:
					_swap(rows, low, left - 1)
			left -= 1
		if left == first and right == last:
			return Vector2i(low, high)
		if left == first:
			if high != right:
				_swap(rows, low, high)
			high += 1
			_swap(rows, low, right)
			low += 1
			right += 1
		elif right == last:
			left -= 1
			low -= 1
			if left != low:
				_swap(rows, left, low)
			high -= 1
			_swap(rows, low, high)
		else:
			left -= 1
			_swap(rows, right, left)
			right += 1
	return Vector2i(low, high)

static func _insert(rows: Array[Dictionary], first: int, last: int) -> void:
	for next in range(first + 1, last):
		var value := rows[next]
		var hole := next
		while hole > first and _before(value, rows[hole - 1]):
			rows[hole] = rows[hole - 1]
			hole -= 1
		rows[hole] = value

static func _heap_hole(rows: Array[Dictionary], first: int, top: int, count: int, value: Dictionary) -> void:
	var index := top
	var last_parent := (count - 1) >> 1
	while index < last_parent:
		var child := index * 2 + 2
		if _before(rows[first + child], rows[first + child - 1]):
			child -= 1
		rows[first + index] = rows[first + child]
		index = child
	if index == last_parent and count % 2 == 0:
		rows[first + index] = rows[first + count - 1]
		index = count - 1
	while top < index:
		var parent := (index - 1) >> 1
		if not _before(rows[first + parent], value):
			break
		rows[first + index] = rows[first + parent]
		index = parent
	rows[first + index] = value

static func _heap_sort(rows: Array[Dictionary], first: int, last: int) -> void:
	var count := last - first
	for parent in range((count >> 1) - 1, -1, -1):
		_heap_hole(rows, first, parent, count, rows[first + parent])
	for tail in range(count - 1, 0, -1):
		var value := rows[first + tail]
		rows[first + tail] = rows[first]
		_heap_hole(rows, first, 0, tail, value)

# Stock Sort_unchecked 0x1400c0290. Recurse into the smaller partition
# (the right side on a length tie), then iterate the other side.
static func _stock_sort(rows: Array[Dictionary], first: int, last: int, budget: int) -> void:
	while last - first > 32:
		if budget < 1:
			_heap_sort(rows, first, last)
			return
		var equal := _partition(rows, first, last)
		budget = (budget >> 1) + (budget >> 2)
		if equal.x - first < last - equal.y:
			_stock_sort(rows, first, equal.x, budget)
			first = equal.y
		else:
			_stock_sort(rows, equal.y, last, budget)
			last = equal.x
	_insert(rows, first, last)
