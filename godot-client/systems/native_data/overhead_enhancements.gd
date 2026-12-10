extends RefCounted

const DEFAULTS := {"portraits": true, "titles": true, "fade": true, "overlap": 0, "speech_stack": 1, "click_to_tell": false, "floating_style": 0}

static func clean(value: Dictionary) -> Dictionary:
	if value.get("enabled", false) != true:
		return {}
	var result := DEFAULTS.duplicate()
	for key in ["portraits", "titles", "fade", "click_to_tell"]:
		if value.get(key) is bool:
			result[key] = value[key]
	for row in [["overlap", 0, 2], ["speech_stack", 1, 3], ["floating_style", 0, 2]]:
		var key: String = row[0]
		if value.get(key) is int:
			result[key] = clampi(int(value[key]), int(row[1]), int(row[2]))
	return result

static func alpha(age: float, remaining: float) -> float:
	var reveal := clampf(age / 0.16, 0.0, 1.0)
	var retire := clampf(remaining / 0.25, 0.0, 1.0)
	return minf(reveal, retire)

static func floating_style(label: RichTextLabel, style: int) -> void:
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 7 if style == 1 else (1 if style == 2 else 4))
	label.pivot_offset = Vector2(250, 0) if style != 0 else Vector2.ZERO
	label.scale = Vector2.ONE * (1.15 if style == 1 else (0.9 if style == 2 else 1.0))

static func declutter(positions: PackedFloat32Array, priority: PackedInt32Array, viewport: Rect2) -> PackedByteArray:
	var count := priority.size()
	var visible := PackedByteArray()
	visible.resize(count)
	# Each cell stores only accepted captions. Candidates that overlap
	# accepted squares are rejected before growing any neighboring list.
	var cells: Dictionary = {}
	var accepted: Dictionary = {}
	const CELL := Vector2(128.0, 64.0)
	var order := range(count)
	order.sort_custom(func(a, b): return priority[a] > priority[b] if priority[a] != priority[b] else a < b)
	for index in order:
		var at := int(index) * 5
		var width := positions[at + 2]
		var height := positions[at + 3]
		var rect := Rect2(positions[at] - width * 0.5, -positions[at + 1] - height, width, height)
		var clipped := rect.intersection(viewport)
		if not clipped.has_area():
			continue
		var low := Vector2i((clipped.position / CELL).floor())
		var high := Vector2i(((clipped.end - Vector2(0.001, 0.001)) / CELL).floor())
		var overlap := false
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				for other in cells.get(Vector2i(x, y), []):
					if rect.intersects(accepted[other]):
						overlap = true
						break
				if overlap:
					break
			if overlap:
				break
		if overlap:
			continue
		visible[index] = 1
		accepted[index] = rect
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var cell := Vector2i(x, y)
				if not cells.has(cell):
					cells[cell] = []
				cells[cell].append(index)
	return visible
