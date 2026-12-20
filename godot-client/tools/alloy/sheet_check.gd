extends RefCounted

# Isolated SelfActions invocation. Exercise the shell and statistics page.
const Presenter = preload("res://tools/alloy/live_world.gd")
const Pointer = preload("res://tools/alloy/party_tooltip_check.gd")
const RecordValues = preload("res://systems/native_data/character_record_values.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const ABILITY_LABELS := {"str":"lstrength", "dex":"ldexterity", "con":"lconstitution",
		"int":"lintelligence", "wis":"lwisdom", "cha":"lcharisma"}
const BUTTONS := ["ctl_btn_x", "ctl_chr_btn_tab1", "ctl_chr_btn_tab2", "ctl_chr_btn_tab3", "ctl_chrsht_resiz"]

# The same raster may already belong to a different window. Observe bind()
# before the pin click so even an immediate shared-cache hit is visible.
static func observe(desktop, visit: Dictionary) -> void:
	var portrait: String = desktop.art.portrait_resource(desktop.sheet_portrait())
	var watch := {"portrait":portrait, "existing":[], "requests":[]}
	visit.sheetArt = watch
	for art in [desktop.sheet_frame.frame.art, desktop.art]:
		var image: Texture2D = art.textures.get(portrait)
		watch.existing.append(str(image.get_instance_id()) if image != null else "")
		var event := func(key: String):
			if key == portrait or key.begins_with("gui_chrsht_") or key.begins_with("gui:pnl_chrsht_char:") \
					or key.begins_with("gui:ctl_chrsht_lvlup:") or key.begins_with("gui:ctl_chrsht_lstbx:"):
				watch.requests.append(key)
		art.binding_requested.connect(event)
		art.set_meta(&"sheet_check_watch", event)
	desktop.sheet.set_meta(&"sheet_art_proof", watch)

static func _godot_clear(desktop, portrait: String) -> String:
	var frame = desktop.sheet_frame
	var sheet = desktop.sheet
	var level: Button = sheet.level_button
	if frame.detail_fonts != null or sheet.active_scrolls.has("details") or frame.resizable_scrolls.has("details"):
		return "The old Godot character detail font or scroll container is still active"
	if not frame.icon_warm_targets.is_empty() or level.visible or not level.text.is_empty() or level.icon != null \
			or frame.frame.button_geometry.has(level.get_instance_id()):
		return "Godot still prepared character icons or a level control"
	for key in sheet.image_nodes:
		if key == "portrait" or key.begins_with("ability:"):
			return "Godot still bound the character image " + key
	if sheet.page == 0 and (not frame.labels.is_empty() or not frame.current_icon_bindings().is_empty() \
			or not frame.image_requests.is_empty() or not sheet.image_nodes.is_empty()):
		return "Character page still has Godot image or caption owners"
	# Check both art owners. The painter loaded the frame and prewarmed
	# abilities, whereas the desktop bound the actual portrait and icons.
	var watch: Dictionary = sheet.get_meta(&"sheet_art_proof")
	if watch.portrait != portrait or not watch.requests.is_empty(): return "Unexpected Godot sheet bindings " + str(watch)
	var keys: Array = frame.prewarmed_page_keys.duplicate()
	var owners := [frame.frame.art, desktop.art]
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
				or key.begins_with("gui:ctl_chrsht_lvlup:") or key.begins_with("gui:ctl_chrsht_lstbx:"):
			return "Godot prepared character sheet art " + key
	return ""

static func _details(desktop, body: Dictionary) -> String:
	var frame = desktop.sheet_frame
	var panel = desktop.sheet
	var owner = frame.alloy_header.details
	if owner == null or not owner.body.is_visible_in_tree() or not owner.bar.is_visible_in_tree() \
			or not owner.bar.alloy_input or not owner.bar.alloy_bounds_ready or owner.bar.range_control.visible \
			or owner.bar.rail != null or owner.bar.thumb != null or owner.bar.scroll != null \
			or not frame.bars.is_empty() or not panel.active_scrolls.is_empty() \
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

static func _reject_scroll(generation: int, view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_detail_metrics", generation, view, 0)
	return result is String and not result.is_empty()

static func _statistics(desktop, current: Dictionary) -> String:
	var sheet = desktop.sheet
	var frame = desktop.sheet_frame
	var model: Dictionary = sheet.state.model
	var portrait: String = desktop.art.portrait_resource(desktop.sheet_portrait())
	var issue := _godot_clear(desktop, portrait)
	if not issue.is_empty(): return issue
	if not current.has("statistics"): return "Missing CX statistics observer"
	var body: Variant = current.statistics
	if current.page != 0:
		if frame.alloy_header.details != null: return "Character detail input survived a page switch"
		return "" if body == null else "CX retained character statistics on a list page"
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
			or not is_instance_valid(frame.page_root) or not frame.page_root.is_visible_in_tree():
		return "Invalid CX character sheet owner, title or page " + str(current)
	if sheet.window_column != null or sheet.heading != null or sheet.title_bar != null \
			or sheet.body != null or sheet.notice != null or sheet.content != null:
		return "The generic Godot character record widgets are still installed"
	if current.buttons.size() != BUTTONS.size() or sheet.tabs.size() != 3:
		return "Incomplete character sheet controls"
	for resource in BUTTONS + ["pnl_chrsht", "pnl_chrsht_char", "ctl_chrsht_lvlup", "ctl_chrsht_lstbx"]:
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
	return _statistics(desktop, current)

static func _present(check, world, visit: Dictionary, desktop, page: int, height: int = -1) -> Variant:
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
		if current.owner != world.controlled_id or current.subject != world.controlled_id:
			return "Character sheet belongs to a foreign subject"
		if not frame.alloy_header.current_record(desktop.sheet.view_id): continue
		# Only allow a short window for the native image jobs. Verify the
		# current disclosed values as-is, including unknown server fields.
		var body: Variant = current.get("statistics")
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
		var details = desktop.sheet_frame.alloy_header.details
		var target: Control = details.body if index == 9 else (details.bar.up if index == 13 else details.bar.down)
		if window.gui_get_hovered_control() != target or (target is BaseButton and target.disabled):
			return "Viewport did not reach CX character details control " + str(index)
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
	for sample in 4:
		var current: Variant = await _present(check, world, visit, desktop, 0, proof.height)
		if current is String: return current
		var data: Dictionary = current.statistics.details
		var limit := float(data.total) - float(data.viewport)
		if limit <= 0.0: return "The real character details did not fill their CX viewport"
		var thumb: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_bounds", visit.epoch, int(current.view), 12)
		if not thumb is Rect2 or not thumb.has_area(): return "Missing CX thumb during character scrolling • " + str(thumb)
		trial.samples.append({"view":current.view, "document":data.text, "top":data.top, "height":data.viewport,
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
	proof.details = {"samples":[], "hits":[], "stalePage":false, "staleClose":false, "detached":false}
	proof.coverage = []
	visit.characterSheet = proof
	for page in [0, 1, 2, 0]:
		var current: Variant = await _present(check, world, visit, desktop, page)
		if current is String: return current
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
		if page in [1, 2]:
			if not _reject_scroll(visit.epoch, int(current.view)) or not _reject_scroll(visit.epoch, int(proof.details.samples.back().view)):
				return "A list page retained the old character detail text or accepted its scroll request"
			if page == 2: proof.details.stalePage = true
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
		for art in [desktop.sheet_frame.frame.art, desktop.art]:
			art.binding_requested.disconnect(art.get_meta(&"sheet_check_watch"))
			art.remove_meta(&"sheet_check_watch")
		desktop.sheet.remove_meta(&"sheet_art_proof")
		if not visit.sheetArt.requests.is_empty(): return "Godot requested sheet art during close"
		proof.staleCharacter = true
		proof.detached = true
	return ""
