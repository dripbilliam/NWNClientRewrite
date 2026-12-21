extends RefCounted
## The isolated MenuCheck invokes this at the first real pre_main admission.
## Use only the client's viewport. Never dispatch an enabled main-menu action.
const Main := preload("res://tools/alloy/cx_pre_main.gd")
const Pointer := preload("res://tools/alloy/hud_tooltip_check.gd")
const Keyboard := preload("res://tools/alloy/chat_check.gd")
const TAGS := ["newbutton", "loadbutton", "multibutton", "moviesbutton", "optionsbutton", "exitbutton", "reponewsbutton"]
const REFS := [72, 194, 76, 77, 195, 78, -1]
const ENABLED := (1 << 2) | (1 << 4) | (1 << 5)

static func _current(ctx: Dictionary) -> bool:
	var session = ctx.session
	return is_instance_valid(session) and not session.closing and not session.initialized \
		and not is_instance_valid(session.world) and is_instance_valid(session.server_browser) and not session.server_browser.wanted \
		and is_instance_valid(ctx.renderer) and session._alloy_renderer == ctx.renderer \
		and is_instance_valid(session.render_menu) and is_instance_valid(ctx.ui) and session.render_menu.pregame == ctx.ui \
		and not ctx.ui.closed and ctx.ui.wanted and ctx.ui.page == "main" and ctx.ui.revision == ctx.proof.revision \
		and is_instance_valid(ctx.main) and ctx.ui.main == ctx.main and ctx.main.view == ctx.proof.view \
		and ctx.main.is_visible_in_tree() and ctx.main.admitted_revision == ctx.proof.revision

static func _controls(ctx: Dictionary, panel: Dictionary, first: bool) -> String:
	if panel.view != ctx.proof.view or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or panel.model.to_lower() != "pnl_mainmenu" or panel.recipe < 0 or panel.issued <= 0 \
			or panel.enabledMask != ENABLED or panel.controls.size() != TAGS.size():
		return "Invalid CX pre_main owner, issued controls or capabilities"
	var ids := [panel.scene, panel.camera, panel.panel]
	for i in TAGS.size():
		var control: Dictionary = panel.controls[i]
		var enabled := (ENABLED & (1 << i)) != 0
		var clip := "disabled" if not enabled else "down" if ctx.main.pressed == i else "hilite" if ctx.main.hover == i else "up"
		var label: String = "News" if REFS[i] < 0 else ctx.ui.text.raw({"strRef":REFS[i]})
		if control.slot != i or control.tag.to_lower() != TAGS[i] or control.parent != panel.panel \
				or control.button <= 0 or control.text <= 0 or control.model.to_lower() != "ctl_btn_pre_176" \
				or control.recipe < 0 or control.vertices <= 0 or control.labelRef != REFS[i] \
				or label.is_empty() or control.caption != label or control.enabled != enabled \
				or ctx.main.button_admitted(TAGS[i]) != enabled or control.clip != clip:
			return "Wrong CX pre_main control %s (expected %s) %s" % [TAGS[i], clip, str(control)]
		if control.button in ids.slice(2) or control.text in ids.slice(2) or control.button == control.text:
			return "Reused CX main-menu control or caption"
		ids.append(control.button)
		ids.append(control.text)
	if first: ctx.ids = ids
	elif ctx.ids != ids: return "CX replaced the admitted root or controls during input"
	return ""

static func _sample(ctx: Dictionary, stage: String, settings_open := false) -> String:
	if not _current(ctx): return "Pregame owner departed before " + stage
	var initial: Variant = ctx.renderer.stats().get("preMain")
	if not initial is Dictionary: return "No CX main menu before " + stage
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not _current(ctx): return "Pregame owner departed during " + stage
		var state: Dictionary = ctx.renderer.stats()
		if not state.get("preMain") is Dictionary or not state.get("preMainGear") is Dictionary \
				or not state.get("preMainSettings") is Dictionary or state.faults != 0 or state.generation != -1 \
				or state.inModule or not state.mainGate or state.preMain.view != ctx.proof.view:
			return "Missing native pregame observations or wrong gate during " + stage
		var panel: Dictionary = state.preMain
		if panel.presents < initial.presents + 2: continue
		var gear: Dictionary = state.preMainGear
		var settings: Dictionary = state.preMainSettings
		if not state.surfaceVisible or not state.surfaceAligned or gear.active or gear.shown \
				or not gear.visible or gear.vertices <= 0 or gear.w <= 0 or gear.h <= 0 \
				or (stage == "gearHover" and not gear.hover):
			return "Main-menu gear or presentation missing during " + stage + " " + str(gear)
		if settings.open != settings_open or settings.keyboard != settings_open or settings.suppress != settings_open \
				or settings.editing or settings.waiting or (settings.vertices > 0) != settings_open:
			return "Settings ownership mismatch during " + stage + " " + str(settings)
		if not ctx.actions.is_empty(): return "Unexpected pre_main dispatch " + str(ctx.actions)
		var issue := _controls(ctx, panel, stage == "admitted")
		if not issue.is_empty(): return issue + " during " + stage
		ctx.proof.stages.append({"stage":stage, "presents":state.presents, "mainGate":state.mainGate, "inModule":state.inModule,
			"gear":gear, "settings":settings, "main":panel, "hover":ctx.main.hover, "pressed":ctx.main.pressed,
			"capture":ctx.main.has_pointer_capture()})
		return ""
	return "No fresh CX pre_main submission during " + stage

static func _exercise(ctx: Dictionary) -> String:
	var window: Window = ctx.session.root
	var main = ctx.main
	var issue := await _sample(ctx, "admitted")
	if not issue.is_empty(): return issue
	var points: Array[Vector2] = []
	for i in TAGS.size():
		var box: Rect2 = main.bounds(TAGS[i])
		var at := box.get_center()
		if not box.has_area() or not window.get_visible_rect().has_point(at) or main.pick(at) != i:
			return "CX main menu missed " + TAGS[i] + " at " + str(at)
		points.append(at)
		ctx.proof.hits.append({"slot":i, "tag":TAGS[i], "x":at.x, "y":at.y})
	# Move off an enabled control first. This proves the disabled hit reached
	# this window even though it does not take a button grab.
	Pointer.Tips._move(window, points[4])
	if main.hover != 4: return "Options did not receive its CX hover"
	Pointer.Tips._move(window, points[0])
	for frame in 300:
		await RenderingServer.frame_post_draw
		if not _current(ctx): return "Retired while hovering the unavailable New action"
		var state: Dictionary = ctx.renderer.stats().preMain
		if not state.hint: return "CX did not receive the disabled control's explanation"
		if state.hintVertices > 0:
			ctx.proof.hintVertices = state.hintVertices
			break
	if not ctx.proof.has("hintVertices"): return "No CX tooltip after the native dwell"
	Pointer._button(window, points[0], true)
	var captured: bool = main.has_pointer_capture() or main.pressed != -1 or main.hover != -1
	Pointer._button(window, points[0], false)
	if captured or main.has_pointer_capture() or not ctx.actions.is_empty(): return "Disabled New accepted input"
	issue = await _sample(ctx, "disabled")
	if not issue.is_empty(): return issue
	var after: Dictionary = ctx.renderer.stats().preMain
	if after.hint or after.hintVertices != 0: return "A disabled press retained its tooltip"
	ctx.proof.disabled = true
	Pointer.Tips._move(window, points[4])
	issue = await _sample(ctx, "hover")
	if not issue.is_empty(): return issue
	if main.hover != 4 or main.pressed != -1: return "Unexpected Options hover state"
	Pointer._button(window, points[4], true)
	issue = await _sample(ctx, "held")
	if not _current(ctx): return "Pregame owner departed during Options press"
	var held: bool = main.has_pointer_capture() and main.pressed == 4
	Pointer._button(window, points[0], false)
	if not issue.is_empty(): return issue
	if not held or main.has_pointer_capture() or main.pressed != -1 or not ctx.actions.is_empty():
		return "Main-menu off-button release failed to cancel"
	issue = await _sample(ctx, "cancelled")
	if not issue.is_empty(): return issue
	ctx.proof.cancelled = true

	var gear: Dictionary = ctx.proof.stages.back().gear
	var pixel := Vector2(gear.x + gear.w * 0.5, gear.y + gear.h * 0.5)
	var point := window.get_final_transform().affine_inverse() * pixel
	if not window.get_visible_rect().has_point(point): return "Main-menu gear outside the viewport"
	Pointer.Tips._move(window, point)
	issue = await _sample(ctx, "gearHover")
	if not issue.is_empty(): return issue
	Pointer._button(window, point, true, MOUSE_BUTTON_RIGHT)
	if not ctx.renderer.stats().preMainGrab: return "Right press did not reach CX gear"
	ctx.session.render_menu.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	var retained: bool = ctx.renderer.stats().preMainGrab
	Pointer._button(window, point, false, MOUSE_BUTTON_RIGHT)
	if retained or ctx.renderer.stats().preMainGrab: return "CX retained a pregame right press after focus loss"
	ctx.proof.focusReleased = true
	Pointer._button(window, point, true)
	issue = await _sample(ctx, "pressed", true)
	if not _current(ctx): return "Pregame owner departed during gear press"
	Pointer._button(window, point, false)
	if not issue.is_empty(): return issue
	issue = await _sample(ctx, "released", true)
	if not issue.is_empty(): return issue
	if main.has_pointer_capture() or main.pressed != -1: return "Gear click also pressed a stock main-menu button"
	# This isolated probe starts in a non-activating window. A viewport
	# injection cannot give CX the keyboard focus that a real click gives it.
	if not window.has_focus():
		window.unfocusable = false
		window.grab_focus()
		for frame in 60:
			await RenderingServer.frame_post_draw
			if not _current(ctx): return "Menu retired before the settings keyboard was focused"
			if window.has_focus(): break
	if not window.has_focus(): return "No focused test window for CX settings Escape"
	ctx.proof.focused = true
	Keyboard._key(window, KEY_ESCAPE)
	issue = await _sample(ctx, "closed")
	if not issue.is_empty(): return issue
	Pointer.Tips._move(window, points[4])
	issue = await _sample(ctx, "resumed")
	if not issue.is_empty(): return issue
	if main.hover != 4 or main.pick(points[4]) != 4 or main.has_pointer_capture() or main.pressed != -1:
		return "Main menu did not resume pointer input after Escape"
	return ""

# Start a binding edit underneath the independent CX gear. Only CX can
# decide when its settings window takes keyboard ownership.
static func check_capture(session) -> String:
	var ui = session.render_menu.pregame
	var window: Window = session.root
	var renderer = session._alloy_renderer
	if session.initialized or session.closing or not window.has_focus() or ui.page != "options" \
			or not ui.options.is_visible_in_tree() or ui.options.buttons.controlbutton.disabled:
		return "No active pregame Controls child"
	ui.options.buttons.controlbutton.pressed.emit()
	for frame in 3: await RenderingServer.frame_post_draw
	if session.closing or not ui.keys.is_visible_in_tree() or ui.page != "keys": return "Controls failed to open"
	var bindings = ui.bindings
	var ticket: int = ui.keys.ticket
	if not bindings.valid_transaction(ticket): return "Missing Controls transaction"
	var draft: Dictionary = bindings.pending.duplicate(true)
	for row in ui.keys.row_buttons.values():
		if not row.is_visible_in_tree() or row.disabled: continue
		var at: Vector2 = row.get_global_rect().get_center()
		if not window.get_visible_rect().has_point(at): continue
		Pointer.Tips._move(window, at)
		Pointer._button(window, at, true)
		Pointer._button(window, at, false)
		break
	if not bindings.capturing: return "No pending Controls binding before settings"
	var gear: Dictionary = renderer.stats().preMainGear
	if not gear.visible: return "Missing main menu gear under Controls"
	var pixel := Vector2(gear.x + gear.w * 0.5, gear.y + gear.h * 0.5)
	var point := window.get_final_transform().affine_inverse() * pixel
	Pointer.Tips._move(window, point)
	Pointer._button(window, point, true)
	Pointer._button(window, point, false)
	await RenderingServer.frame_post_draw
	if not renderer.stats().preMainSettings.keyboard: return "CX settings did not take keyboard ownership"
	if bindings.capturing: return "Controls still capturing while CX settings owns the keyboard"
	Keyboard._key(window, KEY_ESCAPE)
	await RenderingServer.frame_post_draw
	if renderer.stats().preMainSettings.open or not bindings.valid_transaction(ticket) or ui.page != "keys" \
			or not ui.keys.is_visible_in_tree() or bindings.pending != draft:
		return "Settings Escape changed the Controls transaction"
	Keyboard._key(window, KEY_ESCAPE)
	await RenderingServer.frame_post_draw
	if ui.page != "options" or ui.keys.visible or not ui.options.visible or bindings.valid_transaction(ticket):
		return "Controls did not return to pregame Options"
	return ""

static func run(session) -> Dictionary:
	if OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_CHECK") != "1" or not is_instance_valid(session) \
			or session.closing or session.initialized or is_instance_valid(session.world) \
			or not is_instance_valid(session._alloy_renderer) or not is_instance_valid(session.render_menu) \
			or not is_instance_valid(session.render_menu.pregame) or not session.report.get("startup_menu", {}).get("ready", false):
		return {"success":false, "failure":"Requires the isolated Alloy startup MenuCheck"}
	var ui = session.render_menu.pregame
	var main = ui.main
	if not is_instance_valid(main) or main is CanvasItem or not main is Main \
			or not main.find_children("*", "CanvasItem", true, false).is_empty():
		return {"success":false, "failure":"Missing native main-menu owner or legacy art still active"}
	var proof := {"success":false, "view":main.view, "revision":ui.revision, "legacyIdle":true, "hits":[], "stages":[]}
	var actions: Array[String] = []
	var record := func(tag: String): actions.append(tag)
	var ctx := {"session":session, "renderer":session._alloy_renderer, "ui":ui, "main":main,
		"proof":proof, "actions":actions}
	main.action_requested.connect(record)
	var error := await _exercise(ctx)
	if is_instance_valid(main): main.action_requested.disconnect(record)
	if not error.is_empty(): proof.failure = error
	else: proof.success = true
	return proof
