extends RefCounted
## Observe the installed splash on the ordinary startup path. No frame timings.
var data := {}
var failure := ""
var _client
var _renderer
var _mode := ""

func bind(session, mode: String) -> void:
	_client = session
	_renderer = session._alloy_renderer
	_mode = mode
	_renderer.startup_presented.connect(_presented)

func _presented(splash, view: int, menu_shown: bool) -> void:
	if not failure.is_empty(): return
	if not splash.alloy or splash.artwork != null or splash.painter != null or splash.get_child_count() != 0 \
			or splash.visible or splash.mouse_filter != Control.MOUSE_FILTER_IGNORE or not splash.is_native_active():
		failure = "Legacy startup artwork or input still active"
		return
	if data.get("released",false):
		failure = "Replayed legal splash after departure"
		return
	if not data.is_empty() and not menu_shown and (data.opaque or splash.alpha < 1.0 and data.drawn): return
	if menu_shown and data.get("shared",false): return
	var state: Dictionary = _renderer.stats()
	var panel: Variant = state.get("startupSplash")
	if not panel is Dictionary or not panel.ready or state.inModule or not state.surfaceAligned or state.mainGate != menu_shown \
			or not state.preMain is Dictionary or state.preMain.view != view or not is_equal_approx(panel.alpha,splash.alpha) \
			or not menu_shown and (state.preMain.presents != 0 or state.preMainGear.visible):
		failure = "Incorrect CX startup owner, gate or alpha"
		return
	if data.is_empty():
		data.merge({"scene":panel.scene, "panel":panel.panel, "camera":panel.camera, "model":panel.model,
			"view":view, "textures":panel.textures, "legacyIdle":true, "guarded":not menu_shown, "mode":_mode,
			"shared":false, "drawn":false, "opaque":false, "issued":0, "released":false})
	if view != data.view or data.panel != panel.panel or data.scene != panel.scene or panel.camera != data.camera:
		failure = "Lost the active CX splash during admission"
		return
	if panel.alpha <= 0: return
	if panel.issued <= 0:
		failure = "No draws from the resident CX splash"
		return
	data.drawn = true
	data.issued = panel.issued
	if menu_shown:
		data.shared = state.preMain.presents > 0 and not splash.covers_menu()
	elif panel.alpha == 1: data.opaque = true
	if _mode == "click" and not data.has("skipped"):
		const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
		var centre: Vector2 = _client.root.get_visible_rect().get_center()
		Pointer._button(_client.root, centre, true)
		Pointer._button(_client.root, centre, false)
		data.skipped = not splash.is_native_active()
		if not data.skipped: failure = "Startup splash did not release on the window click"

func menu_ready(ui) -> bool:
	if data.is_empty() or not failure.is_empty(): return false
	if data.released: return true
	if ui.startup_splash.is_native_active(): return false
	var state: Dictionary = _renderer.stats()
	if state.get("startupSplash") != null or state.preMain.issued <= 0: return false
	if not state.mainGate or state.preMain.view != data.view or ui.startup_splash.is_processing() or \
			not data.guarded or not data.drawn or (_mode == "full" and (not data.shared or not data.opaque)):
		failure = "Admitted menu was not released cleanly from the startup splash"
		return false
	data.menuIssued = state.preMain.issued
	data.released = true
	return true