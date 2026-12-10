extends RefCounted

const LEAF_ROWS = ["label", "image", "progress", "chart", "spacer"]
const LEGACY_START_COUNT = 32
const RANGE_LIMIT = 4096
const PADDING_ROWS = 2

# Editors, buttons and nested containers retain their existing projected
# window. Their focus, capture, or explicit tree layout may outlive clipping.
static func eligible(list: Dictionary) -> bool:
	var template: Variant = list.get("row_template")
	if not template is Array or template.is_empty():
		return false
	for cell in template:
		var leaf: Variant = cell[0] if cell is Array and not cell.is_empty() else cell
		if not leaf is Dictionary or str(leaf.get("type", "")) not in LEAF_ROWS:
			return false
		if leaf.has("children") or (leaf.has("draw_list_scissor") and leaf.draw_list_scissor != true):
			return false
	return true

static func visible_range(pixels: float, extent: float, row_height: float, count: int, padding: int = PADDING_ROWS) -> Vector2i:
	var first := clampi(floori(pixels / row_height) - padding, 0, count)
	var last := clampi(ceili((pixels + extent) / row_height) + padding, first, mini(count, first + RANGE_LIMIT))
	return Vector2i(first, last)

static func wheel_direction(button: MouseButton) -> Vector2i:
	match button:
		MOUSE_BUTTON_WHEEL_UP: return Vector2i(0, -1)
		MOUSE_BUTTON_WHEEL_DOWN: return Vector2i(0, 1)
		MOUSE_BUTTON_WHEEL_LEFT: return Vector2i(-1, 0)
		MOUSE_BUTTON_WHEEL_RIGHT: return Vector2i(1, 0)
	return Vector2i.ZERO

static func target(bar: ScrollBar, prior: float, direction: int, factor: float) -> float:
	# Godot's ScrollContainer wheel moves one eighth of a page. Retaining
	# that amount lets the opt-in change only how the motion is presented.
	return clampf(prior + float(direction) * bar.page / 8.0 * factor, bar.min_value, maxf(bar.min_value, bar.max_value - bar.page))
