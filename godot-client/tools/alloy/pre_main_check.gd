extends RefCounted
## The isolated MenuCheck invokes this at the first real pre_main admission.
## Use only the client's viewport. Never dispatch an enabled main-menu action.
const Main := preload("res://tools/alloy/cx_pre_main.gd")
const Pointer := preload("res://tools/alloy/hud_tooltip_check.gd")
const Keyboard := preload("res://tools/alloy/chat_check.gd")
const Config := preload("res://tools/alloy/config_check.gd")
const TAGS := ["newbutton", "loadbutton", "multibutton", "moviesbutton", "optionsbutton", "exitbutton", "reponewsbutton"]
const REFS := [72, 194, 76, 77, 195, 78, -1]
const ENABLED := (1 << 2) | (1 << 4) | (1 << 5) | (1 << 6)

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
		var label: String = "Client Tools" if REFS[i] < 0 else ctx.ui.text.raw({"strRef":REFS[i]})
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
		if OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_DISPLAY_CHECK") == "1" and settings.get("backdrop") != settings_open:
			return "CX settings skin mismatch during " + stage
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
	# CX records Hovering synchronously. Its dwell affects vertex submission only.
	# A real motion or focus loss can end the hover before the next draw.
	Pointer.Tips._move(window, points[0])
	var hint: Dictionary = {"focused":window.has_focus(), "ready":ctx.renderer.local_input_ready(),
		"picked":main.pick(points[0]), "hover":main.hover, "received":ctx.renderer.stats().preMain.hint}
	ctx.proof.disabledHover = hint
	if not hint.received: return "CX did not receive the disabled control's explanation"
	hint.motions = 0
	hint.focusLost = false
	var motion := func(event: InputEvent):
		if event is InputEventMouseMotion: hint.motions += 1
	var blur := func(): hint.focusLost = true
	window.window_input.connect(motion)
	window.focus_exited.connect(blur)
	for frame in 300:
		await RenderingServer.frame_post_draw
		if not _current(ctx): break
		var state: Dictionary = ctx.renderer.stats().preMain
		if not state.hint:
			hint.released = {"draw":frame + 1, "focused":window.has_focus(), "ready":ctx.renderer.local_input_ready(),
				"picked":main.pick(points[0]), "hover":main.hover, "captured":main.has_pointer_capture()}
			break
		if state.hintVertices > 0:
			ctx.proof.hintVertices = state.hintVertices
			break
	if is_instance_valid(window):
		window.window_input.disconnect(motion)
		window.focus_exited.disconnect(blur)
	if not _current(ctx): return "Retired while hovering the unavailable New action"
	if hint.has("released"): return "CX released the disabled control's explanation before drawing it"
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

static func _options(session, ui, panel: Dictionary) -> String:
	var page = ui.options
	if not page is Main or page is CanvasItem or not page.find_children("*", "CanvasItem", true, false).is_empty() \
			or not page.is_visible_in_tree() or panel.view != page.view or not panel.options or panel.issued <= 0 \
			or panel.model.to_lower() != "pnl_opt_gen" or panel.recipe < 0 or panel.enabledMask != 63 \
			or panel.controls.size() != 6 or panel.labels.size() != 7:
		return "Missing CX pregame Options panel or legacy art still active"
	var tags := ["gamebutton", "videooptsbutton", "controlbutton", "nwsyncbutton", "closebutton", "xbutton", "tguilabel", "buildnumber"]
	var refs := [52984, 0x1baf, 0x28ad, -1, 71, -1, 195, -1]
	var hits := []
	for slot in panel.controls.size():
		var button: Dictionary = panel.controls[slot]
		var model := "ctl_btn_pre_360" if slot < 4 else "ctl_btn_pre_176" if slot == 4 else "ctl_btn_x"
		var box: Rect2 = page.bounds(tags[slot])
		if button.slot != slot or button.parent != panel.panel or button.tag.to_lower() != tags[slot] \
				or not button.enabled or button.recipe < 0 or button.model.to_lower() != model or not box.has_area() \
				or not page.button_admitted(tags[slot]) or page.pick(box.get_center()) != slot:
			return "CX Options control failed " + str(button)
		hits.append(slot)
	var labels := []
	for label in panel.labels:
		var slot := int(label.slot)
		if slot not in [0,1,2,3,4,6,7] or slot in labels: return "Unexpected Options label " + str(slot)
		var caption: String = ui.text.raw({"strRef":refs[slot]}) if refs[slot] >= 0 else ("Storage" if slot == 3 else "NWN · Native Alloy")
		if label.parent != (panel.panel if slot >= 6 else panel.controls[slot].button) or label.tag.to_lower() != tags[slot] \
				or label.vertices <= 0 or label.labelRef != refs[slot] or label.caption != caption or caption.is_empty():
			return "Wrong Options caption " + str(label)
		labels.append(slot)
	var proof: Dictionary = session.report.pre_main_check
	var old: Variant = ClassDB.class_call_static(Main.BACKEND, &"pre_main_pick", proof.view, 0, 0)
	if not old is String or "Stale pregame menu owner" not in old: return "Main menu still accepts Options hits"
	proof.options = {"view":panel.view, "issued":panel.issued, "hits":hits, "labels":labels, "legacyIdle":true}
	return ""

static func _keys_sample(session, keys, page: int, ticket: int) -> Variant:
	for attempt in 180:
		await RenderingServer.frame_post_draw
		if session.closing or not is_instance_valid(keys) or not keys.visible or keys.ticket != ticket \
				or keys.page != page or not keys.bindings.valid_transaction(ticket):
			return "Pregame Controls lost its transaction"
		if not keys.is_visible_in_tree(): continue
		var state: Dictionary = session._alloy_renderer.stats()
		var native: Variant = state.preMain.keys
		if not state.mainGate or state.inModule or state.generation != -1 or state.faults != 0 \
				or state.keysPanel != null or keys.generation != state.preMain.view or not native is Dictionary \
				or native.owner != null or native.view != keys.view or native.page != page or native.scene <= 0 \
				or native.model != "pnl_opt_key" or native.bodyModel != "pnl_opt_key_page" \
				or native.rowScene <= 0 or native.rowCamera <= 0 or native.top != keys.top \
				or native.count <= 0 or native.count != keys.rows.size() or native.rows.size() != native.count:
			return "Missing standalone Controls model, view or rows"
		if native.presents >= 2 and native.issued != null and native.issued > 0: return native
	return "No pregame Controls draw for tab " + str(page)

static func _key_click(keys, slot: int) -> bool:
	var box: Rect2 = keys.bounds(slot)
	if slot >= keys.FIRST: box = box.intersection(keys.bounds(keys.LIST))
	var at := box.get_center()
	if not box.has_area() or keys.pick(at) != slot: return false
	Pointer.Tips._move(keys.get_window(), at)
	Pointer._button(keys.get_window(), at, true)
	Pointer._button(keys.get_window(), at, false)
	return true

static func _keys_rows(session, keys, proof: Dictionary, ticket: int) -> String:
	if keys is CanvasItem or keys.get_script() != preload("res://tools/alloy/cx_key_settings.gd") \
			or not keys.find_children("*", "CanvasItem", true, false).is_empty():
		return "Legacy pregame Controls owner"
	var sample: Variant
	for page in [0, 2, 3, 1]:
		if page != 0 and not _key_click(keys, page):
			var details := []
			for tab in 4:
				var bounds: Rect2 = keys.bounds(tab)
				details.append([tab, bounds, keys.pick(bounds.get_center())])
			return "Missed pregame Controls tab %d, viewport %s, panel %s, hits %s" % [page,
				session.root.get_visible_rect(), keys.bounds(keys.PANEL), details]
		sample = await _keys_sample(session, keys, page, ticket)
		if sample is String: return sample
		proof.tabs.append({"page":page, "issued":sample.issued, "rows":sample.count})
	# Move the actual panel so one side is still reachable when CX opens
	# settings. MenuCheck uses a disposable menu layout.
	var title: Vector2 = keys.bounds(keys.TITLE).get_center()
	if keys.pick(title) != keys.TITLE: return "Missing Controls title hit"
	Pointer.Tips._move(session.root, title)
	Pointer._button(session.root, title, true)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(-keys.bounds(keys.PANEL).position.x, 0)
	motion.position = title + motion.relative
	motion.global_position = motion.position
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	session.root.push_input(motion, true)
	Pointer._button(session.root, motion.position, false)
	sample = await _keys_sample(session, keys, 1, ticket)
	if sample is String: return sample
	if keys.bounds(keys.PANEL).position.x > 1 or keys.has_pointer_capture(): return "Controls drag did not settle"
	var slot: int = keys.FIRST + keys.rows.size() - 1
	var list: Rect2 = keys.bounds(keys.LIST)
	var row: Rect2 = keys.bounds(slot)
	for attempt in keys.rows.size():
		if list.has_point(row.get_center()) and keys.pick(row.get_center()) == slot: break
		var at := list.get_center()
		Pointer.Tips._move(session.root, at)
		var prev: int = keys.top
		for down in [true,false]:
			Pointer._button(session.root, at, down, MOUSE_BUTTON_WHEEL_DOWN)
		for frame in 20:
			await RenderingServer.frame_post_draw
			if session.closing or not keys.is_visible_in_tree(): return "Controls retired while scrolling"
			if keys.top > prev: break
		if keys.top <= prev: return "Controls wheel did not scroll from " + str(prev)
		row = keys.bounds(slot)
	var at_row := row.intersection(list).get_center()
	if keys.top <= 0 or keys.pick(at_row) != slot: return "Missing last pregame shortcut"
	proof.top = keys.top
	# Keep moving within one CX row through the dwell. A new hover key on
	# every motion would only show a tooltip after the pointer stopped.
	var points := [at_row - Vector2.RIGHT, at_row + Vector2.RIGHT]
	if keys.pick(points[0]) != slot or keys.pick(points[1]) != slot: return "Shortcut hover left its row"
	var view: int = keys.view
	for frame in 300:
		Pointer.Tips._move(session.root, points[frame % 2])
		await RenderingServer.frame_post_draw
		if session.closing or not is_instance_valid(keys) or not keys.is_visible_in_tree() \
				or keys.ticket != ticket or keys.view != view or not session.root.has_focus():
			return "Controls retired or lost focus during tooltip"
		var state: Dictionary = session._alloy_renderer.stats().preMain
		if not state.hint: return "CX lost the shortcut hover during motion"
		if frame > 0 and state.hintVertices > 0:
			proof.hint = state.hintVertices
			proof.hintMoves = frame + 1
			break
	if not proof.has("hint"): return "Missing CX pregame Controls tooltip"
	if not _key_click(keys, slot) or not keys.bindings.capturing or keys.bindings.capture_kind != "hotbar" \
			or keys.bindings.capture_index != 35:
		return "Last pregame shortcut did not take keyboard capture"
	return ""

# Start a binding edit underneath the independent CX gear. Only CX can
# decide when its settings window takes keyboard ownership.
static func check_capture(session) -> String:
	var ui = session.render_menu.pregame
	var window: Window = session.root
	var renderer = session._alloy_renderer
	if session.initialized or session.closing or not window.has_focus() or ui.page != "options" \
			or not ui.options.button_admitted("controlbutton"):
		return "No active pregame Controls child"
	var options_view: int = ui.options.view
	var issue := _options(session, ui, renderer.stats().preMain)
	if not issue.is_empty(): return issue
	var at_control: Vector2 = ui.options.bounds("controlbutton").get_center()
	Pointer.Tips._move(window, at_control)
	Pointer._button(window, at_control, true)
	await RenderingServer.frame_post_draw
	var held: bool = ui.options.has_pointer_capture() and ui.options.pressed == 2
	Pointer._button(window, ui.options.bounds("gamebutton").get_center(), false)
	if not held or ui.options.has_pointer_capture() or ui.page != "options": return "Options off-button release failed"
	if not session.probe_pre_main_click(ui,"controlbutton"): return "CX missed Controls button"
	if not await session.await_pregame_page(ui, ui.keys, "keys"): return "Controls failed to open"
	var pixel_control: Vector2i = renderer._pointer_pixel(at_control, window.get_final_transform(), window.size)
	var hidden: Variant = ClassDB.class_call_static(Main.BACKEND, &"pre_main_pick", options_view, pixel_control.x, pixel_control.y)
	if not hidden is int or hidden != -1: return "Hidden Options accepted input underneath Controls"
	session.report.pre_main_check.options.hiddenRejected = true
	var bindings = ui.bindings
	var ticket: int = ui.keys.ticket
	if not bindings.valid_transaction(ticket): return "Missing Controls transaction"
	var draft: Dictionary = bindings.pending.duplicate(true)
	var proof := {"tabs":[], "view":ui.keys.view}
	session.report.pre_main_check.controls = proof
	issue = await _keys_rows(session, ui.keys, proof, ticket)
	if not issue.is_empty(): return issue
	var gear: Dictionary = renderer.stats().preMainGear
	if not gear.visible: return "Missing main menu gear under Controls"
	var pixel := Vector2(gear.x + gear.w * 0.5, gear.y + gear.h * 0.5)
	var point := window.get_final_transform().affine_inverse() * pixel
	var display_check := OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_DISPLAY_CHECK") == "1"
	Pointer.Tips._move(window, point)
	if display_check and not await _gear_sample(session, "keys", 1): return "Missing Controls before settings"
	Pointer._button(window, point, true)
	Pointer._button(window, point, false)
	await RenderingServer.frame_post_draw
	if not renderer.stats().preMainSettings.keyboard: return "CX settings did not take keyboard ownership"
	if bindings.capturing: return "Controls still capturing while CX settings owns the keyboard"
	if display_check and not await _gear_sample(session, "keys", 2): return "Missing CX settings over Controls"
	var slot: int = ui.keys.FIRST + ui.keys.rows.size() - 1
	var exposed: Rect2 = ui.keys.bounds(slot).intersection(ui.keys.bounds(ui.keys.LIST))
	var edge := Vector2(exposed.position.x + 35, exposed.get_center().y)
	if not exposed.has_area() or ui.keys.pick(edge) != slot: return "No Controls row outside settings"
	Pointer.Tips._move(window, edge)
	Pointer._button(window, edge, true)
	Pointer._button(window, edge, false)
	await RenderingServer.frame_post_draw
	if not renderer.stats().preMainSettings.keyboard or bindings.capturing:
		return "Exposed Controls row conflicted with settings keyboard ownership"
	proof.overlap = true
	Keyboard._key(window, KEY_ESCAPE)
	await RenderingServer.frame_post_draw
	if renderer.stats().preMainSettings.open or not bindings.valid_transaction(ticket) or ui.page != "keys" \
			or not ui.keys.is_visible_in_tree() or bindings.pending != draft:
		return "Settings Escape changed the Controls transaction"
	Pointer.Tips._move(window, edge)
	Pointer._button(window, edge, true)
	Pointer._button(window, edge, false)
	if not bindings.capturing or bindings.capture_kind != "hotbar" or bindings.capture_index != 35:
		return "The same exposed row failed to reacquire the keyboard after settings closed"
	var code := KEY_H if draft.hotbar[35].key == KEY_K else KEY_K
	Keyboard._key(window, code, 0, true)
	var sample: Variant = await _keys_sample(session, ui.keys, 1, ticket)
	if sample is String: return sample
	var last: Dictionary = sample.rows.back()
	var chord := {"key":code, "modifiers":2}
	if bindings.capturing or bindings.pending.hotbar[35] != chord or bindings.active != draft \
			or last.binding != bindings.caption(chord, func(ref): return ui.text.raw({"strRef":ref})) \
			or last.bindingVertices <= 0 or (int(last.flags) & 4):
		return "Pending pregame hotbar edit was not isolated and rendered"
	proof.caption = last.binding
	proof.vertices = last.bindingVertices
	Keyboard._key(window, KEY_ESCAPE)
	await RenderingServer.frame_post_draw
	if not await session.await_pregame_page(ui, ui.options, "options") or ui.keys.visible or bindings.valid_transaction(ticket):
		return "Controls did not return to pregame Options"
	var state: Dictionary = renderer.stats()
	var stale: Variant = ClassDB.class_call_static(Main.BACKEND, &"pre_main_pick", options_view, 0, 0)
	if not state.mainGate or state.inModule or state.preMainRetired != options_view or state.preMain.view <= options_view \
			or state.preMain.view != ui.options.view or state.preMain.issued <= 0 or not state.preMain.options \
			or not stale is String or "Stale pregame menu owner" not in stale:
		return "Invalid CX Options lifetime across Controls"
	var retired: Variant = ClassDB.class_call_static(Main.BACKEND, &"keys_pick", options_view, proof.view, 0, 0)
	if not retired is String or "Stale pregame menu owner" not in retired or state.preMain.keys != null \
			or ui.keys.view >= 0 or bindings.active != draft or not bindings.pending.is_empty():
		return "Pregame Controls survived Cancel or persisted the draft"
	proof.retired = true
	if display_check:
		# Verify the live CX settings surface over another page after Controls retires.
		var next_gear: Dictionary = state.preMainGear
		if not next_gear.visible: return "Missing gear after Controls"
		var center := Vector2(next_gear.x + next_gear.w * 0.5, next_gear.y + next_gear.h * 0.5)
		var at := window.get_final_transform().affine_inverse() * center
		Pointer.Tips._move(window, at)
		if not await _gear_sample(session, "options", 3): return "Missing Options before settings"
		Pointer._button(window, at, true)
		Pointer._button(window, at, false)
		if not await _gear_sample(session, "options", 4): return "Missing CX settings over Options"
		proof.coverage = renderer.stats().preMainSkin.coverage
		var art: Dictionary = ui.catalog.location("nui_windowh", 3)
		if not art.is_empty(): proof.coverage.source = art.layer.kind
		Keyboard._key(window, KEY_ESCAPE)
		await RenderingServer.frame_post_draw
		if renderer.stats().preMainSettings.open or ui.page != "options" or ui.options.view != state.preMain.view:
			return "Settings Escape retired the underlying Options"
		# The ordinary profile may intentionally select translucent mod art.
		if OS.get_environment("NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND") == "1" \
				and (proof.coverage.get("source") == "loose" or proof.coverage.changed < 40 \
				or proof.coverage.leaks * 100 > proof.coverage.changed):
			return "Settings coverage over Controls and Options failed " + str(proof.coverage)
	# CX's first periodic report can acquire a frame texture even without
	# a world. Exercise the actual lease before retiring the menu catalog.
	for attempt in 240:
		if session.closing or ui.page != "options" or not ui.options.is_visible_in_tree():
			return "Menu retired before the catalog lifetime check"
		var noise: Dictionary = renderer.stats().waterNoise
		if noise.asked and noise.resident and noise.name == "solid_noise":
			proof.noise = noise.id
			break
		await RenderingServer.frame_post_draw
	if not proof.has("noise"): return "No resident CX solid_noise before menu teardown"
	var storage_issue := await _storage(session, ui)
	if not storage_issue.is_empty(): return storage_issue
	session.report.pre_main_check.options.restored = ui.options.view
	if not OS.get_environment("NWNANALOG_ALLOY_LOGIN_CHECK").is_empty():
		return await _settings_profiles(session, ui)
	return ""

static func _storage(session, ui) -> String:
	var renderer = session._alloy_renderer
	var hides: int = renderer.stats().surfaceHides
	if not session.probe_pre_main_click(ui, "nwsyncbutton"): return "Storage button missed"
	var storage = ui.storage
	if ui.page != "storage" or not is_instance_valid(storage) or storage is CanvasItem \
			or not storage.find_children("*", "CanvasItem", true, false).is_empty():
		return "Storage did not enter the native local window"
	var view: int = storage.view
	# Close remains usable during the real asynchronous directory scan.
	# The host also checks the post-close worker count after owner teardown.
	var deadline := Time.get_ticks_msec() + 30000
	var missing: Array[String] = []
	while true:
		await RenderingServer.frame_post_draw
		if session.closing or not is_instance_valid(storage) or not storage.visible or storage.view != view: return "Storage retired early"
		if ui.options.button_admitted("nwsyncbutton"): return "Covered Options still accepts Storage"
		missing.clear()
		for id in ["@cancel", "@sort", "@modules", "@servers", "@delete", "@clean"]:
			if not storage.bounds(id).has_area(): missing.append(id)
		if missing.is_empty(): break
		if Time.get_ticks_msec() >= deadline:
			return "Storage scan pending=%s, missing controls=%s" % [storage.task >= 0, str(missing)]
	var scanning: bool = storage.task >= 0
	var box: Rect2 = storage.bounds("@cancel")
	var window: Window = session.root
	var point := window.get_final_transform().affine_inverse() * box.get_center()
	Pointer.Tips._move(window, point)
	Pointer._button(window, point, true)
	Pointer._button(window, point, false)
	for attempt in 120:
		await RenderingServer.frame_post_draw
		if session.closing: return "Session closed in Storage"
		if not storage.visible: break
	if storage.visible or storage.view != 0 or not await session.await_pregame_page(ui, ui.options, "options"):
		return "Storage did not release to Options"
	var state: Dictionary = renderer.stats()
	var stale: Variant = ClassDB.class_call_static(Main.BACKEND, &"config_flags", view)
	if not stale is String or "Stale local" not in stale or state.surfaceHides != hides \
			or not state.surfaceAligned or not window.transparent_bg:
		return "Storage kept input or lost the presenting window"
	session.report.pre_main_check.storage = {"view":view,"retired":true,"legacyIdle":true,"scanAtClose":scanning}
	return ""

static func _settings_profiles(session, ui) -> String:
	var settings = session.stock_options
	var panel = session.login_profiles
	var window: Window = session.root
	if not session.probe_pre_main_click(ui, "gamebutton"): return "Client Settings shortcut missed"
	await RenderingServer.frame_post_draw
	if ui.page != "client-settings" or panel.visible: return "Client Settings failed to open under Options"
	var issue := await Config.wait_for(session, settings, "@search")
	if not issue.is_empty(): return issue
	var active: int = settings.view
	var original: Dictionary = settings.preferences.stock_edit_originals.duplicate(true)
	if original.is_empty(): return "Client Settings did not begin a transaction"
	# Use both registered shortcuts on separate isolated login trials.
	var client := OS.get_environment("NWNANALOG_ALLOY_LOGIN_CHECK") == "locked"
	var shortcut := "client/login_profiles" if client else "login_profiles"
	issue = await Config.find(session, settings, shortcut)
	if not issue.is_empty(): return issue
	issue = await Config.click(session, settings, shortcut)
	if not issue.is_empty(): return issue
	if not await _await_empty_profiles(session): return "Missing isolated profile window under Client Settings"
	var view: int = panel.view
	var state: Dictionary = session._alloy_renderer.stats()
	var login: Variant = state.loginProfiles
	if not login is Dictionary or login.role != 11 or login.view != view or not login.masked or login.issued <= 0 \
			or state.preBrowser != null or not settings.visible or settings.view != active \
			or settings.bounds("").has_area() or settings.bounds(shortcut).has_area():
		return "Client Settings did not yield to CX profiles"
	Keyboard._key(window, KEY_ESCAPE)
	issue = await Config.wait_for(session, settings, shortcut)
	if not issue.is_empty(): return issue
	state = session._alloy_renderer.stats()
	if panel.visible or state.loginRetired != view or state.loginProfiles != null or not _retired_browser(view) \
			or settings.view != active or ui.page != "client-settings" \
			or settings.preferences.stock_edit_originals != original:
		return "Closing profiles did not restore the active settings transaction"
	issue = await Config.click(session, settings, "@cancel")
	if not issue.is_empty(): return issue
	if settings.visible or settings.view != 0 or not settings.preferences.stock_edit_originals.is_empty() \
			or not await session.await_pregame_page(ui, ui.options, "options"):
		return "Client Settings Cancel failed to return to Options"
	session.report.pre_main_check.options.profiles = {"view":view,"role":login.role,"masked":true,"client":client,
		"issued":login.issued,"restored":true,"retired":true,"configView":active,"shortcut":shortcut}
	return ""

static func _await_empty_profiles(session) -> bool:
	var panel = session.login_profiles
	var deadline := Time.get_ticks_msec() + 5000
	while not session.closing and Time.get_ticks_msec() < deadline and panel.visible and (panel.busy or not panel.is_visible_in_tree()):
		await session.process_frame
	if not panel.is_visible_in_tree() or panel.busy or panel.view_id < 0: return false
	await RenderingServer.frame_post_draw
	return await session.await_browser_dialog(panel) and not panel.busy and panel.selected == 0 \
			and panel.state.profiles.is_empty() and not panel.state.hasLegacyCdKey \
			and panel.state.locked == (OS.get_environment("NWNANALOG_ALLOY_LOGIN_CHECK") == "locked")

static func check_multiplayer(session) -> String:
	var browser = session.server_browser
	var frame = browser.entry_menu
	if not frame is Main or not frame.is_multiplayer or frame is CanvasItem \
			or not frame.find_children("*", "CanvasItem", true, false).is_empty():
		return "Legacy Multiplayer control owner"
	var window: Window = session.root
	var tags := ["newbutton", "loadbutton", "intjoinbutton", "lanjoinbutton", "dirconnectbutton", "cancelbutton"]
	var refs := [68720, 68721, 193, 68488, 104, 67]
	var enabled := (1 << 2) | (1 << 4) | (1 << 5)
	var view: int = frame.view
	var state: Dictionary
	var panel: Variant
	# Catalog admission precedes the asynchronous upload of this view's textures.
	for attempt in 300:
		await RenderingServer.frame_post_draw
		if session.closing or frame.view != view or not frame.input_allowed(): return "Multiplayer retired before residency"
		state = session._alloy_renderer.stats()
		panel = state.preMain
		if panel is Dictionary and panel.recipe >= 0 and panel.issued > 0 \
				and panel.enabledMask == enabled and panel.controls.all(func(c):return c.recipe >= 0 and c.vertices > 0):
			break
	if state.mainGate or state.inModule or not state.surfaceVisible or not state.surfaceAligned \
			or not panel is Dictionary or not panel.multiplayer or panel.view != view or panel.options \
			or panel.model.to_lower() != "pnl_mainmenu" or panel.recipe < 0 or panel.issued <= 0 \
			or panel.controls.size() != 6 or panel.enabledMask != enabled or frame.revision != browser.view_id \
			or state.preMainGear.visible or state.preMainGear.vertices != 0:
		return "Invalid native Multiplayer view or main-menu gear " + str({
			"gate":state.mainGate,"module":state.inModule,"visible":state.surfaceVisible,"aligned":state.surfaceAligned,
			"gear":state.preMainGear,"expected":view,"revision":frame.revision,"browser":browser.view_id,
			"page":null if panel == null else [panel.multiplayer,panel.view,panel.options,panel.model,panel.recipe,
				panel.issued,panel.controls.size(),panel.enabledMask,panel.presents,panel.controls.map(func(c):return c.recipe)], "join":browser.state.get("canJoin",false)})
	var points: Array[Vector2] = []
	for i in tags.size():
		var control: Dictionary = panel.controls[i]
		var at: Vector2 = frame.bounds(tags[i]).get_center()
		if control.slot != i or control.tag.to_lower() != tags[i] or control.parent != panel.panel \
				or control.labelRef != refs[i] or control.caption != browser.text.raw({"strRef":refs[i]}) \
				or control.text <= 0 or control.vertices <= 0 or control.recipe < 0 or control.model.to_lower() != "ctl_btn_pre_176" \
				or frame.button_admitted(tags[i]) != bool(enabled & (1 << i)) or frame.pick(at) != i:
			return "Invalid Multiplayer button " + str(control)
		points.append(at)
	Pointer.Tips._move(window, points[3])
	var hint := 0
	for attempt in 300:
		await RenderingServer.frame_post_draw
		if session.closing or frame.view != view or not frame.input_allowed(): return "Multiplayer retired during LAN hover"
		var sample: Dictionary = session._alloy_renderer.stats()
		if sample.mainGate or sample.preMainGear.visible: return "Main menu returned during Multiplayer"
		if sample.preMain.hintVertices > 0:
			hint = sample.preMain.hintVertices
			break
	if hint == 0: return "No CX explanation for unavailable LAN discovery"
	Pointer._button(window, points[3], true)
	if frame.has_pointer_capture(): return "LAN acquired a press despite being disabled"
	Pointer._button(window, points[3], false)
	Pointer._button(window, points[5], true)
	var held: bool = frame.has_pointer_capture()
	Pointer._button(window, points[2], false)
	if not held or frame.has_pointer_capture() or frame.view != view or not frame.input_allowed():
		return "Multiplayer did not cancel the off-button release"
	var profile_proof: Dictionary = session.report.pre_main_check.profile
	var restored: Dictionary = session._alloy_renderer.stats()
	if restored.preBrowser != null or restored.preNotice != null or restored.preBrowserRetired != profile_proof.view \
			or not _retired_browser(profile_proof.view): return "Profile controls survived the accepted name"
	profile_proof.retired = true
	session.report.pre_main_check.entry = {"view":view, "issued":panel.issued, "hits":points.size(),
		"hint":hint, "offButton":true, "legacyIdle":true}
	return ""

# Stats contain glyph presence only. Never put the editable text into a receipt.
static func _browser_panel(session, dialog, nested: bool, labels: Array, before: Dictionary = {}) -> Dictionary:
	if not is_instance_valid(dialog) or dialog is CanvasItem \
			or not dialog.find_children("*", "CanvasItem", true, false).is_empty() \
			or not await session.await_browser_dialog(dialog): return {}
	var view: int = dialog.view
	for attempt in 120:
		await RenderingServer.frame_post_draw
		if session.closing or session.initialized or is_instance_valid(session.world) \
				or not dialog.is_visible_in_tree() or dialog.view != view: return {}
		var state: Dictionary = session._alloy_renderer.stats()
		var panel: Variant = state.preNotice if nested else state.preBrowser
		if state.mainGate or state.inModule or state.faults != 0 or not state.surfaceAligned or not state.surfaceVisible \
				or not panel is Dictionary or panel.view != view or panel.role != dialog.role: return {}
		if panel.issued <= 0 or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.pending: continue
		# A Godot draw can finish while CX is still waiting for texture uploads.
		# Count the presentations of the same native panel after an edit.
		if not before.is_empty():
			if panel.view != before.view or panel.panel != before.panel: return {}
			if panel.presents < before.presents + 2: continue
		var drawn := []
		for control in panel.controls:
			if control.drawn: drawn.append(int(control.slot))
		if labels.all(func(slot): return slot in drawn): return panel
	return {}

static func _retired_browser(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

static func _notice(session, browser, ref: int, parent_view: int, blocked: Vector2i) -> Dictionary:
	var owner = browser.profile_dialog
	var dialog = owner.notice
	var nested := ref != 0
	var panel := await _browser_panel(session, dialog, nested, [0, 1])
	if panel.is_empty() or panel.role != 4 or panel.model.to_lower() != "pnl_util_ok" \
			or panel.controls.size() != 2 or panel.controls[0].model.to_lower() != "ctl_btn_pre_176" \
			or owner.external_notice == nested or owner.notice_ref != ref or owner.pending or browser.join_handoff_pending \
			or not browser.modal_active or browser.direct_dialog.visible:
		return {}
	var state: Dictionary = session._alloy_renderer.stats()
	if nested:
		if not state.preBrowser is Dictionary or state.preBrowser.view != parent_view or state.preBrowser.role != 3 \
				or state.preBrowser.focus != -1 or state.preBrowser.issued != 0 or owner.view != parent_view: return {}
		var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", parent_view, blocked.x, blocked.y)
		if not hit is int or hit != -1: return {}
	elif state.preNotice != null or state.preMain != null or state.preBrowserRetired != parent_view \
			or not _retired_browser(parent_view): return {}
	var box: Rect2 = dialog.bounds("okbutton")
	if not box.has_area() or dialog.pick(box.get_center()) != 0: return {}
	if ref == 66104:
		Keyboard._key(session.root, KEY_ESCAPE)
	elif not session.probe_browser_click(dialog, "okbutton", 0): return {}
	if dialog.visible or browser.join_handoff_pending: return {}
	if nested and not await session.await_browser_dialog(owner): return {}
	await RenderingServer.frame_post_draw
	state = session._alloy_renderer.stats()
	if not _retired_browser(panel.view) or state.preNotice != null: return {}
	if nested:
		if state.preNoticeRetired != panel.view or owner.view != parent_view or not owner.is_visible_in_tree() \
				or owner.notice_ref != 0 or owner.pending or not state.preBrowser is Dictionary \
				or state.preBrowser.view != parent_view or state.preBrowser.focus != 3 or state.preBrowser.issued <= 0: return {}
	elif owner.visible or state.preBrowserRetired != panel.view: return {}
	return {"view":panel.view, "role":panel.role, "scene":panel.scene, "issued":panel.issued,
		"model":panel.model.to_lower(), "ref":ref, "labels":[0,1], "covered":nested, "stale":true,
		"via":"escape" if ref == 66104 else "ok"}

static func _login_click(panel, slot: int, root: Window) -> bool:
	var box: Rect2=panel.slot_bounds(slot)
	if not box.has_area() or (slot<100 and panel.pick(box.get_center())!=slot): return false
	Pointer._button(root,box.get_center(),true)
	Pointer._button(root,box.get_center(),false)
	return true

static func _login_window(session, parent, source: int) -> String:
	var mode:=OS.get_environment("NWNANALOG_ALLOY_LOGIN_CHECK")
	if mode.is_empty(): return ""
	var panel=session.login_profiles
	if panel is CanvasItem or is_instance_valid(session.login_profiles_layer) or panel.visible \
			or not panel.find_children("*","CanvasItem",true,false).is_empty():
		return "Login profile panel still has a legacy owner"
	var before: int=parent.view
	if source==10:
		if not session.probe_browser_click(parent,"loginprofilesbutton",10): return "Profile shortcut missed"
	elif not _list_click(session,21): return "List profile shortcut missed"
	if not await _await_empty_profiles(session) or panel.view<=before:
		return "CX profile window did not receive the empty trial roster"
	var view: int=panel.view
	var state: Dictionary=session._alloy_renderer.stats()
	var ui: Variant=state.loginProfiles
	if not ui is Dictionary or ui.role!=11 or ui.view!=view or ui.scene<=0 or ui.issued<=0 or not ui.masked \
			or not ui.blankOnOpen or ui.drop.count!=1 or ui.drop.vertices<=0 or ui.drop.open or ui.drop.selected!=0 \
			or state.preBrowser.view!=before or state.preBrowser.issued!=0 or state.preBrowser.focus!=-1:
		return "CX profile controls or modal coverage missing"
	var covered: Variant=ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_pick",before,0,0)
	if not covered is int or covered!=-1: return "Covered parent remained pickable"
	var proof:={"view":view,"from":source,"role":ui.role,"masked":ui.masked,"issued":ui.issued,
			"dropdown":ui.drop.vertices,"legacyIdle":true}
	var controls := {}
	var missing := []
	for slot in [0,1,2,3,4,5,6,7,9,10,11,12,13,14,15,16,22]:
		var rect: Rect2=panel.slot_bounds(slot)
		var hit: int=panel.pick(rect.get_center()) if rect.has_area() else -1
		controls[slot]=[hit,str(rect)]
		if slot<=10 and hit!=slot: missing.append(slot)
	if not missing.is_empty():
		session.report.pre_main_check.loginHits={"source":source,"visible":panel.visible,"presented":panel.presented,
				"current":panel.is_current(),"view":panel.view,"prior":view,"hits":controls}
		return "Missing profile control hits "+str(missing)
	if mode=="locked":
		if ui.enabled!=6 or not _login_click(panel,6,session.root) or not _login_click(panel,10,session.root):
			return "Profile lock missing"
		await RenderingServer.frame_post_draw
		ui=session._alloy_renderer.stats().loginProfiles
		if ui.drop.open or panel.selected!=0 or ui.focus!=-1 or panel.busy: return "Locked profile control activated"
		proof.disabled=true
	else:
		if not _login_click(panel,6,session.root) or not await session.await_browser_dialog(panel) or panel.selected!=-1:
			return "New profile did not open a blank draft"
		for i in 33: Keyboard._key(session.root,KEY_A,97)
		# Never read, seed, copy or submit a credential in this check.
		if panel._read(3)!="a".repeat(32): return "Profile name length check failed"
		Keyboard._key(session.root,KEY_A,0,true)
		Keyboard._key(session.root,KEY_D,100)
		Keyboard._key(session.root,KEY_C,99)
		Keyboard._key(session.root,KEY_HOME)
		Keyboard._key(session.root,KEY_DELETE)
		Keyboard._key(session.root,KEY_END)
		Keyboard._key(session.root,KEY_X,120)
		if panel._read(3)!="cx": return "CX profile selection, replacement or navigation failed"
		proof.keys=true
		Keyboard._key(session.root,KEY_TAB)
		Keyboard._key(session.root,KEY_P,112)
		if panel._read(5)!="p": return "Profile player editor missed input"
		proof.draft=true
		if not _login_click(panel,10,session.root): return "Profile selector not pickable"
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		ui=session._alloy_renderer.stats().loginProfiles
		if not ui.drop.open or ui.drop.listVertices<=0 or not _login_click(panel,100,session.root):
			return "Profile selection did not use CX dropdown"
		if not await session.await_browser_dialog(panel) or panel.selected!=0 or not panel._read(3).is_empty():
			return "Manual profile selection did not clear draft"
		proof.choice=true
		proof.rows=ui.drop.listVertices
	if source==10: Keyboard._key(session.root,KEY_ESCAPE)
	elif not _login_click(panel,2,session.root): return "Profile X missing"
	if panel.visible or panel.wanted or not await session.await_browser_dialog(parent) or parent.view!=before:
		return "Profile owner did not restore its caller"
	await RenderingServer.frame_post_draw
	state=session._alloy_renderer.stats()
	if state.loginProfiles!=null or state.loginRetired!=view or not _retired_browser(view) \
			or state.preBrowser.view!=before or state.preBrowser.issued<=0 or (source==10 and state.preBrowser.focus!=3):
		return "Retired login profile window held input or resources"
	proof.retired=true
	proof.restored=true
	if source==10: session.report.pre_main_check.loginProfiles=[]
	session.report.pre_main_check.loginProfiles.append(proof)
	return ""

static func _has_browser_widgets(browser: Node) -> bool:
	return browser is CanvasLayer or not browser.find_children("*", "CanvasItem", true, false).is_empty()

static func _profile_input(session, browser, proof: Dictionary) -> String:
	var dialog = browser.profile_dialog
	var labels := [0, 1, 5, 6, 9, 10]
	var panel := await _browser_panel(session, dialog, false, labels)
	if panel.is_empty() or panel.role != 3 or panel.model.to_lower() != "pnl_vidopts" or panel.focus != 3 \
			or panel.controls.size() != 10 or panel.checkedState or dialog.save_default or dialog.external_notice \
			or dialog.notice.visible or browser.join_handoff_pending or _has_browser_widgets(browser):
		return "Missing CX player profile, labels or initial focus"
	var view: int = dialog.view
	var scope: Array = dialog.scope.duplicate()
	proof.merge({"view":view, "role":panel.role, "scene":panel.scene, "model":panel.model.to_lower(),
		"issued":panel.issued, "labels":labels, "legacyIdle":true, "hits":[], "toggles":[], "notices":[]})
	var tags := {0:"okbutton", 1:"cancelbutton", 2:"xbutton", 3:"pnameeditbox", 4:"passwordcheck", 10:"loginprofilesbutton"}
	var blocked := Vector2i.ZERO
	for slot in tags:
		var rect: Rect2 = dialog.bounds(tags[slot])
		if not rect.has_area() or dialog.pick(rect.get_center()) != slot:
			return "Missing CX player profile hit for slot " + str(slot)
		if slot == 4:
			blocked = session._alloy_renderer._pointer_pixel(rect.get_center(), session.root.get_final_transform(), session.root.size)
		proof.hits.append(slot)
	var profiles:=await _login_window(session,dialog,10)
	if not profiles.is_empty(): return profiles
	for enabled in [true, false]:
		if not await session.await_browser_dialog(dialog) or not session.probe_browser_click(dialog, "passwordcheck", 4):
			return "CX Save As Default click failed"
		panel = await _browser_panel(session, dialog, false, labels)
		if panel.is_empty() or panel.view != view or panel.checkedState != enabled or dialog.save_default != enabled \
				or panel.controls[4].model.to_lower() != "ctl_btn_xch" or panel.controls[4].clip not in \
					(["checkedup", "checkedhilite"] if enabled else ["uncheckedup", "hilite"]):
			return "CX Save As Default state did not follow the checkbox"
		proof.toggles.append(panel.checkedState)
	# Exercise the inbound name boundary without switching a saved login.
	if not session.probe_profile_name("Previous"): return "Profile replacement setup failed"
	dialog.replace_name("Invalid" + String.chr(0x1f9ea))
	panel = await _browser_panel(session, dialog, false, labels + [7])
	if panel.is_empty() or panel.view != view or not dialog.player_name().is_empty():
		return "An unsupported profile name left the previous document active"
	Keyboard._key(session.root, KEY_ENTER)
	if dialog.notice.visible or dialog.pending or not browser.profile_capture.is_empty():
		return "An unsupported imported name was submitted"
	proof.invalidImport = true
	for ref in [66256, 66104]:
		var sample := "" if ref == 66256 else "Test?"
		if not await session.await_browser_dialog(dialog) or not session.probe_profile_name(sample) \
				or dialog.view != view or dialog.scope != scope or dialog.pending or dialog.save_default \
				or dialog.player_name() != sample: return "CX profile validation input failed"
		Keyboard._key(session.root, KEY_ENTER)
		var notice := await _notice(session, browser, ref, view, blocked)
		if notice.is_empty() or dialog.scope != scope or dialog.player_name() != ("" if ref == 66256 else "Test"):
			return "CX profile notice or corrected document failed for " + str(ref)
		proof.notices.append(notice)
	if dialog.save_default or dialog.pending or not browser.profile_capture.is_empty() or browser.join_handoff_pending:
		return "Profile validation changed the submit or save state"
	proof.unchanged = true
	return ""

static func profile(session, browser) -> Dictionary:
	if OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_CHECK") != "1" or session.server_browser != browser \
			or not session.report.has("pre_main_check") or session.initialized or is_instance_valid(session.world):
		return {"ok":false, "failure":"Requires isolated pregame MenuCheck"}
	var proof := {"ok":false}
	session.report.pre_main_check.profile = proof
	var issue := await _profile_input(session, browser, proof)
	if not issue.is_empty(): proof.failure = issue
	else: proof.ok = true
	return proof

static func check_direct(session, from_list: bool) -> String:
	var browser = session.server_browser
	var dialog = browser.direct_dialog
	if dialog is CanvasItem or not dialog.find_children("*", "CanvasItem", true, false).is_empty():
		return "Legacy Direct Connect controls in Alloy"
	var view: int = dialog.view
	var window: Window = session.root
	var state: Dictionary
	var panel: Variant
	for attempt in 180:
		await RenderingServer.frame_post_draw
		if session.closing or not dialog.is_visible_in_tree() or dialog.view != view: return "Direct Connect retired during admission"
		state = session._alloy_renderer.stats()
		panel = state.preBrowser
		if panel is Dictionary and panel.issued > 0 and panel.controls.size() == 8 \
				and panel.controls[0].drawn and panel.controls[7].drawn: break
	if state.inModule or state.mainGate or not state.surfaceVisible or not state.surfaceAligned \
			or (state.preMain == null) != from_list or panel == null or panel.role != 2 or panel.view != view \
			or panel.model.to_lower() != "pnl_util_ok" or not panel.masked or panel.focus != 3 \
			or panel.controls.size() != 8 or panel.issued <= 0 or browser.native_browser.visible:
		return "Direct Connect presentation, focus or mask failed"
	for slot in [0,1,5,6,7]:
		if not panel.controls[slot].drawn: return "Missing Direct Connect caption " + str(slot)
	for i in 5:
		var tag: String = ["okbutton","cancelbutton","xbutton","ipeditbox","passwordeditbox"][i]
		var rect: Rect2 = dialog.bounds(tag)
		var at: Vector2i = session._alloy_renderer._pointer_pixel(rect.get_center(), window.get_final_transform(), window.size)
		var hit: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_pick",view,at.x,at.y)
		if not rect.has_area() or hit != i: return "Direct Connect hit %s returned %s" % [tag, str(hit)]
	if panel.controls[4].drawn: return "Unexpected password glyphs on fresh private trial"
	if not session.probe_direct_click("ipeditbox"): return "Direct Connect address pick failed"
	Keyboard._key(window,KEY_A,0,true)
	var initial: String = dialog.address()
	Keyboard._key(window,KEY_UNKNOWN,0x1f9ea)
	if not dialog.is_visible_in_tree() or dialog.address() != initial:
		return "CX replaced address content after an unrepresentable character"
	Keyboard._key(window,KEY_X,120)
	if dialog.address() != "x": return "CX address selection or replacement failed"
	Keyboard._key(window,KEY_BACKSPACE)
	if not dialog.address().is_empty(): return "CX address backspace failed"
	if not session.probe_direct_click("passwordeditbox"): return "CX password focus failed"
	Keyboard._key(window,KEY_Z,122)
	var edit := await _browser_panel(session, dialog, false, [], panel)
	if edit.is_empty(): return "Direct Connect did not present the active editor"
	# Only report control state. Keep the field value and glyph count private.
	if edit.focus != 4 or not edit.masked or not edit.controls[4].drawn:
		return "CX password font or edit admission failed list=%s view=%d/%d presents=%d/%d focus=%d masked=%s visible=%s drawn=%s" % [
			from_list, view, edit.view, panel.presents, edit.presents, edit.focus, edit.masked,
			edit.controls[4].visible, edit.controls[4].drawn]
	Keyboard._key(window,KEY_TAB)
	var next := await _browser_panel(session, dialog, false, [], edit)
	if next.is_empty(): return "Direct Connect did not present the tab change"
	if next.focus != 3 or not next.controls[4].drawn or not next.masked: return "CX password glyph or field navigation failed"
	# Release on a different control, with no submission.
	Pointer._button(window, dialog.bounds("cancelbutton").get_center(), true)
	Pointer._button(window, dialog.bounds("xbutton").get_center(), false)
	if not dialog.is_visible_in_tree() or dialog.view != view: return "Direct Connect accepted an unmatched release"
	var proof := {"view":view,"role":panel.role,"hits":5,"issued":panel.issued,"masked":next.masked,"glyphs":next.controls[4].drawn,
		"presents":[panel.presents,edit.presents,next.presents],
		"fields":true,"legacyIdle":true,"cancelled":true}
	session.report.pre_main_check["listDirect" if from_list else "direct"] = proof
	return ""

static func check_list_direct(session) -> String:
	var browser = session.server_browser
	var page = browser.native_browser
	var window: Window = session.root
	var view: int = session.report.pre_main_check.direct.view
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_pick",view,0,0)
	if not stale is String or not "Stale" in stale: return "Retired Multiplayer Direct Connect still accepted input"
	session.report.pre_main_check.serverLists = []
	if not await _list_presented(session,"Internet"): return "CX Internet page not presented"
	var profiles:=await _login_window(session,page,21)
	if not profiles.is_empty(): return profiles
	var inputs := await _internet_inputs(session)
	if not inputs.is_empty(): return inputs
	for attempt in 3:
		var old: int = page.view
		if not _list_click(session,10): return "Browser tab Direct Connect unavailable"
		if not await session.await_direct_dialog(): return "Browser tab did not present CX Direct Connect"
		if browser.direct_dialog.view<=old or not _retired_browser(old): return "Direct Connect left the list active"
		view = browser.direct_dialog.view
		if attempt == 0:
			var issue := await check_direct(session,true)
			if not issue.is_empty(): return issue
			if not session.probe_direct_click("xbutton"): return "Browser tab X button failed"
		elif attempt == 1:
			Keyboard._key(window,KEY_ESCAPE)
		else:
			# This suffix is zero after the original unsigned 16-bit conversion.
			# Only exercise a locally rejected endpoint, never a real connection.
			var invalid := "127.0.0.1:65536"
			Keyboard._key(window,KEY_A,0,true)
			for i in invalid.length(): Keyboard._key(window,KEY_UNKNOWN,invalid.unicode_at(i))
			if browser.direct_dialog.address() != invalid or preload("res://systems/native_data/connection_dialog_layout.gd").endpoint(invalid).port != 0:
				return "Expected a locally rejected address"
			Keyboard._key(window,KEY_ENTER)
			var notice := await _notice(session, browser, 0, view, Vector2i.ZERO)
			if notice.is_empty(): return "Invalid port did not reach and retire the standalone CX notice"
			view = int(notice.view)
			session.report.pre_main_check.listDirect.notice = notice
			session.report.pre_main_check.listDirect.invalidPort = true
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if browser.direct_dialog.visible or not await _list_presented(session,"Internet",view):
			return "Direct Connect did not release to the browser tab on attempt " + str(attempt)
	var problem := await _protected_history(session)
	if not problem.is_empty(): return problem
	return await _server_details(session)

static func _list_presented(session, tab: String, retired := -1) -> bool:
	var browser = session.server_browser
	var page = browser.native_browser
	var role := 8 + ["Internet","History","Favorites"].find(tab)
	var labels := [0,1,2,3,4,5,6,7,8,9,10,11,12,13,21]
	if role == 8: labels.append_array([14,20,23,24,25,26,27])
	var panel := await _browser_panel(session,page,false,labels)
	if panel.is_empty() or panel.role!=role or panel.model.to_lower()!="pnl_srv_lst" or panel.page<=0 \
			or page.active_tab!=tab or page.scope!=[browser.connection,browser.view_id] \
			or browser.modal_active or _has_browser_widgets(browser): return false
	var state: Dictionary = session._alloy_renderer.stats()
	if state.preMain!=null or state.catalog==null or not session.root.transparent_bg or state.mainGate or state.inModule: return false
	if retired>0 and (panel.view<=retired or state.preBrowserRetired!=retired or not _retired_browser(retired)): return false
	if not panel.rows is Array or panel.rows.size()!=(3 if role==8 else 1): return false
	var servers: Dictionary = panel.rows[0]
	if servers.count!=browser.state.rows.size() or servers.columns.size()!=6 or servers.rail==null: return false
	var selected := -1
	for i in browser.state.rows.size():
		if browser.state.rows[i].get("selected",false): selected=i
	if servers.selected!=selected or selected>=0 and servers.highlight<=0: return false
	var name_column: Dictionary=servers.columns[0]
	var on_screen: bool=selected>=name_column.first and selected<name_column.first+name_column.visible
	if servers.attached!=int(on_screen) or (servers.count>0 and not servers.clipped): return false
	var drawn := 0
	for column in servers.columns:
		if column.text<=0: return false
		if column.vertices>0: drawn+=1
	if servers.count>0 and drawn<3: return false
	if role==8 and (panel.rows[1].count!=page.game_types.size()+1 or panel.rows[1].columns[0].vertices<=0): return false
	var sample := {"role":role,"view":panel.view,"scene":panel.scene,"issued":panel.issued,"model":panel.model.to_lower(),
		"labels":labels.size(),"count":servers.count,"columns":drawn,"selected":selected,"highlight":servers.highlight,"attached":servers.attached,
		"retired":retired,"types":panel.rows[1].count if role==8 else 0,"legacyIdle":true}
	session.report.pre_main_check.serverLists.append(sample)
	return true

static func _list_click(session, slot: int, twice := false) -> bool:
	var page = session.server_browser.native_browser
	if not page.is_visible_in_tree(): return false
	var window: Window = session.root
	var rect: Rect2 = page.slot_bounds(slot)
	if not rect.is_finite() or not rect.has_area(): return false
	var at := rect.get_center()
	if page.pick(at)!=slot: return false
	var press := InputEventMouseButton.new()
	press.position = at
	press.global_position = at
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	press.double_click = twice
	window.push_input(press, true)
	Pointer._button(window, at, false)
	return true

static func _list_tab(session, tag: String, tab: String) -> bool:
	var browser = session.server_browser
	var page = browser.native_browser
	var old: int = browser.view_id
	var previous: int = page.view
	if not _list_click(session,["tab0","tab2","tab3"].find(tag)): return false
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await session.process_frame
		if browser.view_id > old and browser.state.get("tab") == tab and not browser.state.get("busy",true) \
				and page.active_tab == tab and page.is_visible_in_tree():
			return await _list_presented(session,tab,previous)
	return false

static func _after_browser_command(session, tab: String, old: int) -> bool:
	var browser = session.server_browser
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await session.process_frame
		if browser.view_id>old and not browser.state.get("busy",true) and browser.selection_pending.is_empty() \
				and browser.native_browser.is_visible_in_tree():
			return await _list_presented(session,tab)
	return false

# Opt-in, offline MenuCheck only. Read the interior of this focused test
# window and retain counts only. A visible HWND alone does not prove that
# the compositor kept the last menu image while the catalog was absent.
static func _menu_sample(window: Window, bounds: Rect2i) -> Image:
	if not window.has_focus() or not window.transparent_bg or window.mode != Window.MODE_WINDOWED \
			or Rect2i(window.position, window.size) != bounds: return null
	var interior := bounds.grow(-mini(bounds.size.x, bounds.size.y) / 8)
	var image := DisplayServer.screen_get_image_rect(interior)
	if image == null or image.get_size() != interior.size or not window.has_focus() \
			or Rect2i(window.position, window.size) != bounds: return null
	image.resize(64, 40, Image.INTERPOLATE_BILINEAR)
	return image

static func _gear_sample(session, page: String, count: int) -> bool:
	for i in 60:
		await RenderingServer.frame_post_draw
		if session.closing or session.render_menu.pregame.page != page: return false
		var state: Dictionary = session._alloy_renderer.stats()
		if state.faults or not state.surfaceAligned or not state.surfaceVisible or not state.mainGate \
				or state.inModule or not state.get("preMainSkin") is Dictionary: return false
		if state.preMainSkin.count == count:
			var panel: Dictionary = state.preMainSettings
			var opened := count % 2 == 0
			return panel.open == opened and panel.keyboard == opened and panel.backdrop == opened
	return false

static func _held_pixels(before: Image, held: Image) -> int:
	if before == null or held == null or before.get_size() != held.get_size(): return -1
	var lightest := 0.0
	var darkest := 1.0
	var matched := 0
	for y in before.get_height():
		for x in before.get_width():
			var original := before.get_pixel(x, y)
			var current := held.get_pixel(x, y)
			lightest = maxf(lightest, original.get_luminance())
			darkest = minf(darkest, original.get_luminance())
			if maxf(absf(original.r - current.r), maxf(absf(original.g - current.g), absf(original.b - current.b))) < 0.04:
				matched += 1
	return matched if lightest - darkest > 0.2 else -1

# A minimized client cannot reveal a desktop flash when its page changes.
# Repeat the held handoff on the repaired store, keeping the window visible
# through the first new CX draw and a real hit on its Cancel control.
static func _visible_replacement(session, bounds: Rect2i, before: Dictionary, view: int, baseline: Image, matches: Array) -> String:
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var browser = session.server_browser
	session.send({"kind":"menu-check-replace"})
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		if session.closing or not browser.wanted or browser.opening_failed:
			return "Repaired browser left the visible replacement"
		var state: Dictionary = renderer.stats()
		if state.faults or not state.surfaceVisible or not state.surfaceAligned or state.surfaceHides != before.surfaceHides:
			return "Visible browser replacement withdrew its surface"
		var image := _menu_sample(window, bounds)
		if image == null: return "Lost focus or bounds during visible replacement"
		var same := _held_pixels(baseline, image)
		if state.presents == before.presents:
			if renderer.local_input_ready() or same < 64 * 40 * 0.95:
				return "Held Main changed before the repaired browser drew"
			continue
		if _held_pixels(image, image) < 0: return "Blank image during visible replacement"
		if not renderer.local_input_ready() or same == 64 * 40: continue
		var profile: bool = browser.profile_dialog.is_visible_in_tree()
		var page = browser.profile_dialog if profile else browser.entry_menu
		var panel: Variant = state.preBrowser if profile else state.preMain
		if not page.is_visible_in_tree() or not page.presented or not panel is Dictionary \
				or panel.view != page.view or panel.view <= view or panel.issued <= 0 or browser.view_id < 0: continue
		var box: Rect2 = page.bounds("cancelbutton")
		if not box.has_area(): return "No visible browser Cancel control"
		var slot: int = page.pick(box.get_center())
		if slot != (1 if profile else 5):
			return "Repaired browser refused CX Cancel pick"
		session.report.pre_main_check.replacementDisplay = {"matched":matches, "view":view,
			"before":before.presents, "after":state.presents, "hides":state.surfaceHides - before.surfaceHides,
			"owner":panel.view, "same":same, "slot":slot, "profile":profile}
		return ""
	return "No visible browser replacement with a live CX hit"

static func _pending_display(session, ui, minimize: bool) -> String:
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var browser = session.server_browser
	# Let the returning Main replace the list before sampling its artwork.
	for i in 2: await RenderingServer.frame_post_draw
	if session.closing or not ui.main.is_visible_in_tree() or not renderer.local_input_ready():
		return "Missing active Main before pending browser check"
	var view: int = ui.main.view
	var bounds := Rect2i(window.position, window.size)
	var start: Dictionary = renderer.stats()
	if not start.surfaceAligned or not start.surfaceVisible or start.faults or start.presents <= 0:
		return "Main has no aligned presentation"
	var baseline := _menu_sample(window, bounds)
	if baseline == null: return "No focused Main sample"
	if not session.probe_pre_main_click(ui, "multibutton") or not browser.wanted or browser.view_id >= 0 \
			or ui.wanted or ui.main.button_admitted("multibutton"):
		return "Multiplayer did not revoke Main while opening"
	var matches := []
	for i in 2:
		await RenderingServer.frame_post_draw
		if session.closing: return "Closed while waiting for Multiplayer"
		var state: Dictionary = renderer.stats()
		if not browser.wanted or browser.view_id >= 0 or browser.opening_failed or state.presents != start.presents \
				or state.surfaceHides != start.surfaceHides or not state.surfaceAligned or not state.surfaceVisible \
				or state.preMainRetired != view or state.preMain != null or state.catalog != null or renderer.local_input_ready():
			return "Browser wait lost the held image or retained menu ownership"
		var count := _held_pixels(baseline, _menu_sample(window, bounds))
		if count < 64 * 40 * 0.95: return "Main changed during catalog release (%d of 2560 matched)" % count
		matches.append(count)
	var stale: Variant = ClassDB.class_call_static(Main.BACKEND, &"pre_main_pick", view, 0, 0)
	if not stale is String or "Stale pregame menu owner" not in stale: return "Retired Main accepted a pick"
	if not minimize:
		return await _visible_replacement(session, bounds, start, view, baseline, matches)
	# No owner exists to draw or hide a new page. Exercise this gap before
	# the isolated invalid-store response brings up the real error dialog.
	window.mode = Window.MODE_MINIMIZED
	var hidden := false
	var deadline := Time.get_ticks_msec() + 4000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await session.process_frame
		if session.closing: break
		var state: Dictionary = renderer.stats()
		if state.presents != start.presents or state.faults or browser.opening_failed: break
		if window.mode == Window.MODE_MINIMIZED and not state.surfaceVisible and not state.surfaceAligned \
				and state.surfaceHides == start.surfaceHides + 1 and not window.transparent_bg and not renderer.window_accepts_input():
			hidden = true
			break
	if session.closing: return "Closed while minimized"
	window.mode = Window.MODE_WINDOWED
	if not hidden: return "Did not withdraw the held image during pending minimize"
	if not window.has_focus(): window.grab_focus()
	var released := false
	deadline = Time.get_ticks_msec() + 5000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await session.process_frame
		if session.closing: break
		var state: Dictionary = renderer.stats()
		if state.faults or state.surfaceHides != start.surfaceHides + 1: break
		if state.presents == start.presents:
			if state.surfaceVisible or window.transparent_bg or renderer.local_input_ready(): break
			if not released and window.mode == Window.MODE_WINDOWED and window.has_focus() \
					and Rect2i(window.position, window.size) == bounds and not browser.opening_failed:
				# process_frame precedes the late renderer tick. Keep the reply
				# held until that tick has seen the restored window twice.
				for i in 2:
					await RenderingServer.frame_post_draw
					if session.closing: return "Closed while restoring pending browser"
					var waiting: Dictionary = renderer.stats()
					if waiting.presents != start.presents or waiting.faults or waiting.surfaceVisible \
							or waiting.surfaceAligned or waiting.surfaceHides != start.surfaceHides + 1 \
							or waiting.preMain != null or waiting.catalog != null or waiting.preMainRetired != view \
							or window.transparent_bg or renderer.local_input_ready() or not window.has_focus() \
							or window.mode != Window.MODE_WINDOWED or Rect2i(window.position, window.size) != bounds \
							or not browser.wanted or browser.opening_failed or browser.view_id >= 0:
						return "Restored window reused the retired menu before the browser reply"
				session.send({"kind":"menu-check-restored"})
				released = true
			continue
		if released and state.presents > start.presents and browser.opening_failed \
				and browser.profile_dialog.notice.is_visible_in_tree() and renderer.local_input_ready() \
				and state.surfaceAligned and state.surfaceVisible and Rect2i(window.position, window.size) == bounds:
			session.report.pre_main_check.pendingDisplay = {"matched":matches, "view":view,
				"before":start.presents, "restored":state.presents, "hides":state.surfaceHides - start.surfaceHides}
			return ""
	return "Restored browser did not present a fresh CX notice"

static func check_open_failure(session,ui) -> String:
	var browser=session.server_browser
	if not _list_click(session,12): return "List Back unavailable"
	var deadline := Time.get_ticks_msec()+10000
	while not session.closing and Time.get_ticks_msec()<deadline and not browser.entry_menu.button_admitted("cancelbutton"):
		await session.process_frame
	if not session.probe_pre_main_click(browser,"cancelbutton"): return "Multiplayer Cancel unavailable"
	if not await session.await_pregame_page(ui,ui.main,"main"): return "List did not retire to Main"
	var display_check := OS.get_environment("NWNANALOG_ALLOY_PRE_MAIN_DISPLAY_CHECK") == "1"
	if display_check:
		var problem := await _pending_display(session, ui, true)
		if not problem.is_empty(): return problem
		deadline = Time.get_ticks_msec() + 10000
	elif not session.probe_pre_main_click(ui,"multibutton"): return "Could not reopen Multiplayer"
	var dialog=browser.profile_dialog.notice
	while not session.closing and Time.get_ticks_msec()<deadline and not dialog.visible:
		await session.process_frame
	if not browser.opening_failed or browser.view_id>=0 or not browser.profile_dialog.external_notice \
			or not browser.modal_active or browser.native_browser.visible or browser.entry_menu.visible:
		return "Rejected store left the opening without an exclusive CX notice"
	var panel:=await _browser_panel(session,dialog,false,[0,1])
	if panel.is_empty() or panel.role!=4 or panel.model.to_lower()!="pnl_util_ok" or not session.probe_browser_click(dialog,"okbutton",0):
		return "Failed opening did not draw or accept OK"
	if not await session.await_pregame_page(ui,ui.main,"main") or browser.wanted or browser.opening_failed \
			or dialog.visible or browser.modal_active or not _retired_browser(panel.view):
		return "Failed opening retained its notice or did not restore Main"
	if display_check:
		var retry := await _pending_display(session, ui, false)
		if not retry.is_empty(): return retry
	elif not session.probe_pre_main_click(ui,"multibutton"): return "Could not retry Multiplayer"
	while not session.closing and Time.get_ticks_msec()<deadline and not browser.opening_failed:
		if browser.view_id>=0 and (browser.entry_menu.is_visible_in_tree() or browser.profile_dialog.is_visible_in_tree()): break
		await session.process_frame
	if browser.view_id<0 or browser.opening_failed or not browser.wanted or dialog.visible or not _retired_browser(panel.view) \
			or not (browser.entry_menu.is_visible_in_tree() or browser.profile_dialog.is_visible_in_tree()):
		return "Opening a repaired store did not present a fresh CX page"
	session.report.pre_main_check.openingFailure={"view":panel.view,"issued":panel.issued,"returned":true,"retired":true,"reopened":true}
	return ""

static func _internet_inputs(session) -> String:
	var browser = session.server_browser
	var page = browser.native_browser
	var proof := {"sort":false,"types":false,"visibility":false,"disabled":false,"keyboard":false,"scroll":false}
	session.report.pre_main_check.listInput=proof
	var old: int=browser.view_id
	if not _list_click(session,3): return "Name header could not be picked"
	# The service hasn't yet acknowledged sorting. Back remains live during
	# this request, but its press belongs to the previous browser receipt.
	var back: Vector2=page.slot_bounds(12).get_center()
	Pointer._button(session.root,back,true)
	if page._held!=12: return "Back press not captured during sort"
	if not await _after_browser_command(session,"Internet",old) \
			or int(browser.state.sourceSort.header)!=0: return "Name header did not reach the browser service"
	Pointer._button(session.root,back,false)
	if not page.is_current() or page._held!=-1: return "Back accepted an old press after sorting"
	proof.retiredPress=true
	proof.sort=true
	for slot in [301,300]:
		old=browser.view_id
		if not _list_click(session,slot) or not await _after_browser_command(session,"Internet",old):
			return "Could not select an installed game type in CX"
		if (slot==301 and browser.state.gameType!=0) or (slot==300 and browser.state.gameType!=null): return "Unexpected game type"
	proof.types=true
	for admitted in [false,true]:
		old=browser.view_id
		if not _list_click(session,17) or not await _after_browser_command(session,"Internet",old) \
				or browser.state.filters.password!=admitted: return "Password visibility toggle failed"
		var panel: Dictionary=session._alloy_renderer.stats().preBrowser
		if bool(int(panel.checks) & 4)==admitted: return "Visibility check did not reach CX"
	proof.visibility=true
	if not page.is_current(): return "Internet page lost input"
	return ""

static func _history_inputs(session) -> String:
	var browser=session.server_browser
	var page=browser.native_browser
	var window: Window=session.root
	var proof: Dictionary=session.report.pre_main_check.listInput
	var old: int=browser.view_id
	# Only row zero is permitted. Selection alone never grants Connect.
	if not _list_click(session,101) or not await _after_browser_command(session,"History",old): return "Second History row not selectable"
	var panel: Dictionary=session._alloy_renderer.stats().preBrowser
	var selection: int=panel.rows[0].highlight
	if not browser.state.rows.any(func(row): return str(row.serverName).length()==256):
		return "Missing long History row"
	if selection<=0 or not str(browser.state.rows[1].serverName).ends_with("🧪") or browser.state.rows[1].moduleName!="Archive 🧪":
		return "History did not preserve the supplied metadata"
	if browser.selected!=1 or browser.state.rows[1].allowed or int(panel.enabled)&((1<<9)|(1<<11)):
		return "Unavailable History entry enabled Connect or Details"
	Keyboard._key(window,KEY_ENTER)
	await RenderingServer.frame_post_draw
	if not page.is_current() or browser.join_handoff_pending or browser.details_wanted or browser.password_dialog.visible:
		return "Ineligible History entry activated"
	proof.disabled=true
	for dir in [KEY_DOWN,KEY_UP]:
		old=browser.view_id
		Keyboard._key(window,dir)
		if not await _after_browser_command(session,"History",old) or browser.selected!=(2 if dir==KEY_DOWN else 1):
			return "History arrow did not follow the selected CX row"
		panel=session._alloy_renderer.stats().preBrowser
		if panel.rows[0].highlight!=selection or panel.rows[0].attached!=1:
			return "History replaced the page selection or lost its CX line"
	proof.keyboard=true
	proof.pageSelection=true
	var target: Rect2=page.slot_bounds(102)
	if not target.has_area(): return "No History wheel target"
	for wheel in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
		Pointer._button(window,target.get_center(),true,wheel)
		Pointer._button(window,target.get_center(),false,wheel)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		panel=session._alloy_renderer.stats().preBrowser
		var rows: Dictionary=panel.rows[0]
		if rows.count!=40 or rows.selected!=1 or rows.total<=rows.viewport or rows.rail==null:
			return "History rows or scroll bounds lost"
		if (wheel==MOUSE_BUTTON_WHEEL_DOWN and rows.top<=0) or (wheel==MOUSE_BUTTON_WHEEL_UP and rows.top!=0):
			return "History wheel did not move the native documents"
	proof.scroll=true
	for slot in [42,41]:
		if not _list_click(session,slot): return "Unpickable History arrow " + str(slot)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var rows: Dictionary=session._alloy_renderer.stats().preBrowser.rows[0]
		if rows.top!=(rows.step if slot==42 else 0) or rows.selected!=1 or rows.attached!=1:
			return "History arrow lost scroll position or row attachment"
	proof.arrows=true
	return ""

static func _protected_history(session) -> String:
	# Only the first of the trial History rows is eligible. No join is allowed.
	var browser = session.server_browser
	var window: Window = session.root
	var page = browser.native_browser
	var dialog = browser.password_dialog
	if _has_browser_widgets(browser): return "Godot controls installed during CX password entry"
	if not await _list_tab(session, "tab2", "History"): return "History page not reached"
	if browser.state.rows.size()!=40: return "Missing private History rows"
	var inputs := await _history_inputs(session)
	if not inputs.is_empty(): return inputs
	var row: Dictionary = browser.state.rows[0]
	if row.host != "127.0.0.1" or row.port != 5121 or not row.get("passwordRequired",false) or not row.allowed:
		return "Expected a permitted protected loopback entry"
	var request: int = browser.view_id
	if not _list_click(session,100): return "History row not selectable"
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline and (browser.view_id == request or not browser.selection_pending.is_empty()):
		await session.process_frame
	var ack: Variant = browser.state.get("selectionAck")
	if not ack is Dictionary or ack.requestViewId != request or ack.host != row.host or ack.port != row.port \
			or browser.selected != row.entryId or dialog.visible: return "History selection not acknowledged"
	if not await _list_presented(session,"History"): return "CX History selection lost"
	var samples := []
	var view: int = session.report.pre_main_check.listDirect.notice.view
	for attempt in 2:
		await RenderingServer.frame_post_draw
		if attempt == 0:
			if not _list_click(session,11): return "Protected Connect not enabled"
		elif not _list_click(session,100,true): return "History activation not enabled"
		var panel := await _browser_panel(session,dialog,false,[0,1,5])
		if panel.is_empty() or panel.view <= view or panel.role != 5 or panel.focus != 4 or not panel.masked \
				or not panel.blankOnOpen or panel.model.to_lower() != "pnl_util_ok_save" or panel.controls.size() != 4 \
				or not browser.modal_active or page.visible or not dialog.is_current():
			return "Protected CX panel, mask, cleared document or input owner missing on visit " + str(attempt)
		view = panel.view
		if not session.probe_browser_click(dialog,"passwordeditbox",4): return "Protected edit not pickable"
		var ok: Rect2 = dialog.bounds("okbutton")
		if not ok.has_area() or dialog.pick(ok.get_center()) != 0: return "Protected OK not pickable"
		if attempt == 0:
			Keyboard._key(window,KEY_Z,122)
			Keyboard._key(window,KEY_UNKNOWN,0x1f9ea)
			Keyboard._key(window,KEY_DELETE)
			# The rejected character must block submission even after a no-op delete.
			if not session.probe_browser_click(dialog,"okbutton",0) or not dialog.is_current():
				return "Rejected edit allowed submission"
			var edited := await _browser_panel(session,dialog,false,[0,1,4,5])
			if edited.is_empty() or not edited.masked or edited.focus != 4: return "Masked edit did not reach CX"
			Keyboard._key(window,KEY_ESCAPE)
		else:
			# Exercise insertion and replacement without using the desktop clipboard.
			var full: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_input",view,"insert","Z".repeat(255),0,0)
			if not full is Array or not full.is_empty(): return "Masked input at the limit failed"
			var refused: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_input",view,"insert","Z",0,0)
			if refused != "input_limit": return "Masked overflow not refused"
			Keyboard._key(window,KEY_A,0,true)
			var replaced: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_input",view,"insert","Z",0,0)
			if not replaced is Array or not replaced.is_empty(): return "Replacing a full selection failed"
			if not session.probe_browser_click(dialog,"cancelbutton",1): return "Protected Cancel did not receive input"
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if dialog.visible or browser.password_entry!=-1 or browser.join_handoff_pending \
				or not await _list_presented(session,"History",view):
			return "Protected prompt did not release to History"
		samples.append({"view":view,"role":panel.role,"scene":panel.scene,"issued":panel.issued,"model":panel.model.to_lower(),
			"blank":panel.blankOnOpen,"masked":panel.masked,"legacyIdle":true,"stale":true,"via":"cancel" if attempt else "escape"})
	if not await _list_tab(session, "tab0", "Internet"): return "Could not return from History"
	session.report.pre_main_check.protectedHistory = {"ack":true,"rejected":true,"limit":true,"visits":samples}
	return ""

static func _server_details(session) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_DETAILS_CHECK") != "1": return ""
	var browser = session.server_browser
	var page = browser.native_browser
	var dialog = browser.details_dialog
	var window: Window = session.root
	if not await _list_tab(session, "tab3", "Favorites"): return "Favorites page not reached"
	if browser.state.rows.size() != 1: return "Missing private Details row"
	var row: Dictionary = browser.state.rows[0]
	if row.host != "127.0.0.1" or row.port != 5135 or not row.allowed: return "Wrong Details endpoint"
	var origin: int = browser.view_id
	if not _list_click(session,100): return "Favorites row not selectable"
	var deadline := Time.get_ticks_msec()+10000
	while not session.closing and Time.get_ticks_msec()<deadline and (browser.view_id==origin or not browser.selection_pending.is_empty()):
		await session.process_frame
	var ack: Variant = browser.state.get("selectionAck")
	if not ack is Dictionary or ack.requestViewId != origin or ack.host != row.host or ack.port != row.port or browser.selected != row.entryId:
		return "Favorites selection not acknowledged"
	await RenderingServer.frame_post_draw
	origin = browser.view_id
	if not await _list_presented(session,"Favorites"): return "CX Favorite selection lost"
	if not _list_click(session,9): return "Server Details is not enabled"
	deadline = Time.get_ticks_msec()+15000
	while not session.closing and Time.get_ticks_msec()<deadline and (browser.view_id==origin or browser.state.get("busy",true)):
		await session.process_frame
	var data: Variant = browser.state.get("details")
	if not data is Dictionary or not data.get("extendedReceived",false) or not data.get("passwordRequired",false) \
			or data.get("host") != row.host or data.get("port") != row.port or data.get("moduleName") != "DensePerf" \
			or data.get("serverName") != "DensePerf Renderer Trial" or not data.get("allowLocalVaultCharacters",false):
		return "Expected extended protected DensePerf metadata"
	# DensePerf discloses every installed value except optional sync availability.
	var required := [0,1,2,3,4,5,6,7,8,9,10,11,12,14,21]
	required.append_array(range(23,41))
	var panel := await _browser_panel(session,dialog,false,required)
	if panel.is_empty():
		var observed: Variant = session._alloy_renderer.stats().get("preBrowser")
		var missing: Array = required.duplicate()
		if observed is Dictionary and observed.role == 6:
			for item in observed.controls:
				if item.drawn: missing.erase(int(item.slot))
		return "Details submission failed. Visible %s, presented %s, missing slots %s" % [dialog.visible, dialog.presented, missing]
	if _has_browser_widgets(browser): return "Godot controls installed during CX server details"
	if panel.role != 6 or panel.model.to_lower() != "pnl_chr_genm" or not dialog.is_current() \
			or page.visible or not browser.modal_active or not browser.details_wanted:
		return "Unexpected Details input owner"
	var proof := {"role":panel.role,"model":panel.model.to_lower(),"scene":panel.scene,"issued":panel.issued,
		"labels":0,"fields":0,"legacyIdle":true,"enabled":panel.enabled,"checks":panel.checks}
	session.report.pre_main_check.serverDetails = proof
	var flags := 0
	var bits := ["pauseAndPlay","passwordRequired","onePartyOnly","itemLevelRestrictions","enforceLegalCharacters","allowLocalVaultCharacters"]
	for i in bits.size():
		if data.get(bits[i],false): flags |= 1 << i
	if int(panel.checks)!=flags or panel.enabled!=3: return "Details check or navigation bits do not match the disclosed state"
	for control in panel.controls:
		var slot := int(control.slot)
		if slot>=23 and slot<=40 and control.drawn: proof.labels += 1
		if slot>=4 and slot<=14 and control.drawn: proof.fields += 1
		if slot in [2,3] and control.clip!="disabled": return "Single-row Details navigation not disabled"
		if slot>=15 and slot<=20 and control.clip!=("checkedup" if flags & (1 << (slot-15)) else "uncheckedup"):
			return "Details check clip did not follow the server flag"
	if proof.labels!=18 or proof.fields<10 or panel.description.vertices<=0 or panel.description.rail == null:
		return "Details caption, body or scrollbar submission missing"
	var body: Rect2 = dialog.bounds("desceditbox")
	if not body.has_area() or dialog.pick(body.get_center()) != 21: return "Details description hit lost"
	proof.body = panel.description.vertices
	proof.rail = panel.description.rail.bar
	if proof.rail<=0: return "Details scrollbar has no owner"
	var shown: int = panel.view
	for button in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		Pointer._button(window,body.get_center(),true,button)
		Pointer._button(window,body.get_center(),false,button)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var scrolled: Variant = session._alloy_renderer.stats().preBrowser
		if not scrolled is Dictionary or scrolled.view!=shown or scrolled.description.rail.bar!=proof.rail \
				or scrolled.description.top<0 or scrolled.description.top>maxf(0,scrolled.description.total-scrolled.description.viewport):
			return "Description wheel left the current CX document"
		if button==MOUSE_BUTTON_WHEEL_UP and scrolled.description.top!=0: return "Description did not return to its first line"
	proof.wheel = true
	var first: int = panel.view
	var current: int = browser.view_id
	for tag in ["nextbutton","prevbutton"]:
		var at: Vector2 = dialog.bounds(tag).get_center()
		Pointer._button(window,at,true)
		Pointer._button(window,at,false)
		await RenderingServer.frame_post_draw
		if not dialog.is_current() or dialog.view!=first or browser.state.busy or browser.view_id!=current:
			return "Disabled navigation changed the selected server"
	proof.disabled = true
	Pointer._button(window,dialog.bounds("connectbutton").get_center(),true)
	Pointer._button(window,dialog.bounds("closebutton").get_center(),false)
	if not dialog.is_current() or browser.password_dialog.visible: return "Unmatched Details release activated"
	if not session.probe_browser_click(dialog,"connectbutton",1): return "Details Connect pick failed"
	var child := await _browser_panel(session,browser.password_dialog,false,[0,1,5])
	if child.is_empty() or child.role!=5 or not child.masked or not child.blankOnOpen or dialog.visible \
			or not _retired_browser(first) or browser.password_entry!=row.entryId or browser.view_id!=current:
		return "Details did not transfer the selected protected endpoint"
	proof.protected = true
	if not session.probe_browser_click(browser.password_dialog,"cancelbutton",1): return "Nested protected prompt Cancel failed"
	var restored := await _browser_panel(session,dialog,false,required)
	if restored.is_empty() or restored.view<=child.view or restored.scene==panel.scene or not _retired_browser(child.view) \
			or restored.checks!=panel.checks or browser.password_entry!=-1 or browser.view_id!=current or page.visible:
		return "Details lost the selected endpoint after Cancel"
	proof.restored = true
	proof.ordered = first < child.view and child.view < restored.view
	if not session.probe_browser_click(dialog,"closebutton",0): return "Details close pick failed"
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if browser.details_wanted or not await _list_presented(session,"Favorites",restored.view):
		return "Details failed to retire to its Favorites row"
	proof.retired = true
	if not await _list_tab(session,"tab0","Internet"): return "Could not return from Favorites"
	return ""

static func check_filters(session) -> String:
	var browser = session.server_browser
	var page = browser.native_browser
	var dialog = browser.filter_dialog
	var window: Window = session.root
	var previous := -1
	var before: int = browser.view_id
	var draft := {"hideEmpty":true, "hideFull":true, "module":"DensePerf"}
	var initial := {"hideEmpty":false, "hideFull":false, "module":""}
	if browser.state.get("advancedFilters") != initial: return "Expected fresh filters for this trial"
	var proof := {}
	var labels := [0,1,6,7,9,10]
	for attempt in 4:
		if attempt > 0:
			await RenderingServer.frame_post_draw
			if not _list_click(session,14): return "Internet filters button unavailable"
		var panel := await _browser_panel(session,dialog,false,labels)
		if panel.is_empty() or panel.role!=7 or panel.focus!=3 or panel.view<=previous or panel.model.to_lower()!="pnl_opt_gen" \
				or not dialog.is_current() or page.visible or not browser.modal_active:
			return "CX filters owner or captions missing on visit " + str(attempt)
		previous = panel.view
		if attempt == 0:
			proof = {"role":panel.role,"model":panel.model.to_lower(),"labels":labels.size(),"issued":panel.issued,"legacyIdle":true}
			session.report.pre_main_check.filters = proof
		var stored := attempt==3
		if panel.checks!=(3 if stored else 0) or dialog.module_text()!=("DensePerf" if stored else ""):
			return "Wrong stored filter in the CX document"
		if not session.probe_browser_click(dialog,"moduleedit",3): return "Module filter field hit failed"
		if attempt==1:
			var insert: Variant = ClassDB.class_call_static(&"NwnAlloy",&"pre_browser_input",previous,"insert","Z".repeat(1024),0,0)
			if not insert is Array or dialog.module_text().length()!=1024: return "CX module filter input at the limit failed"
			Keyboard._key(window,KEY_Z,122)
			if dialog.module_text().length()!=1024 or not dialog.is_current(): return "Overflow altered the module draft"
			Keyboard._key(window,KEY_A,0,true)
			Keyboard._key(window,KEY_UNKNOWN,0x1f9ea)
			if dialog.module_text().length()!=1024: return "Rejected input cleared a module selection"
			Keyboard._key(window,KEY_ENTER)
			if not dialog.is_current(): return "Rejected input submitted an incomplete filter"
			proof.limit = true
			Keyboard._key(window,KEY_ESCAPE)
			proof.escape = true
		elif stored:
			proof.reopened = true
			Keyboard._key(window,KEY_A,0,true)
			Keyboard._key(window,KEY_BACKSPACE)
			if not dialog.module_text().is_empty() or not session.probe_browser_click(dialog,"xbutton",2):
				return "Filter X or edit replacement failed"
			proof.x = true
		else:
			var module := "DensePerf" if attempt==2 else "discard"
			for i in module.length(): Keyboard._key(window,KEY_UNKNOWN,module.unicode_at(i))
			if dialog.module_text()!=module: return "CX module filter editor dropped input"
			if not session.probe_browser_click(dialog,"havepeoplebox",4) or not session.probe_browser_click(dialog,"notfullbox",5):
				return "Filter checkbox hits failed"
			var edited := await _browser_panel(session,dialog,false,[3])
			if edited.is_empty() or edited.checks!=3: return "Both filter values did not reach the installed checks"
			for control in edited.controls:
				if control.slot in [4,5] and not str(control.clip).begins_with("checked"):
					return "CX checkbox clip remained unchecked"
			proof.editor = true
			if attempt==0:
				if not session.probe_browser_click(dialog,"cancelbutton",1): return "Filters cancel button unavailable"
				proof.cancel = true
			else:
				if not session.probe_browser_click(dialog,"okbutton",0): return "Filters OK unavailable"
				var deadline := Time.get_ticks_msec()+10000
				while not session.closing and Time.get_ticks_msec()<deadline and (browser.view_id<=before or browser.filter_pending or browser.state.get("busy",true)):
					await session.process_frame
				if browser.view_id<=before or browser.filter_pending or browser.state.get("advancedFilters")!=draft:
					return "Browser service did not accept the CX filter"
				proof.applied = true
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if dialog.visible or not await _list_presented(session,"Internet",previous): return "Filter ownership survived dismissal"
		if attempt<2 and (browser.view_id!=before or browser.state.get("advancedFilters")!=initial): return "Cancel committed filter changes"
		if attempt>=2 and browser.state.get("advancedFilters")!=draft: return "Filter draft outlived the last commit"
	proof.stale = true
	# The selected DensePerf server is empty. The History row lacks a matching module.
	var live: bool = session.report.pre_main_check.has("serverDetails")
	if not await _list_tab(session,"tab3" if live else "tab2","Favorites" if live else "History") or not browser.state.rows.is_empty():
		return "The active browser filter did not hide the excluded server"
	if not await _list_tab(session,"tab0","Internet"): return "Internet page not restored after filtering"
	proof.filtered = true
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
