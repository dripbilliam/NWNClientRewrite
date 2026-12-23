extends "res://native_live_world.gd"

# Keep the loading owner and input paths intact. Only the area records,
# presentation receipts and final command destinations are supplied locally.
class Area extends RefCounted:
	var area_id := 14
	var controlled_id := 7
	var motion := {"objects":{7:{"lifetime":3}}}
	var desired := {7:{"object":{"replicated":{"position":[1,2,3]}}}}
	func ready_for_control() -> bool: return true

class Desktop extends RefCounted:
	var clicks := 0
	func world_click(_hit: Dictionary) -> bool:
		clicks += 1
		return true

class Ui extends RefCounted:
	var desktop := Desktop.new()

var _commands := []
var _errors := []
var _renderer

func _initialize() -> void:
	_run.call_deferred()

func send(value: Dictionary) -> void: _commands.append(value.duplicate(true))
func native_text_connection() -> Variant: return null

func _expect(ok: bool, message: String) -> void:
	if not ok: _errors.append(message)

func _check_input(stage: String, blocked: bool) -> void:
	_commands.clear()
	gameplay_ui.desktop.clicks = 0
	_expect(keyboard_context().is_empty() == blocked, stage + " keyboard context")
	player_command({"kind":"drive", "operation":"drive", "actorId":7})
	_expect(_commands.is_empty() == blocked, stage + " movement")
	world_action({})
	_expect((gameplay_ui.desktop.clicks == 0) == blocked, stage + " desktop click")

func _run() -> void:
	if DisplayServer.get_name() != "headless":
		quit(2)
		return
	epoch = 12
	world = Area.new()
	gameplay_ui = Ui.new()
	_renderer = preload("res://tools/alloy/live_world.gd").new()
	_renderer._root = root
	_alloy_renderer = _renderer
	_loading_events()
	_renderer.free()
	_alloy_renderer = null
	loading_screen = preload("res://systems/native_loading_screen.gd").new()
	root.add_child(loading_screen)
	loading_screen.begin(epoch, "Independent")
	_check_input("independent loading", true)
	loading_screen.reset()
	_check_input("independent resumed", false)
	loading_screen.free()
	for message in _errors: printerr(message)
	if _errors.is_empty(): print("Alloy loading input verified")
	quit(0 if _errors.is_empty() else 1)

# Use the real loading and window owners. Inject only the presentation
# receipt here. loading_check.gd checks actual CX and HWND lifetimes live.
func _loading_events() -> void:
	var panel := preload("res://systems/native_loading_screen.gd").new()
	panel.alloy = true
	root.add_child(panel)
	loading_screen = panel
	panel.require_world_present(true)
	panel.begin(epoch, "Entry")
	_check_input("pre-area", true)
	_renderer._loading_panel = panel
	_renderer._loading_owner = 5
	_renderer._loading_epoch = panel.epoch
	_renderer._panel_image_size = root.size
	var was_transparent := root.transparent_bg
	root.transparent_bg = true
	var scale := root.content_scale_factor
	_renderer._loading_presented(root.size, root.get_final_transform(), true)
	_expect(panel.get_child_count() == 0 and panel.has_opaque_loading_cover(12) and _renderer._loading_pixels_current(),
			"loading-only receipt or control ownership")
	_expect(_renderer._presented_size == Vector2i.ZERO and not _renderer._menu_pixels_current(),
			"loading confused with a world or menu")
	_renderer._loading_pressed = true
	_renderer._loading_hover = true
	root.content_scale_factor = scale * 1.25
	_expect(root.size == _renderer._loading_size and not _renderer._loading_pixels_current(),
			"loading picks survived fixed-size scale change")
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	_renderer._loading_input(up)
	_expect(not _renderer._loading_pressed and not _renderer._loading_hover, "stale Cancel release")
	_renderer._loading_lost()
	root.content_scale_factor = scale
	_expect(not panel.has_opaque_loading_cover(12) and not _renderer._loading_pixels_current()
			and _renderer._panel_image_size == root.size, "image retained a loading receipt")
	_renderer._loading_owner = -13
	_renderer._loading_presented(root.size, root.get_final_transform(), false)
	_expect(_renderer.loading_covers_world and not panel.has_opaque_loading_cover(12)
			and _renderer._loading_pixels_current(), "area loading claimed ready artwork")
	var ready := {"terrain":true, "player":true, "camera":true, "entities":true}
	panel.dismiss_early()
	panel.advance(epoch, ready)
	_expect(panel.blocks_input(), "panel image counted as a world")
	_check_input("awaiting world", true)
	_renderer._presented_size = root.size
	_renderer._panel_image_size = Vector2i.ZERO
	_renderer._loading_presented(root.size, root.get_final_transform(), true)
	ready.presented = true
	panel.advance(epoch, ready)
	_expect(not panel.blocks_input() and _renderer.loading_covers_world, "missing covered world interval")
	_renderer._loading_lost()
	_renderer._loading_owner = 0
	_renderer._loading_epoch = -1
	_renderer._loading_panel = null
	_check_input("covered world", true)
	_renderer.loading_covers_world = false
	_check_input("uncovered world", false)
	root.transparent_bg = was_transparent
	panel.free()
