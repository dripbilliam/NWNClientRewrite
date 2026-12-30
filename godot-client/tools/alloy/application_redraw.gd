extends RefCounted

# The application window is transparent over the image CX has just presented.
# Allow the engine to reuse its unchanged surface for this iteration only.
# Input, CX drawing, the engine's own change check and forced draws stay live.
const DropTrace := preload("res://tools/alloy/frame_drop.gd")

var _saved_sleep := -1
var _next_refresh := 0

func restore() -> void:
	if _saved_sleep < 0: return
	if OS.low_processor_usage_mode_sleep_usec == 0:
		OS.low_processor_usage_mode = false
		OS.low_processor_usage_mode_sleep_usec = _saved_sleep
	_saved_sleep = -1

func cancel() -> void:
	restore()
	_next_refresh = 0

static func needs_draw() -> bool:
	# Also covers screenshots, previews and pending awaits. The timing marker
	# observes actual draws and never requires a draw to advance.
	if RenderingServer.frame_post_draw.has_connections(): return true
	var before := RenderingServer.frame_pre_draw
	return before.has_connections() and (
		not before.is_connected(DropTrace.before_draw) or before.get_connections().size() != 1)

func after_present(window: Window) -> void:
	if not can_reuse(Engine.max_fps): return
	var id := window.get_window_id()
	if DisplayServer.window_get_vsync_mode(id) != DisplayServer.VSYNC_DISABLED \
			or not DisplayServer.window_can_draw(id) or DisplayServer.get_window_list().size() != 1 \
			or not window.get_embedded_subwindows().is_empty(): return
	_reuse(Time.get_ticks_msec())

static func can_reuse(max_fps: int) -> bool:
	# Windows uses a different limiter while idle. Leave capped sessions
	# alone and never take over an existing idle policy.
	return max_fps == 0 and not OS.low_processor_usage_mode and not needs_draw()

func _reuse(now: int) -> void:
	# Keep the frame queue servicing deferred releases even if the transparent
	# surface stays completely unchanged. New writes still trigger normal draws.
	if now >= _next_refresh:
		_next_refresh = now + 250
		return
	_saved_sleep = OS.low_processor_usage_mode_sleep_usec
	OS.low_processor_usage_mode_sleep_usec = 0
	OS.low_processor_usage_mode = true
