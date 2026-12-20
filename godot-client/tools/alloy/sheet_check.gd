extends RefCounted

# Isolated SelfActions invocation. Only the sheet shell is under test here.
const Presenter = preload("res://tools/alloy/live_world.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const BUTTONS := ["ctl_btn_x", "ctl_chr_btn_tab1", "ctl_chr_btn_tab2", "ctl_chr_btn_tab3", "ctl_chrsht_resiz"]

static func _shell(desktop, current: Dictionary, page: int) -> String:
	var sheet = desktop.sheet
	var frame = desktop.sheet_frame
	if frame.panel != sheet or frame.alloy_view != current.view or current.scene == 0 or current.camera == 0 \
			or current.panel == 0 or current.title == 0 or current.vertices <= 0 or current.caption.is_empty() \
			or current.caption != sheet.title or current.page != page or current.height != roundi(sheet.size.y) \
			or not is_instance_valid(frame.page_root) or not frame.page_root.is_visible_in_tree():
		return "Invalid CX character sheet owner, title or page " + str(current)
	if sheet.window_column != null or sheet.heading != null or sheet.title_bar != null \
			or sheet.body != null or sheet.notice != null or sheet.content != null:
		return "The generic Godot character record widgets are still installed"
	if current.buttons.size() != BUTTONS.size() or sheet.tabs.size() != 3:
		return "Incomplete character sheet controls"
	for resource in BUTTONS + ["pnl_chrsht"]:
		if frame.models.has(resource) or frame.definition.get("models", {}).has(resource) or resource in frame.jobs.values():
			return "Godot prepared the CX sheet model " + resource
	var controls: Array = [sheet.close_button] + sheet.tabs + [frame.footer]
	var objects := {}
	for index in BUTTONS.size():
		var node: Dictionary = current.buttons[index]
		var parent: int = current.buttons[index - 1].button if index in [2, 3] else current.panel
		if node.index != index or node.model != BUTTONS[index] or node.button == 0 \
				or node.parent != parent or objects.has(node.button):
			return "Broken CX character sheet attachment " + str(node)
		objects[node.button] = true
		if index == 0 and node.clip != "up":
			return "Wrong native character sheet close state"
		if index in [1, 2, 3] and node.clip != ("checkedup" if index == page + 1 else "uncheckedup"):
			return "Wrong native character sheet tab state " + str(node)
		var control: Button = controls[index]
		if not control.is_visible_in_tree() or not control.text.is_empty() or control.icon != null \
				or frame.frame.button_geometry.has(control.get_instance_id()):
			return "Godot still owns artwork for " + node.model
	return ""

static func _present(check, world, visit: Dictionary, desktop, page: int, height: int = -1) -> Variant:
	while check.is_processing() and not check.session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or check.session.closing or check.session.gameplay_ui.desktop != desktop \
				or desktop.current_sheet_target() != world.controlled_id or not desktop.sheet_context.is_empty():
			return "Lost the self sheet session"
		var frame = desktop.sheet_frame
		if not frame.failure.is_empty(): return frame.failure
		var current: Variant = check.session._alloy_renderer.stats().get("characterSheet")
		if not frame.layout_ready or not desktop.sheet.is_visible_in_tree() or not current is Dictionary \
				or current.presents <= 0 or current.page != page or desktop.sheet.page != page \
				or (height > 0 and current.height != height): continue
		if current.owner != world.controlled_id or current.subject != world.controlled_id:
			return "Character sheet belongs to a foreign subject"
		var issue := _shell(desktop, current, page)
		if not issue.is_empty(): return issue
		return current
	return "Character sheet did not present"

static func _point(window: Window, desktop, generation: int, index: int) -> Variant:
	var sheet = desktop.sheet
	var view: int = desktop.sheet_frame.alloy_view
	var bounds: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_bounds", generation, view, index)
	if not bounds is Rect2 or not bounds.is_finite() or not bounds.has_area():
		return "Missing CX sheet bounds for %d, got %s" % [index, str(bounds)]
	var point: Vector2 = sheet.get_global_transform_with_canvas() * bounds.get_center()
	var pixel := Presenter._pointer_pixel(point, window.get_final_transform(), window.size)
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", generation, view, pixel.x, pixel.y)
	if pixel.x < 0 or hit != index or not desktop.blocks_pointer(point):
		return "CX sheet missed control %d, got %s" % [index, str(hit)]
	Pointer._move(window, point)
	var controls: Array = [sheet.close_button] + sheet.tabs + [desktop.sheet_frame.footer, desktop.sheet_frame.alloy_header.title]
	if window.gui_get_hovered_control() != controls[index] or controls[index].disabled:
		return "Viewport did not reach " + (BUTTONS[index] if index < BUTTONS.size() else "title")
	return point

static func _drag(window: Window, point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	window.push_input(event, true)

# Restore the starting height in the same capture, before releasing the
# footer. The normal release is the only event that persists the height.
static func _resize(check, world, visit: Dictionary, desktop, proof: Dictionary, button: Callable) -> String:
	var window: Window = check.session.root
	var point: Variant = _point(window, desktop, visit.epoch, 4)
	if point is String: return point
	proof.picks.append(4)
	var transform: Transform2D = desktop.sheet.get_global_transform_with_canvas()
	var shorter: Vector2 = point - transform.y * 20.0
	button.call(window, point, true)
	if not desktop.sheet_frame.resizing:
		button.call(window, point, false)
		return "The CX resize control did not capture the pointer"
	_drag(window, shorter)
	var changed: Variant = await _present(check, world, visit, desktop, 0, int(proof.height) - 20)
	if not check._same_visit(world, visit) or check.session.closing:
		return "Lost the live visit during sheet resize"
	_drag(window, point)
	button.call(window, point, false)
	if changed is String: return changed
	if desktop.sheet_frame.resizing: return "Character footer retained pointer capture"
	var restored: Variant = await _present(check, world, visit, desktop, 0, proof.height)
	if restored is String: return restored
	if changed.panel != restored.panel or restored.scene != proof.scene:
		return "Character sheet lost its native parent during resize"
	proof.resizedHeight = changed.height
	proof.restoredHeight = restored.height
	return ""

static func _click(window: Window, desktop, generation: int, index: int, point: Vector2, button: Callable) -> String:
	var sent: Array[Dictionary] = []
	var observe := func(message: Dictionary):
		if message.get("kind") == "native-panel" and message.get("panel") == "character":
			sent.append(message.duplicate())
	desktop.request.connect(observe)
	button.call(window, point, true)
	button.call(window, point, false)
	desktop.request.disconnect(observe)
	if sent.size() != 1 or sent[0].get("actorId") != desktop.actor_id or sent[0].get("targetId") != desktop.actor_id \
			or sent[0].get("generation") != generation or sent[0].get("areaId") != desktop.area_id \
			or sent[0].get("open") != (index > 0) or (index > 0 and sent[0].get("page") != index - 1):
		return "Unexpected character sheet command at %d: %s" % [index, str(sent)]
	return ""

static func run(check, world, visit: Dictionary, button: Callable) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_SHEET_CHECK") != "1" or not check.result.functional_only \
			or check.result.endpoint != "127.0.0.1:5135" or OS.get_environment("NWNANALOG_ALLOY_SELF_CHECK") != "1":
		return "Character sheet check requires the isolated SelfActions visit"
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var window: Window = session.root
	var proof := {"owner":world.controlled_id, "subject":world.controlled_id, "pages":[], "views":[],
			"presents":[], "picks":[], "superseded":0, "closed":false, "stale":false, "detached":false}
	visit.characterSheet = proof
	for page in [0, 1, 2, 0]:
		var current: Variant = await _present(check, world, visit, desktop, page)
		if current is String: return current
		if not proof.views.is_empty():
			var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", visit.epoch, int(proof.views.back()), 0, 0)
			if not stale is String or stale.is_empty(): return "Old sheet view still accepted a pick after a tab change"
			proof.superseded += 1
		proof.pages.append(current.page)
		proof.views.append(current.view)
		proof.presents.append(current.presents)
		if proof.pages.size() == 1:
			proof.scene = current.scene
			proof.camera = current.camera
			proof.caption = current.caption
			proof.height = current.height
			var title: Variant = _point(window, desktop, visit.epoch, 5)
			if title is String: return title
			proof.titleHit = true
			proof.models = ["pnl_chrsht"]
			for entry in current.buttons: proof.models.append(entry.model)
			var issue := await _resize(check, world, visit, desktop, proof, button)
			if not issue.is_empty(): return issue
		elif current.scene != proof.scene or current.camera != proof.camera or current.height != proof.height:
			return "CX sheet was replaced or lost its restored height while switching pages"
		var index: int = [2, 3, 1, 0][proof.pages.size() - 1]
		var point: Variant = _point(window, desktop, visit.epoch, index)
		if point is String: return point
		proof.picks.append(index)
		var view: int = desktop.sheet_frame.alloy_view
		var pixel := Presenter._pointer_pixel(point, window.get_final_transform(), window.size)
		var error := _click(window, desktop, visit.epoch, index, point, button)
		if not error.is_empty(): return error
		if index != 0: continue
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or desktop.sheet.wanted or desktop.sheet.visible \
				or desktop.current_sheet_target() != null or desktop.sheet_frame.alloy_view >= 0 \
				or session._alloy_renderer.stats().characterSheet != null:
			return "CX character sheet retained a client or native owner after close"
		proof.closed = true
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", visit.epoch, view, pixel.x, pixel.y)
		if not stale is String or stale.is_empty(): return "Retired character sheet accepted a pick"
		proof.stale = true
		proof.detached = true
	return ""
