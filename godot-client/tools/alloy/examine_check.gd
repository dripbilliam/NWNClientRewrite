extends RefCounted
## Use the disclosed target and real CX objects. The three callers have
## already invoked their own gameplay action before reaching this check.
const BACKEND := &"NwnAlloy"
const ExaminePanel = preload("res://tools/alloy/cx_examine_panel.gd")
const Driver = preload("res://tools/alloy/cx_examine.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")

static func _native_only(ui, panel, skin) -> bool:
	if "portrait_jobs" in ui or "pool" in ui or ui.stats.has("portraits") or ui.has_method("_examine_text"): return false
	if panel.get_script() != ExaminePanel or skin.get_script() != Driver or ui.inventory.examine_owner != skin \
			or skin.owner_ui != ui or skin.panel != panel or panel.native_skin != skin or not skin.layout_ready \
			or not is_instance_valid(panel.alloy_inputs) or panel.alloy_inputs.get_parent() != panel \
			or panel.window_column != null or panel.heading != null or panel.content != null or panel.close_button != null:
		return false
	for field in ["portrait", "body", "title_text", "scroll", "admission_notice"]:
		if field in panel: return false
	for field in ["frame", "assets", "jobs", "models", "layouts", "stages", "scrollbars", "item_icon_host"]:
		if field in skin: return false
	if panel.has_method("set_native_portrait") or panel.has_method("render_details") or skin.has_method("request_art_admission"):
		return false
	for button in skin.buttons.values():
		if button.get_parent() != panel.alloy_inputs or button.get_class() != "BaseButton" or button.get_child_count(true) != 0:
			return false
	for type in ["TextureRect", "RichTextLabel", "Label", "ScrollContainer", "Button"]:
		if not panel.find_children("*", type, true, false).is_empty(): return false
	return true

static func _controls(native: Dictionary, item: bool, information: bool) -> String:
	var expected := [1] if information else [0, 1, 2] if item else [0, 1]
	# This trial has no merchant. CX owns Identify but its artwork stays hidden.
	if native.identify != 0: return "Unexpected Identify action without an active store"
	for button in native.buttons:
		var slot: int = button.slot
		if not expected.has(slot) or button.button == 0 or button.parent != native.panel \
				or button.model.is_empty() or (slot != 2 and button.recipe < 0) or button.clip.is_empty() \
				or (slot == 2 and button.clip != "disabled"):
			return "Invalid CX Examine button " + str(button)
		expected.erase(slot)
	if not expected.is_empty(): return "Missing CX Examine buttons " + str(expected)
	expected = [1, 2, 3] if item else [1, 3]
	for label in native.labels:
		var slot: int = label.slot
		if not expected.has(slot) or label.text == 0 or (slot != 2 and label.vertices <= 0) \
				or label.caption.is_empty() or (label.slot == 3 and label.caption != native.title):
			return "Invalid CX Examine caption " + str(label)
		expected.erase(slot)
	if not expected.is_empty(): return "Missing CX Examine captions " + str(expected)
	return ""

static func _window(native: Dictionary, record: Dictionary, kind: String) -> String:
	var item := kind == "item"
	var information := kind in ["spell", "shortcut"]
	if native.information != information: return "Unexpected Examine GUI for " + kind
	if information and (native.model != "pnl_cg_spinfo" or native.listModel != "ctl_cg_spinfo" \
			or native.buttons.size() != 1 or native.buttons[0].model != "ctl_btn_pre_176"):
		return "Missing installed CG_SPELLINFO controls"
	if native.item != item or native.title != record.cx_title or native.title.is_empty() \
			or native.panel == 0 or native.recipe < 0 or native.scene == 0 or native.camera == 0 \
			or native.textScene == 0 or native.textCamera == 0 or native.list == 0 or native.body == 0 \
			or native.viewport <= 0 or native.top < 0 or native.top > native.total \
			or native.rail == null or (native.issued != null and native.issued <= 0):
		return "Missing native Examine panel, text view or presentation for " + kind
	if native.rail.bar == 0 or native.rail.parent != native.list or native.rail.up == 0 or native.rail.down == 0:
		return "Missing native Examine scrollbar"
	if not record.cx_body.is_empty() and (native.lines <= 0 or native.vertices <= 0 or native.total <= 0):
		return "The disclosed Examine document has no CX glyphs for " + kind
	if item or not record.get("cx_portrait", "").is_empty() or record.get("cx_icon", "") not in ["", "****"]:
		if native.image == null or native.image.id == 0 or native.image.model.is_empty() \
				or native.image.parent != native.panel or native.image.recipe < 0 \
				or (information and (native.image.model != "gui_icon_0x0l" or str(native.image.resref).to_lower() != str(record.cx_icon).to_lower())) \
				or (not information and not item and (native.image.model != "ctl_portr_64x128" \
						or str(native.image.resref).to_lower() != str(record.cx_portrait).to_lower())):
			return "Missing CX Examine image for " + kind
	elif native.image != null: return "Unexpected Examine artwork for " + kind
	return _controls(native, item, information)

static func _creature_owner(check, world, visit: Dictionary, id: int, owner, lifetime: int) -> String:
	var session = check.session
	if session.closing: return "Session closed during creature Examine"
	if not check._same_visit(world, visit): return "World or controlled actor changed during creature Examine"
	if not world.instances.has(id): return "Picked creature left the world during Examine"
	if session.gameplay_ui.desktop.world_member_lifetime(id) != lifetime:
		return "Creature disclosure changed during Examine"
	if not is_instance_valid(owner) or owner != world.instances.get(id):
		return "Creature instance changed within the same disclosure during Examine"
	if not session._alloy_renderer.owns_actor(id, owner):
		return "CX released the selected creature during Examine"
	return ""

static func creature(check, world, visit: Dictionary, id: int, point: Vector2, click: Callable) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var before: int = ui.stats.examines
	var owner = world.instances.get(id)
	if not is_instance_valid(owner) or not session._alloy_renderer.owns_actor(id, owner):
		return "Lost the picked actor before Examine"
	var lifetime: Variant = ui.desktop.world_member_lifetime(id)
	if lifetime == null: return "Missing moving creature disclosure"
	var proof := {"picked":id, "lifetime":lifetime, "examineView":{}}
	visit.creatureCheck = proof
	# Let the queued world click select the actor. A right click opens CX's
	# creature menu without issuing the actor's default gameplay action.
	if ui.desktop.radial_active() or session.world_input.pending_button != 0:
		return "Pending pointer action before creature selection"
	Pointer._move(session.root, point)
	click.call(session.root, point, true, MOUSE_BUTTON_RIGHT)
	click.call(session.root, point, false, MOUSE_BUTTON_RIGHT)
	for frame in 120:
		await RenderingServer.frame_post_draw
		var issue := _creature_owner(check, world, visit, id, owner, lifetime)
		if not issue.is_empty(): return issue
		if session.world_input.pending_button != 0: continue
		proof.selected = session.world_input.selected
		proof.hud = session.hud.current_id
		if proof.selected != id or proof.hud != id: return "World click did not select the picked creature"
		if not ui.desktop.radial_active(): return "Creature selection did not open its CX menu"
		var menu: Variant = session._alloy_renderer.stats().inventory.menu
		if menu == null or menu.vertices <= 0: continue
		proof.menu = menu.target
		if menu.kind != "Creature" or menu.target != id: return "CX opened a different creature menu"
		break
	if not proof.has("menu"): return "No CX menu presented for the selected creature"
	preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_ESCAPE)
	await RenderingServer.frame_post_draw
	var changed := _creature_owner(check, world, visit, id, owner, lifetime)
	if not changed.is_empty(): return changed
	if ui.desktop.radial_active() or session._alloy_renderer.stats().inventory.menu != null:
		return "Creature menu still active after Escape"
	if session.hud.current_id != id or ui.stats.examines != before:
		return "Selection changed or examined before X"
	preload("res://tools/alloy/map_note_check.gd")._key(session.root, KEY_X, 120)
	if ui.examine_requested_target != id: return "Active HUD did not dispatch Examine for the picked actor"
	proof.requested = ui.examine_requested_target
	for frame in 360:
		await RenderingServer.frame_post_draw
		var issue := _creature_owner(check, world, visit, id, owner, lifetime)
		if not issue.is_empty(): return issue
		if ui.stats.examines <= before: continue
		proof.reply = ui.examine_message.get("targetId", -1)
		if not ui.examine.allows_pointer_capture(): continue
		var message: Dictionary = ui.examine_message
		if message.get("type") != "creature" or message.get("targetId") != id or not message.get("hasDetails", false) \
				or not message.has("portraitId") or ui.examine.state.get("cx_portrait", "").is_empty():
			return "Missing disclosed DensePerf creature details or portrait • " + str(message.get("portraitId"))
		proof.portrait = ui.examine.state.cx_portrait
		proof.portraitId = message.portraitId
		return await close(check, world, visit, "creature", id, proof.examineView, click)
	return "Examine reply arrived without an active panel" if proof.has("reply") else "No Examine response for the moving actor"

static func _scroll(check, world, visit: Dictionary, skin, native: Dictionary, proof: Dictionary) -> String:
	var window: Window = check.session.root
	var rect: Variant = skin._bounds(9)
	if not rect is Rect2 or not rect.has_area(): return "Missing Examine document bounds"
	var at: Vector2 = skin.panel.get_global_transform_with_canvas() * rect.get_center()
	Pointer._move(window, at)
	if skin.pick(at) != 9 or window.gui_get_hovered_control() != skin.document.body \
			or not skin.owner_ui.chat._stock_gui_hit(at, true):
		return "Examine text did not own the CX wheel hit • " + str(skin.pick(at))
	proof.scroll = [native.top]
	var previous := int(native.presents)
	for direction in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		preload("res://tools/alloy/sheet_check.gd")._wheel(window, at, direction)
		for frame in 90:
			await RenderingServer.frame_post_draw
			if check.session.closing or not check._same_visit(world, visit): return "Lost session while scrolling Examine"
			var current: Variant = check.session._alloy_renderer.stats().get("examine")
			if not current is Dictionary or current.view != native.view or current.body != native.body \
					or current.payload != native.payload or current.rail.bar != native.rail.bar:
				return "Examine document or control changed while scrolling"
			if current.presents <= previous or current.top == proof.scroll.back(): continue
			if current.top < 0 or current.top > ceilf(current.total - current.viewport) or current.vertices <= 0:
				return "Invalid native Examine text after wheel input"
			proof.scroll.append(current.top)
			previous = current.presents
			break
	if proof.scroll.size() != 3 or proof.scroll[1] <= 0 or proof.scroll[2] != 0:
		return "CX Examine wheel did not scroll and return • " + str(proof.scroll)
	return ""

static func close(check, world, visit: Dictionary, kind: String, target: int, proof: Dictionary, click: Callable) -> String:
	var session = check.session
	var ui = session.gameplay_ui
	var panel = ui.examine
	var skin = ui.examine_skin
	if not _native_only(ui, panel, skin) or panel.state.get("type") != kind \
			or panel.state.get("targetId") != target or panel.view_id != panel.state.revision:
		return "Unexpected Examine record or legacy owner for " + kind
	var revision: int = panel.view_id
	var window: Window = session.root
	var slot := 0 if kind == "placeable" else 1
	var view := -1
	var at := Vector2.ZERO
	var point := Vector2i.ZERO
	var before: int = session._alloy_renderer.stats().presents
	for frame in 180:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit) or session.gameplay_ui != ui \
				or panel != ui.examine or skin != ui.examine_skin or not _native_only(ui, panel, skin) \
				or panel.view_id != revision or panel.state.get("targetId") != target:
			return "Lost the original Examine owner for " + kind
		if not panel.admission_failure.is_empty(): return panel.admission_failure
		var stats: Dictionary = session._alloy_renderer.stats()
		if stats.faults != 0 or stats.generation != visit.epoch: return "Invalid renderer during Examine"
		var native: Variant = stats.get("examine")
		if not panel.allows_pointer_capture() or not native is Dictionary or native.view != skin.view \
				or native.presents < 2 or stats.presents <= before or not stats.surfaceAligned: continue
		if native.owner != world.controlled_id or native.target != target or native.revision != revision:
			return "CX presented another Examine record"
		if kind == "item" and not ui.examine_pending.is_empty(): continue
		if kind == "item" and (not skin.buttons.has(2) or skin.buttons[2].visible or not skin.buttons[2].disabled):
			return "Active Identify button without a merchant"
		var payload: Dictionary = Encoding.encode(panel.state.cx_body, 0, true, true)
		if not payload.ready: return "Unsupported Examine text for " + kind
		if native.payload != Marshalls.raw_to_base64(payload.bytes):
			if native.item and frame < 179: continue
			return "The CX document differs from the " + kind + " Examine response"
		proof.native = native
		var issue := _window(native, panel.state, kind)
		if not issue.is_empty(): return issue
		if native.total > native.viewport + 0.5:
			issue = await _scroll(check, world, visit, skin, native, proof)
			if not issue.is_empty(): return issue
		var button: BaseButton = skin.buttons.get(slot)
		var rect: Variant = skin._bounds(slot)
		if not is_instance_valid(button) or button.disabled or not button.is_visible_in_tree() \
				or not rect is Rect2 or not rect.has_area() or not is_instance_valid(skin.document.body) \
				or not is_instance_valid(skin.document.bar):
			return "Missing native controls for " + kind
		at = panel.get_global_transform_with_canvas() * rect.get_center()
		point = session._alloy_renderer._hud_pixel(at)
		var picked: int = skin.pick(at)
		if point.x < 0 or picked != slot: return "CX missed Examine close for %s • %s at %s got %s" % [kind, rect, point, picked]
		Pointer._move(window, at)
		if window.gui_get_hovered_control() != button or skin.pick(at) != slot:
			return "Viewport did not route the Examine pick to the live control"
		view = native.view
		proof.slot = slot
		click.call(window, at, true, MOUSE_BUTTON_LEFT)
		click.call(window, at, false, MOUSE_BUTTON_LEFT)
		break
	if view < 0: return "No aligned Examine submission for " + kind
	for frame in 120:
		await RenderingServer.frame_post_draw
		if session.closing or not check._same_visit(world, visit) or session.gameplay_ui != ui \
				or panel != ui.examine or skin != ui.examine_skin:
			return "Lost the session retiring Examine"
		var stats: Dictionary = session._alloy_renderer.stats()
		if stats.faults != 0 or stats.generation != visit.epoch: return "Renderer error closing Examine"
		if not stats.has("examine") or stats.examine != null or skin.view >= 0: continue
		if panel.visible or panel.view_id >= 0 or panel.modal_lease.active or not panel.state.is_empty() \
				or not skin.buttons.is_empty() or skin.document != null or not _native_only(ui, panel, skin):
			return "Examine input or modal owner survived retirement"
		var stale: Variant = ClassDB.class_call_static(BACKEND, &"examine_pick", visit.epoch, view, point.x, point.y)
		if not stale is String or stale.is_empty(): return "Retired CX Examine view accepted a pick"
		proof.closed = true
		proof.stale = true
		return ""
	return "CX Examine close did not retire the view for " + kind
