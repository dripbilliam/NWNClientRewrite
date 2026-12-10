extends RefCounted
# Presentation adaptation over the unchanged original conversation flow/poses.
# The parent's canvas transform, rather than physical viewport pixels, determines
# how much logical UI space remains after user interface scaling.
const MARGIN:=4.0
const NATIVE_MINIMUM:=Vector2(360,404)
static func space(viewport: Rect2,parent_canvas: Transform2D,native_minimum: Vector2=NATIVE_MINIMUM) -> Dictionary:
	if not viewport.position.is_finite() or not viewport.size.is_finite() or viewport.size.x<=0 or viewport.size.y<=0 or not native_minimum.is_finite() or native_minimum.x<=0 or native_minimum.y<=0 or not is_finite(parent_canvas.determinant()) or is_zero_approx(parent_canvas.determinant()):return {}
	var bounds: Rect2=parent_canvas.affine_inverse()*viewport
	if not bounds.position.is_finite() or not bounds.size.is_finite() or bounds.size.x<=0 or bounds.size.y<=0:return {}
	var margin:=minf(MARGIN,minf(bounds.size.x,bounds.size.y)*0.1)
	bounds=bounds.grow(-margin)
	var fit:=minf(1.0,minf(bounds.size.x/native_minimum.x,bounds.size.y/native_minimum.y))
	return {"bounds":bounds,"scale":maxf(0.001,fit)}
static func clearance(space_value: Dictionary,position: Vector2) -> float:
	if space_value.is_empty():return 0
	var bounds: Rect2=space_value.bounds
	return maxf(0,(bounds.end.y-clampf(position.y,bounds.position.y,bounds.end.y))/float(space_value.scale)-MARGIN)
static func clamp_position(space_value: Dictionary,position: Vector2,native_size: Vector2) -> Vector2:
	if space_value.is_empty():return position
	var bounds: Rect2=space_value.bounds
	return position.clamp(bounds.position,(bounds.end-native_size*float(space_value.scale)).max(bounds.position))
static func reply_width(viewport_width: float, gutter: float = 20.0, numbers: bool = true) -> Dictionary:
	var total := maxf(1.0, viewport_width)
	var indent := minf(gutter, maxf(0.0, total - 1.0)) if numbers else 0.0
	return {"total": total, "indent": indent, "text": maxf(1.0, total - indent), "number": minf(16.0, indent) if gutter == 20.0 else maxf(0.0, indent - 4.0)}

static func enhanced_layout(settings: Dictionary, entry_pixels: float, reply_pixels: float, available_height: float) -> Dictionary:
	const MARGIN := 12.0
	const TOP := 38.0
	var width := float(settings.width)
	var height := minf(float(settings.height), maxf(150.0, available_height))
	var portrait_mode := int(settings.portrait)
	var portrait_size := Vector2(64, 100) if portrait_mode in [0, 3] else (Vector2(45, 70) if portrait_mode == 1 else Vector2.ZERO)
	var x := width - MARGIN - portrait_size.x if portrait_mode == 3 else MARGIN
	var portrait := Rect2(Vector2(x, TOP), portrait_size)
	var portrait_pad := portrait_size.x + MARGIN if portrait_mode != 2 else 0.0
	var entry_x := MARGIN if portrait_mode in [2, 3] else MARGIN + portrait_pad
	var entry_max := maxf(24.0, minf(180.0, (height - TOP - 65.0) * 0.68))
	var entry_height := minf(maxf(20.0, entry_pixels), entry_max)
	var reply_y := TOP + maxf(entry_height, portrait_size.y) + 8.0
	var reply_limit := maxf(25.0, height - reply_y - MARGIN)
	var reply_height := minf(maxf(25.0, reply_pixels), reply_limit)
	return {
		"size": Vector2(width, reply_y + reply_height + MARGIN),
		"name": Rect2(MARGIN, 6.0, width - 2.0 * MARGIN, TOP - 8.0),
		"portrait": portrait,
		"entry": Rect2(entry_x, TOP, width - 2.0 * MARGIN - portrait_pad, entry_height),
		"replies": Rect2(MARGIN, reply_y, width - 2.0 * MARGIN, reply_height),
		"entry_overflow": entry_pixels > entry_height,
		"reply_overflow": reply_pixels > reply_height,
	}

static func placement(space_value: Dictionary, size: Vector2, mode: int, current: Vector2) -> Vector2:
	if space_value.is_empty() or mode == 0:
		return clamp_position(space_value, current, size)
	var bounds: Rect2 = space_value.bounds
	var extent := size * float(space_value.scale)
	var center := bounds.get_center() - extent * 0.5
	var target := bounds.position
	if mode in [2, 3, 4]:
		target.x = center.x
	if mode == 3:
		target.y = center.y
	elif mode == 4:
		target.y = bounds.end.y - extent.y
	return clamp_position(space_value, target, size)
