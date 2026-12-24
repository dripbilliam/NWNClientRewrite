extends "res://native_live_world.gd"

# Keep the loading owner and input paths intact. Only the area records,
# presentation receipts and final command destinations are supplied locally.
class Area extends RefCounted:
	var area_id := 14
	var generation := 12
	var closed := false
	var retiring := false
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
	var presentation_admitted := false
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
	_expect(gameplay_presentation_allowed() != blocked, stage + " gameplay HUD admission")
	_commands.clear()
	gameplay_ui.desktop.clicks = 0
	_expect(keyboard_context().is_empty() == blocked, stage + " keyboard context")
	player_command({"kind":"drive", "operation":"drive", "actorId":7})
	_expect(_commands.is_empty() == blocked, stage + " movement")
	world_action({})
	_expect((gameplay_ui.desktop.clicks == 0) == blocked, stage + " desktop click")

# The headless OS window is always minimized. A focused embedded window
# can receive actual menu events without creating a desktop surface.
func _check_window() -> void:
	var embedded := root.gui_embed_subwindows
	root.gui_embed_subwindows = true
	var window := Window.new()
	window.visible = false
	window.transparent = true
	window.size = Vector2i(640, 360)
	root.add_child(window)
	window.popup()
	window.grab_focus()
	window.transparent_bg = true
	_renderer._root = window
	_renderer._owner_id = world.get_instance_id()
	_renderer._presented_size = window.size
	_renderer._presented_transform = window.get_final_transform()
	_expect(window.has_focus() and window.mode == Window.MODE_WINDOWED, "embedded window did not receive focus")
	var menu := preload("res://systems/native_main_menu.gd").new()
	menu.alloy_renderer = _renderer
	window.add_child(menu)
	var escapes := []
	menu.escape_override = func():
		escapes.append(true)
		return true
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	menu._input(escape)
	menu._unhandled_key_input(escape)
	_expect(escapes.is_empty(), "covered world received Escape")
	escapes.clear()
	_expect(not _renderer.local_input_ready(), "covered world local controls")
	_renderer.loading_covers_world = false
	_expect(_renderer.local_input_ready(), "uncovered world local controls")
	menu._input(escape)
	_expect(escapes.size() == 1, "uncovered world refused Escape")
	loading_screen.begin(-2, "Return")
	_renderer._loading_owner = -13
	_renderer._loading_panel = loading_screen
	_renderer.loading_covers_world = true
	menu._input(escape)
	_expect(escapes.size() == 2, "active Cancel lost Escape")
	_renderer._loading_panel = null
	_renderer._loading_owner = 0
	_renderer.loading_covers_world = false
	_expect(not _renderer.local_input_ready(), "new load accepted previous local commands before the renderer pump")
	loading_screen.reset()
	_expect(_renderer.local_input_ready(), "cancelled load blocked previous presentation")
	menu.free()
	_check_world_scale(window)
	_renderer._owner_id = 0
	_renderer._root = root
	window.free()
	root.gui_embed_subwindows = embedded

func _check_world_scale(window: Window) -> void:
	# The retained image and the next frame have the same pixel extent.
	# Exercise the presentation decision that native_live_world passes to
	# the real loading controller, including a temporary mismatch.
	_renderer._generation = epoch
	_renderer._frames = 1
	var scale := window.content_scale_factor
	var extent := window.size
	var point := Vector2(100, 90)
	var first: Vector2i = _renderer._hud_pixel(point)
	_expect(first.x >= 0 and _renderer.world_presented(world, epoch), "missing original presentation")
	loading_screen.begin(epoch, "World scale")
	loading_screen.dismiss_early()
	var ready := {"terrain":true, "player":true, "camera":true, "entities":true}
	window.content_scale_factor = scale * 1.25
	_expect(window.size == extent and window.get_final_transform() != _renderer._presented_transform,
			"scale trial did not retain the client size")
	ready.presented = _renderer.world_presented(world, epoch)
	loading_screen.advance(epoch, ready)
	_expect(not ready.presented and _renderer._hud_pixel(point).x < 0, "old world accepted at new scale")
	_expect(loading_screen.blocks_input(), "stale presentation dismissed the loading screen")
	_renderer._presented_transform = window.get_final_transform()
	ready.presented = _renderer.world_presented(world, epoch)
	loading_screen.advance(epoch, ready)
	_expect(ready.presented and not loading_screen.blocks_input() and _renderer._hud_pixel(point).x >= 0
			and _renderer._hud_pixel(point) != first, "newly drawn scale not admitted")
	_expect(not _renderer.world_presented(world, epoch - 1), "previous area accepted at new scale")
	window.content_scale_factor = scale
	_expect(not _renderer.world_presented(world, epoch) and not _renderer.local_input_ready(),
			"old scale restored without another draw")
	_renderer._presented_transform = window.get_final_transform()
	_expect(_renderer.world_presented(world, epoch) and _renderer.local_input_ready(), "restored presentation")
	_renderer._generation = -1
	_renderer._frames = 0

func _check_lobby() -> void:
	var lobby := preload("res://systems/character_lobby.gd").new()
	lobby.connection = 7
	var session := {"session_connection":7, "cancelled_connection":-1}
	for phase in ["connecting", "resources", "resources-unavailable", "character-selection", "character-rejected", "character"]:
		lobby.state = {"phase":phase}
		_expect(_renderer._waiting_for_lobby(session, lobby), "lost surface during " + phase)
	_expect(not lobby.selecting_character(), "submitted character retained chooser")
	session.cancelled_connection = 7
	_expect(not _renderer._waiting_for_lobby(session, lobby), "cancelled join retained surface")
	session.cancelled_connection = -1
	lobby.connection = 6
	_expect(not _renderer._waiting_for_lobby(session, lobby), "previous join retained surface")
	lobby.connection = 7
	for phase in ["menu", "closed", "playing"]:
		lobby.state = {"phase":phase}
		_expect(not _renderer._waiting_for_lobby(session, lobby), "retained inactive lobby " + phase)
	lobby.free()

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
	root.add_child(_renderer)
	_renderer.set_process(false)
	_check_lobby()
	_loading_events()
	_renderer.free()
	_alloy_renderer = null
	for message in _errors: printerr(message)
	if _errors.is_empty(): print("Alloy loading input verified")
	quit(0 if _errors.is_empty() else 1)

# Use the real loading and window owners. Inject only the presentation
# receipt here. loading_check.gd checks actual CX and HWND lifetimes live.
func _loading_events() -> void:
	var panel := preload("res://systems/native_loading_screen.gd").new()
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
	_check_window()
	_check_input("uncovered world", false)
	root.transparent_bg = was_transparent
	panel.free()
