extends Control
# Only window input and server requests live here. CX supplies every drawable,
# the model attachment bounds and the identity of the control under the pointer.
const BACKEND := &"NwnAlloy"

class HudButton extends Button:
	var slot := -1
	var hit: Callable

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())

	func _has_point(at: Vector2) -> bool:
		return is_visible_in_tree() and hit.is_valid() and hit.call(get_global_transform_with_canvas() * at) == slot

	func _get_tooltip(_point: Vector2) -> String:
		return ""

	func native_tooltip_content() -> Dictionary:
		return preload("res://systems/native_item_tooltip.gd").label_content(self)

var desktop
var tooltips
var rows: Array = []
var buttons: Dictionary = {}
var native_generation := -1
var native_owner := -1
var native_view := -1
var _hit_method: StringName
var _bounds_method: StringName
var _close_method: StringName
var _publication := 0
var _scope: Array = []
var _pixel: Callable
var _logical_size := Vector2i.ZERO
var _dirty := true
var _failure := ""
var _closed := false

func _init(pick: StringName, bounds: StringName, close_view: StringName) -> void:
	_hit_method = pick
	_bounds_method = bounds
	_close_method = close_view

func setup(owner_ui) -> void:
	desktop = owner_ui
	tooltips = desktop.owner_ui.inventory.item_tooltips
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()

func _owner() -> Array:
	var player: Dictionary = desktop.actor()
	return [desktop.generation, desktop.area_id, desktop.actor_id, player.get("nativeLifetime"), player.get("clientKnownLifetime")]

func _current() -> bool:
	return not _closed and is_instance_valid(desktop) and not desktop.closed and _scope == _owner() \
		and not desktop.actor().get("replicationRemoved", false)

func _retire(key: int) -> void:
	var button: Button = buttons[key]
	buttons.erase(key)
	if is_instance_valid(tooltips): tooltips.unregister_control(button)
	remove_child(button)
	button.queue_free()

func reset() -> void:
	hide()
	_dirty = true
	for key in buttons.keys(): _retire(key)
	rows.clear()
	_scope.clear()

func _pick(point: Vector2) -> int:
	if _dirty or native_view < 0 or not _pixel.is_valid() or not is_visible_in_tree() or not _current(): return -1
	var pixel: Vector2i = _pixel.call(point)
	if pixel.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, _hit_method, native_generation, native_owner, native_view, pixel.x, pixel.y)
	if result is int: return result
	_failure = str(_hit_method) + " failed: " + str(result)
	return -1

func blocks_pointer(point: Vector2) -> bool:
	return _pick(point) >= 0

func _release_view(generation: int) -> String:
	if native_view < 0: return ""
	if generation != native_generation: return "Stale HUD generation on release"
	var result: String = ClassDB.class_call_static(BACKEND, _close_method, generation, native_owner, native_view)
	if not result.is_empty(): return result
	hide()
	_pixel = Callable()
	native_generation = -1
	native_owner = -1
	native_view = -1
	return ""

func presented(generation: int, pixel: Callable) -> String:
	if native_view < 0 or _pixel.is_valid(): return ""
	if not _current() or native_generation != generation: return "HUD owner changed during presentation"
	var local := get_global_transform_with_canvas().affine_inverse()
	for button: HudButton in buttons.values():
		var bounds: Variant = ClassDB.class_call_static(BACKEND, _bounds_method, generation, native_owner, native_view, button.slot)
		if not bounds is Rect2: return str(bounds)
		button.position = local * bounds.position
		button.size = bounds.size
	_pixel = pixel
	show()
	return ""

func close() -> void:
	if _closed: return
	_closed = true
	reset()
	desktop = null
	tooltips = null
