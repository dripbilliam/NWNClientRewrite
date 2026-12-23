extends RefCounted

# Isolated SelfActions invocation. Exercise the shell and all three pages.
const Presenter = preload("res://tools/alloy/live_world.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const RecordValues = preload("res://systems/native_data/character_record_values.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const ABILITY_LABELS := {"str":"lstrength", "dex":"ldexterity", "con":"lconstitution",
		"int":"lintelligence", "wis":"lwisdom", "cha":"lcharisma"}
const BUTTONS := ["ctl_btn_x", "ctl_chr_btn_tab1", "ctl_chr_btn_tab2", "ctl_chr_btn_tab3", "ctl_chrsht_resiz"]

# Watch both shared caches directly. A sheet request can bind an existing
# inventory or desktop image without issuing a new resource job.
static func _art_owners(desktop) -> Array:
	return [desktop.owner_ui.inventory.frame_skin.art, desktop.art]

static func stop_observing(desktop) -> void:
	for art in _art_owners(desktop):
		art.binding_requested.disconnect(art.get_meta(&"sheet_check_watch"))
		art.remove_meta(&"sheet_check_watch")
	desktop.sheet.remove_meta(&"sheet_art_proof")

static func observe(desktop, visit: Dictionary) -> void:
	var portrait: String = desktop.art.portrait_resource(desktop.sheet_portrait())
	var watch := {"portrait":portrait, "existing":[], "requests":[]}
	visit.sheetArt = watch
	for art in _art_owners(desktop):
		var image: Texture2D = art.textures.get(portrait)
		watch.existing.append(str(image.get_instance_id()) if image != null else "")
		var event := func(key: String):
			if key == portrait or key.begins_with("gui_chrsht_") or key.begins_with("gui:pnl_chrsht_char:") \
					or key.begins_with("gui:ctl_chrsht_lvlup:") or key.begins_with("gui:ctl_chrsht_lstbx:") \
					or key.begins_with("gui:pnl_chrsht_skils:") or key.begins_with("gui:ctl_chrsht_desc:") \
					or key.begins_with("gui:ctl_chr_btn"):
				watch.requests.append(key)
		art.binding_requested.connect(event)
		art.set_meta(&"sheet_check_watch", event)
	desktop.sheet.set_meta(&"sheet_art_proof", watch)

static func _godot_clear(desktop, portrait: String) -> String:
	var frame = desktop.sheet_frame
	var sheet = desktop.sheet
	var level: BaseButton = sheet.level_button
	if sheet.native_skin != frame or frame.alloy_header.desktop != desktop \
			or sheet.has_signal("rendered") or desktop.has_method("bind_sheet_art"):
		return "Wrong sheet input owner or a second artwork publisher"
	for field in ["body", "notice", "description", "displayed_description", "active_scrolls", "image_nodes", "selection_timings"]:
		if field in sheet: return "Retired character sheet widget or state: " + field
	for field in ["frame", "detail_fonts", "assets", "models", "jobs", "backdrop", "page_root", "bars",
			"labels", "resizable_scrolls", "image_requests", "icon_catalog", "ui_assets", "icon_warm_targets", "prewarmed_page_keys"]:
		if field in frame: return "Retired character sheet artwork owner: " + field
	if frame.definition.has("models") or frame.has_method("current_icon_bindings") or frame.has_method("prepared"):
		return "Godot still owns character page models or icon preparation"
	for type in ["Button", "Label", "RichTextLabel", "TextureRect", "ColorRect", "ScrollContainer"]:
		if not sheet.find_children("*", type, true, false).is_empty(): return "Unexpected character sheet widget: " + type
	if level.visible or level.get_class() != "BaseButton" or level.get_child_count(true) != 0 \
			or level.get_parent() != sheet.alloy_inputs or level.slot != 8 or not level.hit.is_valid() \
			or desktop.owner_ui.inventory.frame_skin.button_geometry.has(level.get_instance_id()):
		return "Godot still prepared a level control or CX lost its input"
	var watch: Dictionary = sheet.get_meta(&"sheet_art_proof")
	if watch.portrait != portrait or not watch.requests.is_empty(): return "Unexpected Godot sheet bindings " + str(watch)
	var keys: Array = []
	var owners := _art_owners(desktop)
	for index in owners.size():
		var art = owners[index]
		var image: Texture2D = art.textures.get(portrait)
		if watch.existing[index] != (str(image.get_instance_id()) if image != null else ""):
			return "Godot acquired or replaced the character portrait"
		for key in art.textures:
			if key != portrait: keys.append(key)
		keys.append_array(art.models.textures.keys())
		keys.append_array(art.models.pending.keys())
		keys.append_array(art.jobs.values())
		keys.append_array(art.binding_resources.values())
	for key in keys:
		if key == portrait or key.begins_with("gui_chrsht_") or key.begins_with("gui:pnl_chrsht_char:") \
				or key.begins_with("gui:ctl_chrsht_lvlup:") or key.begins_with("gui:ctl_chrsht_lstbx:") \
				or key.begins_with("gui:pnl_chrsht_skils:") or key.begins_with("gui:ctl_chrsht_desc:") \
				or key.begins_with("gui:ctl_chr_btn"):
			return "Godot prepared character sheet art " + key
	return ""

static func _details(desktop, body: Dictionary) -> String:
	var frame = desktop.sheet_frame
	var panel = desktop.sheet
	var owner = frame.alloy_header.details
	if owner == null or not owner.body.is_visible_in_tree() or not owner.bar.is_visible_in_tree() \
			or not owner.bar.alloy_input or not owner.bar.alloy_bounds_ready or owner.bar.range_control.visible \
			or owner.bar.rail != null or owner.bar.thumb != null or owner.bar.scroll != null \
			or owner.body.get_parent() != frame.stage or owner.bar.get_parent() != frame.stage \
			or not panel.find_children("*", "RichTextLabel", true, false).is_empty():
		return "Character detail controls are missing or still use Godot text/scroll rendering"
	var native: Variant = body.get("details")
	if not native is Dictionary or native.model != "ctl_chrsht_lstbx" or native.list == 0 or native.parent != body.page \
			or native.text == 0 or native.scene == 0 or native.camera == 0 or native.font != frame.detail_font \
			or native.vertices <= 0 or native.lines <= 0 or native.visibleLines <= 0 or native.step != 20 \
			or native.viewport <= 0 or not native.scrollbar is Dictionary:
		return "Missing CX character detail text or rail " + str(native)
	var rows: Array = panel.state.model.details
	var payload: PackedByteArray = Rules.record_detail_bytes(rows)
	if rows.size() < 8 or payload.is_empty() or native.inputBytes != payload.size() \
			or Marshalls.base64_to_raw(native.payload) != payload:
		return "Native character text differs from the current disclosed detail rows"
	var rail: Dictionary = native.scrollbar
	if rail.bar == 0 or rail.up == 0 or rail.down == 0 or rail.thumbPart < 0 \
			or rail.upClip not in ["up", "down"] or rail.downClip not in ["up", "down"]:
		return "Invalid CX character detail rail " + str(rail)
	return ""

static func _reject_scroll(generation: int, view: int, page: int = 0) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_detail_metrics", generation, view, page, 0)
	return result is String and not result.is_empty()

static func _list_controls(desktop, current: Dictionary) -> String:
	var panel = desktop.sheet
	var frame = desktop.sheet_frame
	var owner = frame.alloy_header.description
	var entries: Variant = current.entries
	if not entries is Dictionary or entries.model != "pnl_chrsht_skils" or entries.page == 0 \
			or entries.parent != current.panel or entries.kind != current.page:
		return "Missing CX Skills/Feats page " + str(entries)
	var doc: Variant = entries.description
	if not doc is Dictionary or doc.model != "ctl_chrsht_desc" or doc.list == 0 or doc.parent != entries.page \
			or doc.text == 0 or doc.scene == 0 or doc.camera == 0 or doc.viewport <= 0 or not doc.scrollbar is Dictionary:
		return "Missing CX character description " + str(doc)
	if owner == null or not owner.body.is_visible_in_tree() or not owner.bar.is_visible_in_tree() \
			or not owner.bar.alloy_input or not owner.bar.alloy_bounds_ready or owner.bar.range_control.visible \
			or owner.bar.rail != null or owner.bar.thumb != null or owner.bar.scroll != null:
		return "Missing native description input or duplicate Godot scrollbar"
	var list = frame.alloy_header.rows
	var roster: Variant = entries.get("roster")
	if list == null or not list.body.is_visible_in_tree() or not list.body.clip_contents \
			or not roster is Dictionary or roster.model != "ctl_chr_btnlstbx" or roster.list == 0 \
			or roster.scene == 0 or roster.camera == 0 or roster.parent != entries.page or roster.viewport <= 0 \
			or not entries.rows is Array or entries.rows.size() != panel.entry_data.size() \
			or panel.entry_nodes.size() != panel.entry_data.size():
		return "Missing CX entry roster or clipped input region"
	if not entries.rows.is_empty() and (roster.step <= 0 or roster.total <= 0):
		return "Invalid CX linked row extent"
	if roster.scrollbar != null and (not list.bar.is_visible_in_tree() or not list.bar.alloy_input \
			or not list.bar.alloy_bounds_ready or list.bar.range_control.visible or list.bar.rail != null \
			or list.bar.thumb != null or list.bar.scroll != null or roster.scrollbar.parent != roster.list):
		return "The row list still has a Godot scroll renderer or lost its CX rail"
	for i in entries.rows.size():
		var row: Dictionary = panel.entry_data[i]
		var native: Dictionary = entries.rows[i]
		var control = panel.entry_nodes.get(i)
		if not row.description is PackedByteArray or not is_instance_valid(control) or not control.current() \
				or control.get_parent() != list.body or control.entry_id != i or control.get_child_count(true) != 0 \
				or control.get_class() != "BaseButton" or control.slot != 32 + i or not control.hit.is_valid() \
				or desktop.owner_ui.inventory.frame_skin.button_geometry.has(control.get_instance_id()):
			return "Invalid row input or duplicate Godot rendering at entry " + str(i)
		var icon := str(row.icon).to_lower()
		var amount := str(int(row.value)) if current.page == 1 else ""
		if native.entry != i or native.definition != row.id or native.name != row.name or native.value != amount \
				or native.model != ("ctl_chr_btn_skil" if current.page == 1 else "ctl_chr_btn_feat") \
				or native.button == 0 or native.nameText == 0 or (native.valueText != 0) != (current.page == 1):
			return "Native row text or definition differs from the live character " + str(native)
		if icon in ["", "****"]:
			if native.image != 0 or native.icon != "" or native.recipe != -1:
				return "An empty record icon cell acquired an image"
		elif native.image == 0 or native.imageModel != "gui_icon_1x1s" or str(native.icon).to_lower() != icon:
			return "Missing or mismatched native image for " + icon
	return ""

static func _row_bounds(desktop, current: Dictionary, slot: int) -> Variant:
	return ClassDB.class_call_static(&"NwnAlloy", &"sheet_bounds", desktop.generation, int(current.view), slot)

static func _visible_rows(desktop, current: Dictionary) -> Dictionary:
	var viewport: Variant = _row_bounds(desktop, current, 16)
	var result := {}
	if not viewport is Rect2 or not viewport.has_area(): return result
	for index in current.entries.rows.size():
		var rect: Variant = _row_bounds(desktop, current, 32 + index)
		if rect is Rect2 and rect.has_area() and rect.position.y >= viewport.position.y - 0.01 \
				and rect.end.y <= viewport.end.y + 0.01 and viewport.has_point(rect.get_center()):
			result[index] = rect
	return result

static func _rows_pending(desktop, current: Dictionary) -> bool:
	if not current.entries is Dictionary or not current.entries.get("rows") is Array: return false
	for index in _visible_rows(desktop, current):
		var item: Dictionary = current.entries.rows[index]
		if item.nameVertices <= 0 or (current.page == 1 and item.valueVertices <= 0) \
				or (item.image != 0 and item.recipe < 0): return true
	return false

static func _row_pick(window: Window, desktop, current: Dictionary, point: Vector2) -> Variant:
	var pixel := Presenter._pointer_pixel(point, window.get_final_transform(), window.size)
	return ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", desktop.generation, int(current.view), pixel.x, pixel.y)

# The physical click and wheel follow CX's stock GUI hit even where the
# client chat overlaps a row. NUI and spell popups retain their own routing.
static func _row_point(window: Window, desktop, current: Dictionary, index: int, rect: Rect2) -> Dictionary:
	var ui = desktop.owner_ui
	var choice := {}
	for fraction in [0.5, 0.12, 0.88]:
		var point: Vector2 = desktop.sheet.get_global_transform_with_canvas() * (rect.position + rect.size * Vector2(fraction, 0.5))
		if (is_instance_valid(ui.nui) and ui.nui.blocks_pointer(point)) or (is_instance_valid(desktop.alloy_spells) \
				and desktop.alloy_spells.blocks_pointer(point)) or _row_pick(window, desktop, current, point) != 32 + index: continue
		var covered: bool = ui.chat.blocks_pointer(point)
		if choice.is_empty() or covered: choice = {"point":point, "index":index, "overChat":covered}
		if covered: break
	return choice

static func _row_target(window: Window, desktop, current: Dictionary, target: Dictionary) -> bool:
	var panel = desktop.sheet
	var node = panel.entry_nodes.get(target.index)
	Pointer._move(window, target.point)
	return is_instance_valid(node) and node.current() and not node.disabled and not node.is_queued_for_deletion() \
			and node.entry_id == target.index and node == window.gui_get_hovered_control() \
			and desktop.sheet_frame.alloy_view == current.view and panel.page == current.page \
			and desktop.sheet_frame.alloy_header.current_record(panel.view_id) and desktop.blocks_pointer(target.point) \
			and _row_pick(window, desktop, current, target.point) == 32 + target.index \
			and desktop.owner_ui.chat._stock_gui_hit(target.point, false) and desktop.owner_ui.chat._stock_gui_hit(target.point, true)

static func _row_wheel(check, world, visit: Dictionary, desktop, current: Dictionary, trial: Dictionary) -> Variant:
	var window: Window = check.session.root
	var roster: Dictionary = current.entries.roster
	var limit := float(roster.total) - float(roster.viewport)
	if not is_zero_approx(roster.top): return "Fresh character roster did not start at the top"
	if limit < 1.0: return current
	var previous := current
	for direction in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		var points := _visible_rows(desktop, previous)
		var target := {}
		for index in points:
			target = _row_point(window, desktop, previous, index, points[index])
			if not target.is_empty(): break
		if target.is_empty() or not _row_target(window, desktop, previous, target): return "No CX row under the wheel"
		_wheel(window, target.point, direction)
		var next: Variant = await _present(check, world, visit, desktop, int(current.page), current.height, previous)
		if next is String: return next
		var data: Dictionary = next.entries.roster
		var expected := minf(limit, float(roster.step) * 3.0) if direction == MOUSE_BUTTON_WHEEL_DOWN else 0.0
		var thumb: Variant = _row_bounds(desktop, next, 19)
		var first: Variant = _row_bounds(desktop, next, 32)
		if next.view != current.view or data.list != roster.list or absf(data.top - expected) > 0.6 \
				or not thumb is Rect2 or not first is Rect2 or next.entries.entry != -1:
			return "The CX character list did not scroll independently " + str(data)
		trial.wheel.append({"slot":32 + target.index, "top":data.top, "thumb":thumb.position.y,
				"first":first.position.y, "view":next.view, "overChat":target.overChat})
		previous = next
	return previous

static func _drag_data(desktop, trial: Dictionary) -> String:
	var panel = desktop.sheet
	for index in panel.entry_nodes:
		var row: Dictionary = panel.entry_data[index]
		var drag: Variant = panel.entry_nodes[index].drag_data()
		if not row.canDrag:
			if drag != null: return "Ineligible character row could start a drag"
			continue
		if not drag is Dictionary or drag.kind != "record-entry" or drag.entryId != index or drag.viewId != panel.view_id \
				or not panel.can_drag(drag) or desktop.quickbar_drag_binding(drag) != row.binding:
			return "Character shortcut does not belong to its disclosed row"
		if trial.drag.is_empty():
			trial.drag = {"data":drag.duplicate(), "binding":row.binding.duplicate()}
	return ""

static func _expired_drag(desktop, trial: Dictionary) -> bool:
	if trial.drag.is_empty(): return true
	var data: Dictionary = trial.drag.data
	return not desktop.sheet.can_drag(data) and desktop.quickbar_drag_binding(data).is_empty()

static func _reject_rows(generation: int, prior: Dictionary, view: int) -> bool:
	var cursor: Dictionary = prior.rowInput.cursor
	var at: Dictionary = cursor.samples[0]
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_drag", generation, view, int(prior.kind),
			int(cursor.entry), int(at.x), int(at.y), int(cursor["size"][0]), int(cursor["size"][1]))
	if not stale is String or stale.is_empty(): return false
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_rows", generation, view, int(prior.kind),
			prior.rows.size(), 0, -1, -1)
	return result is String and not result.is_empty()

# Drive the game's real drag threshold. Keep both cursor samples inside
# the empty description body, where releasing cannot select another row.
static func _cursor(check, world, visit: Dictionary, desktop, current: Dictionary, button: Callable, trial: Dictionary) -> Variant:
	var window: Window = check.session.root
	var sheet = desktop.sheet
	if trial.drag.is_empty() or window.gui_is_dragging() or current.entries.drag != null:
		return "Expected a draggable disclosed row and an idle viewport"
	var index: int = trial.drag.data.entryId
	var visible := _visible_rows(desktop, current)
	var body: Variant = _row_bounds(desktop, current, 9)
	if not visible.has(index) or not body is Rect2 or not body.has_area():
		return "The disclosed drag source or its safe cancellation region is outside the sheet"
	var target := _row_point(window, desktop, current, index, visible[index])
	if target.is_empty() or not _row_target(window, desktop, current, target):
		return "No live CX row hit for a physical character drag"
	var source: Dictionary = current.entries.rows[index]
	var proof := {"entry":index, "definition":source.definition, "view":current.view, "pick":32 + index,
			"size":[window.get_visible_rect().size.x, window.get_visible_rect().size.y],
			"samples":[], "cancelled":false, "retired":false, "commands":0}
	trial.cursor = proof
	var observe := func(message: Dictionary):
		if message.get("kind") in ["native-panel", "native-quickbar-assign"]: proof.commands += 1
	var previous: Dictionary = current
	var at: Vector2 = target.point
	var payload: Variant
	var issue := ""
	desktop.request.connect(observe)
	button.call(window, at, true)
	for fraction in [Vector2(0.3, 0.4), Vector2(0.7, 0.6)]:
		var next: Vector2 = (sheet.get_global_transform_with_canvas() * (body.position + body.size * fraction)).floor()
		var motion := InputEventMouseMotion.new()
		motion.position = next
		motion.global_position = next
		motion.relative = next - at
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		window.push_input(motion, true)
		at = next
		payload = window.gui_get_drag_data()
		if not window.gui_is_dragging() or not payload is Dictionary or payload != trial.drag.data \
				or desktop.quickbar_drag_binding(payload) != trial.drag.binding:
			issue = "Viewport drag did not produce the live character entry " + str(payload)
			break
		var frame: Variant = await _present(check, world, visit, desktop, int(current.page), current.height, previous)
		if frame is String:
			issue = frame
			break
		var drag: Variant = frame.entries.drag
		if frame.view != current.view or frame.entries.entry != -1 or not drag is Dictionary \
				or drag.entry != index or drag.row != source.button or drag.definition != source.definition \
				or drag.scene == 0 or drag.scene in [current.scene, current.entries.roster.scene] or drag.camera == 0 \
				or drag.sceneName != "sceneGUI_MouseOverlay" or not drag.front or drag.presents < 1 \
				or drag.model != "gui_icon_1x1l" or drag.image == 0 or drag.image == source.image or drag.recipe < 0 \
				or str(drag.icon).to_lower() != str(source.icon).to_lower() or drag.x != at.x or drag.y != at.y:
			issue = "Missing native character cursor at %s • %s" % [str(at), str(drag)]
			break
		var old: Variant = previous.entries.drag
		if old != null and (drag.scene != old.scene or drag.camera != old.camera or drag.image != old.image \
				or drag.presents <= old.presents or (drag.x == old.x and drag.y == old.y)):
			issue = "Character cursor was recreated or did not follow the pointer"
			break
		proof.samples.append(drag.merged({"at":[at.x, at.y]}))
		previous = frame
	# Root viewport drops can resolve at the hardware cursor. Cancel the
	# captured drag first and preserve only its real, still scoped payload.
	if not check._same_visit(world, visit) or check.session.closing:
		if is_instance_valid(desktop): desktop.request.disconnect(observe)
		return "Lost the sheet drag owner"
	if window.gui_is_dragging(): window.gui_cancel_drag()
	button.call(window, at, false)
	proof.cancelled = not window.gui_is_dragging() and window.gui_get_drag_data() == null
	var retired: Variant = await _present(check, world, visit, desktop, int(current.page), current.height, previous)
	if is_instance_valid(desktop): desktop.request.disconnect(observe)
	if not issue.is_empty(): return issue
	if retired is String: return retired
	if not proof.cancelled or retired.view != current.view or retired.entries.drag != null or proof.commands != 0 \
			or retired.entries.entry != -1 or retired.entries.definition != -1 or retired.entries.description.inputBytes != 0 \
			or sheet.selected.has(str(int(current.page))) or not sheet.can_drag(payload):
		return "Cancelling the character cursor changed selection, sent a command or retained its native owner"
	proof.retired = true
	return payload

static func _stock_sample(check, world, visit: Dictionary, desktop, index: int, kind: int, after: int) -> Dictionary:
	for frame in 150:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or check.session.closing or check.session.gameplay_ui.desktop != desktop \
				or desktop.actor_id != world.controlled_id: return {}
		var bar = desktop.quickbar
		var state: Dictionary = check.session._alloy_renderer.stats()
		var native: Variant = state.get("quickbar")
		# A later sheet view can own the last GUI draw counter.
		if not native is Dictionary or state.get("cxBar") != null or native.owner != world.controlled_id \
				or native.view != bar.quickbar_id or native.view <= after or native.page != 1 or native.presents < 2 \
				or not bar.shortcut_input_admitted or not desktop.quickbar_frame.alloy_pick.is_valid() \
				or desktop.quick_bindings.size() != 36 or native.buttons.size() != 12: continue
		if index >= 0 and (desktop.quick_bindings[index].type != kind or native.buttons[index - 12].index != index \
				or bar.rows[index].empty != (kind == 0)): continue
		return native
	return {}

static func _drop_slot(check, world, visit: Dictionary, desktop, trial: Dictionary, payload: Dictionary) -> String:
	var bar = desktop.quickbar
	var before: Array = desktop.quick_bindings.duplicate(true)
	var empty := await _stock_sample(check, world, visit, desktop, -1, 0, -1)
	if empty.is_empty() or before != desktop.quick_bindings or desktop.quickbar_drag_binding(payload) != trial.drag.binding:
		return "Shift bank before drop, native %s, page %s, bindings unchanged %s, sheet %s -> %s, payload %s" % [
				empty.get("view"), bar.shown_page, before == desktop.quick_bindings,
				payload.viewId, desktop.sheet.view_id, desktop.quickbar_drag_binding(payload)]
	var window: Window = check.session.root
	var index := -1
	for i in range(12, 24):
		var value: Dictionary = before[i]
		if value.type != 0 or value.intParam != 0 or value.classIndex != 0 or value.metamagic != 0 \
				or value.domainLevel != 0 or not bar.rows[i].empty or not bar.buttons.has(i): continue
		var slot = bar.buttons[i]
		var point: Vector2 = slot.get_global_transform_with_canvas() * (slot.size * 0.5)
		if not slot.is_visible_in_tree() or desktop.quickbar_frame.alloy_pick.call(point) != i \
				or empty.buttons[i - 12].index != i or desktop.sheet.get_global_rect().has_point(point): continue
		Pointer._move(window, point)
		if window.gui_get_hovered_control() == slot and slot._can_drop_data(slot.size * 0.5, payload):
			index = i
			break
	if index < 0: return "No verified empty Shift slot accepted the current character row"
	var kind := int(trial.drag.binding.type)
	var definition := int(trial.cursor.definition)
	var commands: Array[Dictionary] = []
	var observe := func(message: Dictionary):
		if message.get("kind") == "native-quickbar-assign": commands.append(message.duplicate(true))
	var destination = bar.buttons[index]
	desktop.request.connect(observe)
	destination._drop_data(destination.size * 0.5, payload)
	var assigned := await _stock_sample(check, world, visit, desktop, index, kind, int(empty.view))
	if not check._same_visit(world, visit) or check.session.closing or check.session.gameplay_ui.desktop != desktop:
		if is_instance_valid(desktop): desktop.request.disconnect(observe)
		return "The trial owner left during the character shortcut request"
	# Never overwrite a different binding. Restore ours even if a subsequent
	# draw or receipt check fails, through the same real session command.
	var actual: Dictionary = desktop.quick_bindings[index]
	var ours: bool = actual.type == kind and actual.intParam == definition
	var restored := {}
	var icon := str(bar.rows[index].icon)
	var applied_view := int(bar.quickbar_id)
	if ours:
		desktop.assign(index, {"type":0})
		restored = await _stock_sample(check, world, visit, desktop, index, 0, applied_view)
	if is_instance_valid(desktop): desktop.request.disconnect(observe)
	if not ours or assigned.is_empty() or restored.is_empty() or before != desktop.quick_bindings:
		return "The character shortcut did not complete a reversible, isolated Shift slot assignment"
	if commands.size() != 2 or commands[0].button.type != kind or commands[0].button.intParam != definition \
			or commands[1].button.type != 0 or kind != desktop.sheet.page + 2 \
			or icon.to_lower() != str(desktop.shortcut_row(trial.drag.binding).icon).to_lower() or icon in ["", "****"] \
			or assigned.icons.count != empty.icons.count + 1 or restored.icons.count != empty.icons.count:
		return "Missing character shortcut command, icon or restoration"
	for msg in commands:
		if msg.index != index or msg.actorId != world.controlled_id or msg.generation != visit.epoch or msg.areaId != world.area_id:
			return "Character shortcut changed the wrong slot or owner"
	trial.drop = {"index":index, "type":kind, "definition":definition, "before":empty.view, "assigned":assigned.view,
			"restored":restored.view, "icons":[empty.icons.count, assigned.icons.count, restored.icons.count],
			"commands":commands.size(), "clean":true}
	return ""

static func _drop(check, world, visit: Dictionary, desktop, trial: Dictionary, payload: Dictionary) -> String:
	var bar = desktop.quickbar
	if bar.page != 0 or bar.shown_page != 0 or bar.quickbar_id < 0 or "alloy_quickbar" in bar:
		return "Expected an unmodified Wizard shortcut bank"
	var layout := [bar.quickbar_bank_count, bar.quickbar_side_by_side, bar.quickbar_scale, bar.quickbar_lock_slots,
			bar.quickbar_position_locked, bar.quickbar_position, bar.quickbar_positions.duplicate(), bar.quickbar_labels_always]
	var extras := [bar.quickbar_hover_bind, bar.quickbar_spacing, bar.quickbar_hidden, bar.quickbar_hidden_bindings, bar.quickbar_show_compass]
	bar.set_quickbar_layout(1, false, 1.0, false, true, Vector2(-1, -1), {}, true)
	bar.set_quickbar_extras(false, 0.0, false, false, bar.quickbar_show_compass)
	# The quickbar test also uses this HUD's click helpers.
	var bar_check = load("res://tools/alloy/quickbar_check.gd")
	bar_check._modifier(bar, KEY_SHIFT, true)
	var issue := await _drop_slot(check, world, visit, desktop, trial, payload)
	if is_instance_valid(bar):
		bar_check._modifier(bar, KEY_SHIFT, false)
		bar.set_quickbar_layout.callv(layout)
		bar.set_quickbar_extras.callv(extras)
		if bar.shown_page != 0 and issue.is_empty(): return "Character shortcut retained Shift"
	return issue

static func _select_row(desktop, window: Window, current: Dictionary, button: Callable, trial: Dictionary) -> Variant:
	var panel = desktop.sheet
	var points := _visible_rows(desktop, current)
	var target := {}
	var longest := 0
	for index in points:
		var row: Dictionary = panel.entry_data[index]
		if row.description.size() <= longest: continue
		var possible := _row_point(window, desktop, current, index, points[index])
		if not possible.is_empty():
			target = possible
			longest = row.description.size()
	if target.is_empty():
		var ui = desktop.owner_ui
		var hits := []
		for index in points:
			var point: Vector2 = panel.get_global_transform_with_canvas() * points[index].get_center()
			hits.append([index, panel.entry_data[index].description.size(), point, _row_pick(window, desktop, current, point),
					is_instance_valid(ui.nui) and ui.nui.blocks_pointer(point), desktop.alloy_spells.blocks_pointer(point)])
		return "No visible selection, panel %s view %s presents %s, row/bytes/point/hit/nui/spells %s" % [
				panel.get_global_rect(), current.view, current.presents, hits]
	if not _row_target(window, desktop, current, target):
		var control = panel.entry_nodes.get(target.index)
		var chat = desktop.owner_ui.chat
		return "Selection %s at %s, view %s vs %s, current %s, control %s hover %s, native %s, chat %s, stock %s/%s, desktop %s" % [
				target.index, target.point, current.view, desktop.sheet_frame.alloy_view,
				is_instance_valid(control) and control.current(), str(control), str(window.gui_get_hovered_control()),
				_row_pick(window, desktop, current, target.point), target.overChat,
				chat._stock_gui_hit(target.point, false), chat._stock_gui_hit(target.point, true),
				desktop.blocks_pointer(target.point)]
	var chosen: Dictionary = panel.entry_data[target.index]
	var point: Vector2 = target.point
	trial.pick = 32 + target.index
	trial.overChat = target.overChat
	trial.visible = points.keys()
	var commands: Array[Dictionary] = []
	var observe := func(message: Dictionary):
		if message.get("kind") == "native-panel": commands.append(message.duplicate())
	desktop.request.connect(observe)
	button.call(window, point, true)
	button.call(window, point, false)
	desktop.request.disconnect(observe)
	var kind := "skill" if current.page == 1 else "feat"
	if commands.size() != 1 or commands[0].panel != kind or commands[0].get(kind + "Id") != chosen.id \
			or commands[0].targetId != desktop.actor_id or commands[0].actorId != desktop.actor_id \
			or commands[0].open != true or panel.selected.get(str(int(current.page))) != chosen.id:
		return "Wrong character row action " + str(commands)
	return chosen

static func _entry_trial(check, world, visit: Dictionary, desktop, proof: Dictionary, button: Callable, current: Dictionary) -> String:
	var window: Window = check.session.root
	var page := int(current.page)
	var source: Dictionary = current.entries
	var initial: Dictionary = source.description
	if source.entry != -1 or source.definition != -1 or initial.inputBytes != 0 or initial.payload != "":
		return "Native description retained a previous selection"
	var trial := {"wheel":[], "drag":{}, "inputs":[]}
	var settled: Variant = await _row_wheel(check, world, visit, desktop, current, trial)
	if settled is String: return settled
	var drag_error := _drag_data(desktop, trial)
	if not drag_error.is_empty(): return drag_error
	var payload: Variant = await _cursor(check, world, visit, desktop, settled, button, trial)
	if payload is String: return payload
	var drop_error := await _drop(check, world, visit, desktop, trial, payload)
	if not drop_error.is_empty(): return drop_error
	# A Shift bank release can start a texture upload. The pre-drag sample
	# is several frames old, so it cannot prove the new layout was presented.
	var released: Variant = check.session._alloy_renderer.stats().get("characterSheet")
	if not released is Dictionary or released.view != current.view: return "Shortcut lost its source record"
	trial.drop.releasedAt = released.presents
	settled = await _present(check, world, visit, desktop, page, current.height, released)
	if settled is String: return settled
	trial.drop.presentedAt = settled.presents
	if settled.view != current.view or settled.entries.entry != -1 or settled.entries.drag != null:
		return "Character shortcut changed sheet view %s -> %s, entry %s, cursor %s" % [
				current.view, settled.view, settled.entries.entry, str(settled.entries.drag)]
	for data in desktop.sheet.state.entries:
		trial.inputs.append({"definition":data.id, "name":data.name, "icon":data.icon, "value":data.get("value"), "canDrag":data.canDrag})
	var row: Variant = _select_row(desktop, window, settled, button, trial)
	if row is String: return row
	var selected: Variant = await _present(check, world, visit, desktop, page, proof.height, settled)
	if selected is String: return selected
	var entry: Dictionary = selected.entries
	var doc: Dictionary = entry.description
	var table := "skills" if page == 1 else "feat"
	var bytes: PackedByteArray = desktop.rules.record_description(table, int(row.id), true)
	if entry.entry != row.entryId or entry.definition != row.id or desktop.sheet.entry_data.get(row.entryId, {}).get("description") != bytes \
			or bytes.is_empty() or doc.inputBytes != bytes.size() or Marshalls.base64_to_raw(doc.payload) != bytes \
			or doc.vertices <= 0 or doc.visibleLines <= 0 or not is_zero_approx(doc.top) \
			or selected.view != current.view or entry.page != source.page or doc.text != initial.text or doc.list != initial.list:
		return "CX selection %d view %s -> %s, page %s -> %s, document %s -> %s, bytes %d/%d, vertices %d, presents %s -> %s" % [
				row.id, current.view, selected.view, source.page, entry.page, initial.text, doc.text,
				doc.inputBytes, bytes.size(), doc.vertices, current.presents, selected.presents]
	var witness := {"view":current.view, "kind":page, "model":entry.model, "page":entry.page, "parent":entry.parent,
			"rows":entry.rows, "roster":entry.roster, "rowInput":trial,
			"initial":initial, "entry":entry.entry, "definition":entry.definition, "description":doc, "stale":false, "scroll":[]}
	proof.entries.append(witness)
	var point: Variant = _point(window, desktop, visit.epoch, 9)
	if point is String: return point
	witness.hit = 9
	var limit := float(doc.total) - float(doc.viewport)
	var previous: Dictionary = selected
	var directions: Array = [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP] if limit >= 1.0 else []
	for direction in directions:
		_wheel(window, point, direction)
		var scrolled: Variant = await _present(check, world, visit, desktop, page, proof.height, previous)
		if scrolled is String: return scrolled
		previous = scrolled
		var next: Dictionary = scrolled.entries.description
		var expected := minf(limit, doc.step * 3.0) if direction == MOUSE_BUTTON_WHEEL_DOWN else 0.0
		if scrolled.view != current.view or scrolled.entries.entry != row.entryId or next.text != doc.text \
				or next.vertices <= 0 or next.payload != doc.payload or absf(next.top - expected) > 0.6:
			return "CX description scroll did not track its own text " + str(next)
		witness.scroll.append({"text":next.text, "top":next.top, "vertices":next.vertices})
	# Refresh from the actual disclosure. Restoring the selection is not a click.
	desktop.refresh_sheet()
	var refreshed: Variant = await _present(check, world, visit, desktop, page, proof.height)
	if refreshed is String: return refreshed
	var restored: Dictionary = refreshed.entries
	if not _reject_rows(visit.epoch, witness, int(current.view)) or not _expired_drag(desktop, trial):
		return "Refreshed character rows accepted a previous view or shortcut"
	trial.refreshRejected = true
	if refreshed.view <= current.view or restored.page == entry.page or restored.description.text == doc.text \
			or restored.description.payload != doc.payload or restored.description.vertices <= 0 \
			or restored.entry != row.entryId or restored.definition != row.id \
			or not _reject_description(visit.epoch, witness, current.view):
		return "Refreshing the disclosed record failed to restore the selected description"
	witness.restored = {"view":refreshed.view, "page":restored.page, "description":restored.description,
			"rows":restored.rows, "roster":restored.roster,
			"entry":restored.entry, "definition":restored.definition, "stale":true}
	return ""

static func _reject_description(generation: int, prior: Dictionary, view: int) -> bool:
	var bytes := Marshalls.base64_to_raw(prior.description.payload)
	var issue: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_description", generation,
			view, int(prior.kind), int(prior.entry), int(prior.definition), bytes)
	return issue is String and not issue.is_empty() and _reject_scroll(generation, view, int(prior.kind))

static func _statistics(desktop, current: Dictionary) -> String:
	var sheet = desktop.sheet
	var frame = desktop.sheet_frame
	var model: Dictionary = sheet.state.model
	var portrait: String = desktop.art.portrait_resource(desktop.sheet_portrait())
	var issue := _godot_clear(desktop, portrait)
	if not issue.is_empty(): return issue
	if not current.has("statistics") or not current.has("entries"): return "Missing CX character page observer"
	var body: Variant = current.statistics
	if current.page != 0:
		if frame.alloy_header.details != null: return "Character detail input survived a page switch"
		return _list_controls(desktop, current) if body == null else "CX retained character statistics on a list page"
	if current.entries != null or frame.alloy_header.description != null or frame.alloy_header.rows != null \
			or not sheet.entry_nodes.is_empty():
		return "A retired Skills/Feats page survived on Character"
	if not body is Dictionary or body.page == 0 or body.parent != current.panel or body.model != "pnl_chrsht_char" \
			or portrait.is_empty() or body.portrait != portrait or body.portraitPart < 0 or body.portraitRecipe < 0 \
			or sheet.state.canLevelUp or body.level != null or body.icons.size() != 6 or body.fields.size() != 25:
		return "Invalid CX character statistics or portrait " + str(body)
	var ids := {}
	ids[body.page] = true
	var icons := {}
	for icon in body.icons:
		if icon.button == 0 or ids.has(icon.button) or icon.parent != body.page or icon.model != "gui_icon_1x1m" \
				or icon.recipe < 0 or icons.has(icon.hook):
			return "Unbound CX ability image " + str(icon)
		icons[icon.hook] = icon.icon
		ids[icon.button] = true
	var expected := {"racealignclass":frame.class_caption(model)}
	for pair in frame.vital_captions(model): expected[pair[0]] = pair[1]
	var tones := {}
	for row in model.abilities:
		var key := str(row.key).to_lower()
		if icons.get(key + "icon") != "gui_chrsht_" + key: return "Wrong CX ability icon for " + key
		expected[ABILITY_LABELS[key]] = row.label
		expected[key + "stat"] = sheet.value(row.score)
		expected[key + "mod"] = sheet.value(row.modifier)
		tones[key + "stat"] = RecordValues.tone(row.adjustment)
		tones[key + "mod"] = RecordValues.tone(row.modifierAdjustment)
	for field in body.fields:
		var tone: Color = tones.get(field.hook, Color.WHITE)
		if field.object == 0 or ids.has(field.object) or field.vertices <= 0 or field.text.is_empty() \
				or expected.get(field.hook) != field.text or field.color.size() != 3 \
				or not Vector3(tone.r, tone.g, tone.b).is_equal_approx(Vector3(field.color[0], field.color[1], field.color[2])):
			return "CX character field differs from %s: %s" % [str(expected.get(field.hook)), str(field)]
		expected.erase(field.hook)
		ids[field.object] = true
	if not expected.is_empty(): return "Missing CX character fields " + str(expected.keys())
	return _details(desktop, body)

static func _shell(desktop, current: Dictionary, page: int) -> String:
	var sheet = desktop.sheet
	var frame = desktop.sheet_frame
	if frame.panel != sheet or frame.alloy_view != current.view or current.scene == 0 or current.camera == 0 \
			or current.panel == 0 or current.title == 0 or current.vertices <= 0 or current.caption.is_empty() \
			or current.caption != sheet.title or current.page != page or current.height != roundi(sheet.size.y) \
			or frame.stage != sheet.alloy_inputs or not frame.stage.is_visible_in_tree():
		return "Invalid CX character sheet owner, title or page " + str(current)
	if sheet.window_column != null or sheet.heading != null or sheet.title_bar != null \
			or "body" in sheet or "notice" in sheet or sheet.content != null:
		return "The generic Godot character record widgets are still installed"
	if current.buttons.size() != BUTTONS.size() or sheet.tabs.size() != 3:
		return "Incomplete character sheet controls"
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
		var control: BaseButton = controls[index]
		if not control.is_visible_in_tree() or control.get_class() != "BaseButton" or control.get_child_count(true) != 0 \
				or control.get_parent() != frame.stage or control.slot != index or not control.hit.is_valid() \
				or desktop.owner_ui.inventory.frame_skin.button_geometry.has(control.get_instance_id()):
			return "Godot still owns artwork for " + node.model
	return _statistics(desktop, current)

static func _present(check, world, visit: Dictionary, desktop, page: int, height: int = -1, after: Dictionary = {}) -> Variant:
	var uploads := 0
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
		# The selected bytes change in the input callback. Only a subsequent
		# CX presentation can attest to that document's glyphs and scroll.
		if not after.is_empty() and current.view == after.view and current.presents <= after.presents: continue
		if current.owner != world.controlled_id or current.subject != world.controlled_id:
			return "Character sheet belongs to a foreign subject"
		if not frame.alloy_header.current_record(desktop.sheet.view_id): continue
		# Only allow a short window for the native image jobs. Verify the
		# current disclosed values as-is, including unknown server fields.
		var body: Variant = current.get("statistics")
		if page in [1, 2] and current.get("entries") is Dictionary and _rows_pending(desktop, current):
			uploads += 1
			if uploads < 60: continue
			return "Visible record rows have no native glyphs or image after submission"
		if page == 0 and body is Dictionary and (body.portraitRecipe < 0 or body.icons.any(func(icon): return icon.recipe < 0)):
			uploads += 1
			if uploads < 60: continue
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
	if index in [9, 13, 14]:
		var header = desktop.sheet_frame.alloy_header
		var details = header.details if sheet.page == 0 else header.description
		var target: Control = details.body if index == 9 else (details.bar.up if index == 13 else details.bar.down)
		if window.gui_get_hovered_control() != target or (target is BaseButton and target.disabled):
			return "Viewport did not reach CX character details control " + str(index)
		return point
	if index == 8:
		if window.gui_get_hovered_control() != sheet.level_button or sheet.level_button.disabled:
			return "Viewport did not reach the CX Level Up button"
		return point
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
	proof.details.resizedHeight = changed.statistics.details.viewport
	if absf(restored.statistics.details.viewport - proof.details.resizedHeight - 20.0) > 0.1:
		return "CX text clipping box did not follow the character sheet resize"
	return ""

static func _wheel(window: Window, point: Vector2, direction: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = direction
	event.position = point
	event.global_position = point
	event.factor = 1.0
	event.pressed = true
	window.push_input(event, true)
	event.pressed = false
	window.push_input(event, true)

static func _scroll(check, world, visit: Dictionary, desktop, proof: Dictionary, button: Callable) -> String:
	var window: Window = check.session.root
	var trial: Dictionary = proof.details
	var expected := 0.0
	var arrow := 14
	var prior := {}
	for sample in 4:
		var current: Variant = await _present(check, world, visit, desktop, 0, proof.height, prior)
		if current is String: return current
		prior = current
		var data: Dictionary = current.statistics.details
		var limit := float(data.total) - float(data.viewport)
		if limit <= 0.0: return "The real character details did not fill their CX viewport"
		var thumb: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_bounds", visit.epoch, int(current.view), 12)
		if not thumb is Rect2 or not thumb.has_area(): return "Missing CX thumb during character scrolling • " + str(thumb)
		trial.samples.append({"view":current.view, "presents":current.presents, "document":data.text, "top":data.top, "height":data.viewport,
				"total":data.total, "step":data.step, "vertices":data.vertices, "thumbY":thumb.position.y})
		if absf(float(data.top) - expected) > 0.6:
			return "CX did not accept character scroll " + str(trial.samples)
		if sample == 3: break
		var index := arrow if sample == 1 else 9
		var point: Variant = _point(window, desktop, visit.epoch, index)
		if point is String: return point
		trial.hits.append(index)
		match sample:
			0:
				_wheel(window, point, MOUSE_BUTTON_WHEEL_DOWN)
				expected = minf(limit, data.step * 3.0)
				# Avoid clicking a disabled arrow on a short real document.
				if limit - expected < 1.0: arrow = 13
			1:
				button.call(window, point, true)
				button.call(window, point, false)
				expected = clampf(data.top + (data.step if arrow == 14 else -data.step), 0.0, limit)
			2:
				_wheel(window, point, MOUSE_BUTTON_WHEEL_UP)
				if data.top > data.step * 3.0 + 0.6:
					_wheel(window, point, MOUSE_BUTTON_WHEEL_UP)
				expected = 0.0
		trial.samples.back().requestedTop = desktop.sheet_frame.alloy_header.details.bar.range_control.value
	var samples: Array = trial.samples
	if samples[1].thumbY <= samples[0].thumbY or samples[2].thumbY == samples[1].thumbY \
			or not is_equal_approx(samples[3].thumbY, samples[0].thumbY):
		return "CX character thumb did not follow the text " + str(samples)
	# Change only this panel's font input. Exercise both installed documents
	# and restore the user's selection without writing preferences.
	var frame = desktop.sheet_frame
	var large: bool = frame.detail_font == "ttf fnt_default_hr 16"
	trial.fonts = []
	var old_view := int(samples[3].view)
	var old_doc := int(samples[3].document)
	for choice in [not large, large]:
		frame.set_large_dialog_font(choice)
		var changed: Variant = await _present(check, world, visit, desktop, 0, proof.height)
		if changed is String: return changed
		var doc: Dictionary = changed.statistics.details
		if changed.view <= old_view or doc.text == old_doc or not _reject_scroll(visit.epoch, old_view):
			return "Character details retained an obsolete font or document"
		trial.fonts.append({"name":doc.font,"document":doc.text,"view":changed.view,"vertices":doc.vertices})
		old_doc = int(doc.text)
		old_view = int(changed.view)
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
	proof.statistics = []
	proof.entries = []
	proof.details = {"samples":[], "hits":[], "stalePage":false, "staleClose":false, "detached":false}
	proof.coverage = []
	visit.characterSheet = proof
	for page in [0, 1, 2, 0]:
		var current: Variant = await _present(check, world, visit, desktop, page)
		if current is String: return current
		if page in [1, 2]:
			for attempt in 300:
				if not desktop.sheet.entry_data.is_empty(): break
				current = await _present(check, world, visit, desktop, page)
				if current is String: return current
			if desktop.sheet.entry_data.is_empty(): return "No disclosed entries on sheet page " + str(page)
		# The panel opens before DensePerf discloses the combat report.
		# Start the gesture sequence on the complete document. Never combine
		# samples across a server replacement or inject rows into the sheet.
		if page == 0 and proof.pages.is_empty():
			for attempt in 300:
				if desktop.sheet.state.model.details.size() > 8: break
				current = await _present(check, world, visit, desktop, page)
				if current is String: return current
			if desktop.sheet.state.model.details.size() <= 8: return "Missing live combat rows for the CX sheet"
		if not proof.views.is_empty():
			var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", visit.epoch, int(proof.views.back()), 0, 0)
			if not stale is String or stale.is_empty(): return "Old sheet view still accepted a pick after a tab change"
			proof.superseded += 1
		proof.pages.append(current.page)
		proof.views.append(current.view)
		proof.presents.append(current.presents)
		if not proof.entries.is_empty():
			var prior: Dictionary = proof.entries.back()
			if not _reject_rows(visit.epoch, prior, int(prior.restored.view)) or not _reject_rows(visit.epoch, prior, int(current.view)) \
					or not _expired_drag(desktop, prior.rowInput):
				return "A switched character tab accepted another page's roster or drag payload"
			prior.rowInput.switchRejected = true
			if not _reject_description(visit.epoch, prior, int(prior.restored.view)) or not _reject_scroll(visit.epoch, int(current.view), int(prior.kind)):
				return "A switched character tab accepted a previous description"
			prior.stale = true
		if page in [1, 2]:
			if not _reject_scroll(visit.epoch, int(current.view)) or not _reject_scroll(visit.epoch, int(proof.details.samples.back().view)):
				return "A list page retained the old character detail text or accepted its scroll request"
			if page == 2: proof.details.stalePage = true
			var selection := await _entry_trial(check, world, visit, desktop, proof, button, current)
			if not selection.is_empty(): return selection
		if page == 0:
			var model: Dictionary = desktop.sheet.state.model
			if not proof.statistics.is_empty() and current.statistics.page == proof.statistics[0].page:
				return "The retired CX statistics page was reused after both list pages"
			if not proof.statistics.is_empty() and (current.statistics.details.text == proof.details.samples.back().document \
					or not is_zero_approx(current.statistics.details.top)):
				return "The returned character details had stale text or scrolling"
			proof.coverage.append({"armorClass":model.armorClass != null, "experience":model.experience != null,
					"nextExperience":model.nextExperience != null, "currentHP":model.currentHP != null,
					"maximumHP":model.maximumHP != null})
		proof.statistics.append(current.statistics)
		if proof.pages.size() == 1:
			proof.panel = current.panel
			proof.portrait = current.statistics.portrait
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
			issue = await _scroll(check, world, visit, desktop, proof, button)
			if not issue.is_empty(): return issue
		elif current.scene != proof.scene or current.camera != proof.camera or current.panel != proof.panel or current.height != proof.height:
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
		var header = desktop.sheet_frame.alloy_header
		if header._record >= 0 or header._subject >= 0 or header._pixel.is_valid() \
				or header.rows != null or not desktop.sheet.entry_nodes.is_empty() \
				or not proof.entries.any(func(row): return not row.rowInput.wheel.is_empty()):
			return "Character row inputs remained active or no disclosed list overflowed"
		if desktop.sheet_frame.alloy_header.description != null or not proof.entries.any(func(row): return not row.scroll.is_empty()):
			return "Character descriptions remained active or no installed description scrolled"
		for prior in proof.entries:
			if not _reject_rows(visit.epoch, prior, int(prior.restored.view)) or not _expired_drag(desktop, prior.rowInput):
				return "Closed sheet accepted a retired roster or drag"
			prior.rowInput.closeRejected = true
			if not _reject_description(visit.epoch, prior, int(prior.restored.view)):
				return "Closed sheet accepted a stale description"
			prior.staleClose = true
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", visit.epoch, view, pixel.x, pixel.y)
		if not stale is String or stale.is_empty(): return "Retired character sheet accepted a pick"
		proof.stale = true
		if desktop.sheet_frame.alloy_header.details != null or not _reject_scroll(visit.epoch, view):
			return "Character detail controls or native scroll state survived closure"
		proof.details.staleClose = true
		proof.details.detached = true
		var refused: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_character", visit.epoch, view,
				current.statistics.portrait, "")
		if not refused is String or refused.is_empty() or session._alloy_renderer.stats().characterSheet != null \
				or desktop.sheet.wanted or desktop.sheet.visible:
			return "A retired view accepted another character page or reopened the sheet"
		stop_observing(desktop)
		if not visit.sheetArt.requests.is_empty(): return "Godot requested sheet art during close"
		proof.staleCharacter = true
		proof.detached = true
	return ""
