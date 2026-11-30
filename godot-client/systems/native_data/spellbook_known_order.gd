extends RefCounted

# Stock 0x14088c760 compares TLK name bytes only. Partitioning can move ties
# in longer lists, so adding an ID tie-breaker changes the stock row order.
const INSERTION_LIMIT := 32

static func sort(rows: Array, names: Dictionary) -> void:
	sort_segment(rows, names, 0, rows.size(), rows.size())

static func compare(a: Dictionary, b: Dictionary, names: Dictionary) -> int:
	var left: PackedByteArray = names[int(a.spellId)]
	var right: PackedByteArray = names[int(b.spellId)]
	for at in mini(left.size(), right.size()):
		var difference := int(left[at]) - int(right[at])
		if difference != 0 or left[at] == 0:
			return difference
	return left.size() - right.size()

static func swap_rows(rows: Array, a: int, b: int) -> void:
	var saved: Dictionary = rows[a]
	rows[a] = rows[b]
	rows[b] = saved

static func median_three(rows: Array, names: Dictionary, a: int, b: int, c: int) -> void:
	if compare(rows[b], rows[a], names) < 0:
		swap_rows(rows, a, b)
	if compare(rows[c], rows[b], names) < 0:
		swap_rows(rows, b, c)
		if compare(rows[b], rows[a], names) < 0:
			swap_rows(rows, a, b)

static func partition(rows: Array, names: Dictionary, first: int, end: int) -> Vector2i:
	var middle := first + ((end - first) >> 1)
	var last := end - 1
	if last - first > 40:
		var step := (end - first) >> 3
		median_three(rows, names, first, first + step, first + 2 * step)
		median_three(rows, names, middle - step, middle, middle + step)
		median_three(rows, names, last - 2 * step, last - step, last)
		median_three(rows, names, first + step, middle, last - step)
	else:
		median_three(rows, names, first, middle, last)
	var equal_first := middle
	var equal_end := middle + 1
	while first < equal_first and compare(rows[equal_first - 1], rows[equal_first], names) == 0:
		equal_first -= 1
	while equal_end < end and compare(rows[equal_end], rows[equal_first], names) == 0:
		equal_end += 1
	var right := equal_end
	var left := equal_first
	while true:
		while right < end:
			var order := compare(rows[right], rows[equal_first], names)
			if order < 0:
				break
			if order == 0:
				swap_rows(rows, equal_end, right)
				equal_end += 1
			right += 1
		while first < left:
			var order := compare(rows[left - 1], rows[equal_first], names)
			if order > 0:
				break
			left -= 1
			if order == 0:
				equal_first -= 1
				swap_rows(rows, left, equal_first)
		if left == first and right == end:
			return Vector2i(equal_first, equal_end)
		if left == first:
			if equal_end != right:
				swap_rows(rows, equal_first, equal_end)
			swap_rows(rows, equal_first, right)
			equal_end += 1
			equal_first += 1
			right += 1
		elif right == end:
			left -= 1
			equal_first -= 1
			equal_end -= 1
			swap_rows(rows, left, equal_first)
			swap_rows(rows, equal_first, equal_end)
		else:
			left -= 1
			swap_rows(rows, right, left)
			right += 1
	return Vector2i.ZERO

static func move_heap_hole(rows: Array, names: Dictionary, first: int, start: int, count: int, value: Dictionary) -> void:
	var hole := start
	var child := 2 * hole + 1
	while child < count:
		if child + 1 < count and compare(rows[first + child + 1], rows[first + child], names) >= 0:
			child += 1
		rows[first + hole] = rows[first + child]
		hole = child
		child = 2 * hole + 1
	while hole > start:
		var parent := (hole - 1) >> 1
		if compare(rows[first + parent], value, names) >= 0:
			break
		rows[first + hole] = rows[first + parent]
		hole = parent
	rows[first + hole] = value

static func sort_segment(rows: Array, names: Dictionary, first: int, end: int, divisions: int) -> void:
	while end - first > INSERTION_LIMIT:
		if divisions < 1:
			var count := end - first
			for hole in range((count >> 1) - 1, -1, -1):
				move_heap_hole(rows, names, first, hole, count, rows[first + hole])
			for bottom in range(count - 1, 0, -1):
				var value: Dictionary = rows[first + bottom]
				rows[first + bottom] = rows[first]
				move_heap_hole(rows, names, first, 0, bottom, value)
			return
		var equal := partition(rows, names, first, end)
		divisions = (divisions >> 1) + (divisions >> 2)
		if equal.x - first < end - equal.y:
			sort_segment(rows, names, first, equal.x, divisions)
			first = equal.y
		else:
			sort_segment(rows, names, equal.y, end, divisions)
			end = equal.x
	for at in range(first + 1, end):
		var value: Dictionary = rows[at]
		var hole := at
		while hole > first and compare(value, rows[hole - 1], names) < 0:
			rows[hole] = rows[hole - 1]
			hole -= 1
		rows[hole] = value
