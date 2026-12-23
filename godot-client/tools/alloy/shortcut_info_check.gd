extends RefCounted
## First isolated DensePerf Wizard visit. A quickslot examination is local.
## The next placeable check still requires its own real server Examine reply.
const Visit = preload("res://tools/alloy/party_member_check.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const Examine = preload("res://tools/alloy/examine_check.gd")
const Chat = preload("res://tools/alloy/chat_check.gd")

static func _idle(ui) -> bool:
	var dialogs = ui.desktop.shortcut_dialogs
	return is_instance_valid(dialogs) and "information" not in dialogs and "surface" not in dialogs \
			and dialogs.stage.is_empty() \
			and dialogs.scope.is_empty() and Examine._native_only(ui, ui.examine, ui.examine_skin)

static func _choose(desktop, kind: int) -> int:
	var choice := -1
	var length := 0
	for index in mini(36, desktop.quick_bindings.size()):
		var binding: Dictionary = desktop.quick_bindings[index]
		var control: BaseButton = desktop.quickbar.buttons.get(index)
		if binding.get("type") != kind or not is_instance_valid(control) or not control.is_visible_in_tree(): continue
		var info: Dictionary = desktop.shortcut_rules.information(binding)
		if not info.get("ready", false) or str(info.name).is_empty(): continue
		# Prefer a long spell description so the actual installed text exercises the rail.
		if info.description.length() > length:
			choice = index
			length = info.description.length()
	return choice

static func _open(check, world, visit: Dictionary, proof: Dictionary, click: Callable, choose: Callable) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var skin = ui.examine_skin
	var panel = ui.examine
	var window: Window = session.root
	var index: int = proof.index
	var button: BaseButton = desktop.quickbar.buttons[index]
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	if not button.call(&"_has_point", button.size * 0.5): return "No original CX hit on shortcut " + str(index)
	Pointer._move(window, point)
	click.call(window, point, true, MOUSE_BUTTON_RIGHT)
	click.call(window, point, false, MOUSE_BUTTON_RIGHT)
	var request: int = desktop.radial_request_id()
	var scope: Dictionary = desktop.shortcut_context.duplicate(true)
	if request <= 0 or scope.get("index") != index or not desktop.shortcut_scope_valid(scope):
		return "Wrong live shortcut context"
	var info: Dictionary = desktop.shortcut_rules.information(scope.binding)
	proof.icon = desktop.shortcut_row(scope.binding).icon if proof.type == 10 else info.icon
	var encoded: Dictionary = Examine.Encoding.encode(info.description, 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty() or proof.icon.is_empty(): return "Missing original shortcut content"
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or not desktop.is_current() \
				or request != desktop.radial_request_id() or not _idle(ui): return "Lost the shortcut menu"
		var menu: Variant = session._alloy_renderer.stats().inventory.menu
		if not menu is Dictionary or menu.vertices <= 0: continue
		if menu.kind != "Quickbar" or menu.target != 0 or menu.item != 0 or menu.depth != 1:
			return "Wrong CX radial root for shortcut " + str(index)
		proof.menu = menu
		var issue: String = choose.call(window, ui, menu, 0, 549, false)
		if not issue.is_empty(): return issue
		break
	if not proof.has("menu"): return "No CX shortcut menu presentation"
	for frame in 180:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or not desktop.shortcut_scope_valid(scope) \
				or not _idle(ui): return "Lost the shortcut information owner"
		if not panel.admission_failure.is_empty(): return panel.admission_failure
		var stats: Dictionary = session._alloy_renderer.stats()
		if stats.generation != visit.epoch or stats.faults != 0: return "Renderer lost the shortcut area"
		var native: Variant = stats.get("examine")
		if not native is Dictionary or native.view != skin.view or native.presents < 2 \
				or not stats.surfaceAligned or not panel.allows_pointer_capture(): continue
		var record: Dictionary = panel.state
		if stats.inventory.menu != null or desktop.radial_active() or desktop.radial_request_id() != 0 \
				or record.get("type") != "shortcut" or record.get("shortcut") != scope or record.targetId != index \
				or record.cx_title != info.name or record.cx_body != info.description \
				or str(record.cx_icon).to_lower() != str(proof.icon).to_lower() or panel.view_id != record.revision \
				or native.owner != world.controlled_id or native.target != index or native.revision != record.revision \
				or skin.buttons.size() != 2 or not skin.buttons.has(1) or not skin.buttons.has(3):
			return "Stale shortcut binding or wrong modal after Examine"
		if native.payload != Marshalls.raw_to_base64(encoded.bytes) or native.top != 0:
			return "Wrong CX shortcut document for slot " + str(index)
		var issue := Examine._window(native, record, "shortcut")
		if not issue.is_empty(): return issue
		proof.native = native
		if native.total > native.viewport + 0.5:
			issue = await Examine._scroll(check, world, visit, skin, native, proof)
			if not issue.is_empty(): return issue
		return ""
	return "Missing aligned CX shortcut information"

static func _close(check, world, visit: Dictionary, proof: Dictionary, click: Callable) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var skin = ui.examine_skin
	var panel = ui.examine
	var window: Window = session.root
	var rect: Variant = skin._bounds(1)
	if not rect is Rect2 or not rect.has_area(): return "Missing shortcut Close bounds"
	var point: Vector2 = panel.get_global_transform_with_canvas() * rect.get_center()
	var pixel: Vector2i = session._alloy_renderer._hud_pixel(point)
	Pointer._move(window, point)
	if pixel.x < 0 or skin.pick(point) != 1 or window.gui_get_hovered_control() != skin.buttons[1] \
			or not panel.blocks_pointer(point): return "CX did not own shortcut Close"
	if proof.close == "button":
		click.call(window, point, true, MOUSE_BUTTON_LEFT)
		click.call(window, point, false, MOUSE_BUTTON_LEFT)
	else:
		Chat._key(window, KEY_ESCAPE)
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing: return "Lost visit closing shortcut information"
		var state: Dictionary = session._alloy_renderer.stats()
		if state.faults != 0 or state.generation != visit.epoch: return "Shortcut release fault"
		if state.examine != null or skin.view >= 0: continue
		if panel.visible or panel.view_id >= 0 or not panel.state.is_empty() or panel.modal_lease.active \
				or not skin.buttons.is_empty() or skin.document != null or not _idle(ui):
			return "Shortcut modal or input survived dismissal"
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"examine_pick",
				visit.epoch, int(proof.native.view), pixel.x, pixel.y)
		if not stale is String or stale.is_empty(): return "Retired shortcut view accepted a pick"
		proof.closed = true
		proof.stale = true
		return ""
	return "Shortcut information did not close via " + str(proof.close)

static func run(check, world, visit: Dictionary, click: Callable, choose: Callable) -> String:
	var session = check.session
	if not Visit._scope(check, session, world, visit): return "Shortcut test requires isolated DensePerf Wizard"
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var original: Array = desktop.quick_bindings.duplicate(true)
	var examined: int = ui.stats.examines
	if original.size() != 36 or not _idle(ui) or ui.examine.visible or ui.examine_skin.view >= 0:
		return "Expected inactive native shortcut owner"
	var events := []
	var observe := func(row: Dictionary):
		if row.kind in ["examine", "native-quickbar-assign", "native-quickbar-activate", "native-mode",
				"native-activity", "native-cast", "native-spell-like"]: events.append(row.kind)
	desktop.request.connect(observe)
	visit.shortcutInfo = []
	var issue := ""
	var prior := -1
	for kind in [10, 2]:
		var index := _choose(desktop, kind)
		if index < 0:
			issue = "No visible Wizard shortcut of type " + str(kind)
			break
		var proof := {"type":kind, "index":index, "definition":original[index].intParam,
				"slot":1, "close":"button" if kind == 10 else "escape"}
		visit.shortcutInfo.append(proof)
		issue = await _open(check, world, visit, proof, click, choose)
		if not issue.is_empty(): break
		if proof.native.view <= prior:
			issue = "Shortcut information reused a retired view"
			break
		prior = int(proof.native.view)
		issue = await _close(check, world, visit, proof, click)
		if not issue.is_empty(): break
		if desktop.quick_bindings != original or ui.stats.examines != examined or not events.is_empty():
			issue = "Local shortcut examination caused a gameplay command"
			break
	if is_instance_valid(desktop): desktop.request.disconnect(observe)
	return issue
