extends RefCounted
## Isolated checks only. Input enters the focused client viewport and follows
## the ordinary configuration owner, including Nuklear's edit and hit tests.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")

static func _guard(session, child, view: int) -> String:
	if not is_instance_valid(session) or session.closing or not is_instance_valid(child) \
			or (child != session.get("entity_inspector") and (session.stock_options != child or child.preferences != session.render_settings)) \
			or not child.visible or view <= 0 or child.view != view:
		return "Native Game Options changed owner during the input check"
	if not session.root.has_focus(): return "Native Game Options input requires the focused client window"
	return ""

static func wait_for(session, child, id: String) -> String:
	if not is_instance_valid(child) or child is CanvasItem or not child.has_method("bounds") \
			or not child.find_children("*", "CanvasItem", true, false).is_empty() \
			or session.render_settings is CanvasItem or "content" in session.render_settings \
			or not session.render_settings.find_children("*", "CanvasItem", true, false).is_empty():
		return "Legacy Game Options controls are still attached"
	var view: int = child.view
	for frame in 120:
		var issue := _guard(session, child, view)
		if not issue.is_empty(): return issue
		var box: Rect2 = child.bounds(id)
		if box.has_area() and child.bounds("").has_point(box.get_center()): return ""
		await RenderingServer.frame_post_draw
	return "Missing native Game Options input bounds for " + id

# A host draw can finish without a CX present. Wait for the menu or world
# to consume each input batch before sending more to the same Nuklear edit.
static func _presented(renderer, pregame: bool) -> int:
	return renderer.stats().presents if pregame else renderer.frame_count

static func _after_input(session, child, view: int, closing := false) -> String:
	var renderer = session._alloy_renderer
	var pregame: bool = child._pre > 0
	var before := _presented(renderer, pregame)
	for tick in 120:
		await RenderingServer.frame_post_draw
		if closing and is_instance_valid(child) and not child.visible and child.view == 0: return ""
		var issue := _guard(session, child, view)
		if not issue.is_empty(): return issue
		if _presented(renderer, pregame) > before: return ""
	return "Game Options input never reached an Alloy frame"

static func click(session, child, id: String) -> String:
	var issue := await wait_for(session, child, id)
	if not issue.is_empty(): return issue
	var view: int = child.view
	var window: Window = session.root
	var box: Rect2 = child.bounds(id)
	var point := window.get_final_transform().affine_inverse() * box.get_center()
	if not window.get_visible_rect().has_point(point): return "Game Options hit outside the viewport for " + id
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	window.push_input(motion, true)
	Pointer._button(window, point, true)
	var held: Variant = ClassDB.class_call_static(&"NwnAlloy", &"config_flags", view)
	Pointer._button(window, point, false)
	if id == "@search":
		# Exercise motion arriving after the click but before the UI draw.
		# The hover belongs on Clear and the pending press still owns Search.
		var away := InputEventMouseMotion.new()
		var clear: Rect2 = child.bounds("@clear")
		if not clear.has_area(): return "Missing native Game Options Clear hit"
		away.position = window.get_final_transform().affine_inverse() * clear.get_center()
		away.global_position = away.position
		window.push_input(away, true)
	if not held is int or (held & 4) == 0:
		return "Missing native press on %s at %s for view %d (flags %s)" % [id, point, view, held]
	# One transition per button per native frame, then the owner drains events.
	for frame in 3:
		issue = await _after_input(session, child, view, id in ["@cancel", "@save", "client/entity_inspector"])
		if not issue.is_empty() or not child.visible: return issue
	return ""

static func _key(window: Window, key: Key, down: bool, codepoint: int = 0, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.shift_pressed = shift
	event.pressed = down
	event.unicode = codepoint if down else 0
	window.push_input(event, true)

static func find(session, child, id: String, query: String = "") -> String:
	var issue := await click(session, child, "@clear")
	if not issue.is_empty(): return issue
	issue = await click(session, child, "@search")
	if not issue.is_empty(): return issue
	var view: int = child.view
	var window: Window = session.root
	# Require actual search input. The unmatched suffix must hide even rows
	# which happened to be present on the initially selected page.
	var text := (id if query.is_empty() else query) + "x"
	for index in text.length():
		if index % 8 == 0:
			issue = await _after_input(session, child, view) if index > 0 else _guard(session, child, view)
			if not issue.is_empty(): return issue
			if not child.captures_gameplay_input() or not child.bounds("@search").has_area():
				return "Native Game Options search for %s lost editing at offset %d, cached flags %d, live %s and bounds %s" % [id, index, child._flags, ClassDB.class_call_static(&"NwnAlloy", &"config_flags", view), child.bounds("@search")]
		var letter := text.substr(index, 1)
		var shift := letter == "_" or letter.to_lower() != letter
		var key := KEY_MINUS if letter == "_" else letter.to_upper().unicode_at(0) as Key
		_key(window, key, true, letter.unicode_at(0), shift)
		_key(window, key, false, 0, shift)
	issue = await _after_input(session, child, view)
	if not issue.is_empty(): return issue
	if child.bounds(id).has_area() or not child.captures_gameplay_input():
		return "Native Game Options did not filter an unmatched search for " + id
	_key(window, KEY_BACKSPACE, true)
	issue = await _after_input(session, child, view)
	if not issue.is_empty(): return issue
	_key(window, KEY_BACKSPACE, false)
	return await wait_for(session, child, id)
