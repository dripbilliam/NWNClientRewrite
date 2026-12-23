extends RefCounted
## Run only during the isolated GodotQuick3 inventory trial. The script
## grants and withdraws the relationship. No local creature is installed.
const Check = preload("res://tools/alloy/sheet_check.gd")
var proof: Dictionary
var _watch := {}
var _shortcuts: Array
const Menu = preload("res://tools/alloy/associate_menu_check.gd")
var _menu := {}
var _pending := {}

func open(check, world, visit: Dictionary, actor: int, speaker: int) -> String:
	var desktop = check.session.gameplay_ui.desktop
	if _menu.is_empty() and (desktop.sheet.wanted or desktop.current_sheet_target() != null or desktop.sheet_frame.alloy_view >= 0):
		return "A previous character sheet is still active"
	var step := Menu.step(check, world, visit, speaker, _menu)
	if step != "opened": return step
	if desktop.current_sheet_target() != speaker: return "The menu opened the wrong record"
	var scope: Dictionary = desktop.sheet_request_scope()
	if scope.get("targetId") != speaker or actor == speaker or actor != desktop.actor_id:
		return "Wrong associate record request owner"
	if _watch.is_empty():
		proof = {"actor":actor, "target":speaker, "actorLifetime":scope.recordActorLifetime,
				"targetLifetime":scope.recordTargetLifetime, "pages":[], "closed":false, "retired":false,
				"protected":false, "stale":false, "menus":[]}
		_shortcuts = desktop.quick_bindings.duplicate(true)
		Check.observe(desktop, _watch)
	elif scope.recordActorLifetime != proof.actorLifetime or scope.recordTargetLifetime != proof.targetLifetime:
		return "The associate record changed identity during the visit"
	proof.menus.append(_menu)
	_menu = {}
	return "opened"

func _protected(desktop, current: Dictionary) -> String:
	var sheet = desktop.sheet
	var model: Dictionary = sheet.state.model
	if model.experience != null or model.nextExperience != null or model.armorClass != null \
			or sheet.state.canLevelUp or sheet.level_button.visible or _shortcuts != desktop.quick_bindings:
		return "A companion inherited player-only fields or changed the player's shortcuts"
	if current.page == 0: return ""
	if current.entries.drag != null: return "An associate shortcut cursor was published"
	for index in sheet.entry_nodes:
		var node = sheet.entry_nodes[index]
		var data := {"kind":"record-entry", "viewId":sheet.view_id, "entryId":index}
		if sheet.entry_data[index].canDrag or node.drag_data() != null or sheet.can_drag(data) \
				or not desktop.quickbar_drag_binding(data).is_empty():
			return "The associate's record authorized a player shortcut"
	return ""

# A companion can be inspected, but crossing the drag threshold must not
# start the player's shortcut drag. Release over the description, then click
# the same picked row and wait for CX to present its real language-table bytes.
func _select(window: Window, desktop, current: Dictionary, button: Callable) -> String:
	var panel = desktop.sheet
	var entry: Dictionary = current.entries
	var visible := Check._visible_rows(desktop, current)
	var body: Variant = Check._row_bounds(desktop, current, 9)
	if not visible.has(0) or not body is Rect2 or not body.has_area() or entry.entry != -1 \
			or entry.definition != -1 or entry.description.inputBytes != 0 or window.gui_is_dragging():
		return "Missing initial unselected companion row or description"
	var hit := Check._row_point(window, desktop, current, 0, visible[0])
	if hit.is_empty() or not Check._row_target(window, desktop, current, hit):
		return "The companion row did not receive the CX hit"
	# A current, valid companion hit must also be rejected at the native
	# client boundary if the player drag callback arrives for that row.
	var size := window.get_visible_rect().size
	var denied: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_drag", desktop.generation,
			int(current.view), int(current.page), 0, int(hit.point.x), int(hit.point.y), int(size.x), int(size.y))
	if not denied is String or not denied.contains("read-only"):
		return "Native drag accepted a companion row or rejected the wrong input " + str(denied)
	var row: Dictionary = panel.entry_data[0]
	var outside: Vector2 = panel.get_global_transform_with_canvas() * body.get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = outside
	motion.global_position = outside
	motion.relative = outside - hit.point
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	if motion.relative.length() < 20 or Check._row_pick(window, desktop, current, outside) != 9:
		return "No safe exit from the read-only row"
	var commands: Array[Dictionary] = []
	var observe := func(message: Dictionary):
		if message.get("kind") in ["native-panel", "native-quickbar-assign"]: commands.append(message.duplicate())
	desktop.request.connect(observe)
	button.call(window, hit.point, true)
	window.push_input(motion, true)
	var blocked := not window.gui_is_dragging() and window.gui_get_drag_data() == null
	if window.gui_is_dragging(): window.gui_cancel_drag()
	button.call(window, outside, false)
	blocked = blocked and commands.is_empty() and not panel.selected.has(str(int(current.page))) \
			and Check._row_target(window, desktop, current, hit)
	if blocked:
		button.call(window, hit.point, true)
		button.call(window, hit.point, false)
	desktop.request.disconnect(observe)
	if not blocked: return "A read-only drag changed selection, started a shortcut or lost the CX row " + str(commands)
	var kind := "skill" if current.page == 1 else "feat"
	if commands.size() != 1 or commands[0].get("panel") != kind or commands[0].get(kind + "Id") != row.id \
			or commands[0].get("open") != true or commands[0].get("actorId") != proof.actor \
			or commands[0].get("targetId") != proof.target or commands[0].get("recordActorLifetime") != proof.actorLifetime \
			or commands[0].get("recordTargetLifetime") != proof.targetLifetime or panel.selected.get(str(int(current.page))) != row.id:
		return "Incorrect companion inspection command " + str(commands)
	_pending = {"definition":row.id, "view":current.view, "before":current.presents, "dragBlocked":blocked, "nativeDenied":true}
	return ""

func _description(desktop, current: Dictionary) -> String:
	var entry: Dictionary = current.entries
	var doc: Dictionary = entry.description
	var table := "skills" if current.page == 1 else "feat"
	var bytes: PackedByteArray = desktop.rules.record_description(table, _pending.definition, true)
	if current.view != _pending.view or entry.entry != 0 or entry.definition != _pending.definition \
			or bytes.is_empty() or desktop.sheet.entry_data[0].description != bytes or doc.inputBytes != bytes.size() \
			or Marshalls.base64_to_raw(doc.payload) != bytes or doc.vertices <= 0 or doc.visibleLines <= 0 or not is_zero_approx(doc.top):
		return "CX did not present the selected companion description " + str([current.view, entry.entry, entry.definition, doc.inputBytes, doc.vertices])
	_pending.descriptionBytes = doc.inputBytes
	_pending.presents = current.presents
	return ""

func page(window: Window, desktop, current: Variant, epoch: int, button: Callable) -> String:
	var panel = desktop.sheet
	var index: int = proof.pages.size()
	var expected: int = [0, 1, 2, 0][index]
	if desktop.actor_id != proof.actor or desktop.current_sheet_target() != proof.target or panel.page != expected:
		return "Lost the current associate record"
	if not current is Dictionary or current.page != expected or not panel.is_visible_in_tree() or current.presents < 2 \
			or not desktop.sheet_frame.alloy_header.current_record(panel.view_id): return ""
	if current.owner != proof.actor or current.subject != proof.target or not current.caption.contains("Native Speaker"):
		return "Wrong native character record " + str([current.owner, current.subject, current.caption])
	var inv: Dictionary = desktop.sheet_character().get("inventoryStats", {})
	if expected == 0:
		if not inv.has("fields70") or current.statistics == null: return ""
		if current.statistics.portraitRecipe < 0 or current.statistics.icons.any(func(icon): return icon.recipe < 0): return ""
	else:
		if current.entries == null or Check._rows_pending(desktop, current): return ""
		if expected == 1 and not inv.has("skills"): return ""
		if expected == 2 and panel.entry_data.is_empty(): return ""
	var error := Check._shell(desktop, current, expected)
	if not error.is_empty(): return error
	error = _protected(desktop, current)
	if not error.is_empty(): return error
	var icons := 0
	var ids := []
	if expected == 0:
		icons = current.statistics.icons.size()
	else:
		for row in current.entries.rows:
			ids.append(row.definition)
			if row.image != 0 and row.recipe >= 0: icons += 1
	var sample := {"owner":current.owner, "subject":current.subject, "page":expected, "view":current.view,
			"panel":current.panel, "scene":current.scene, "presents":current.presents, "caption":current.caption,
			"rows":ids.size(), "definitions":ids, "icons":icons, "level":panel.level_button.visible}
	if expected != 0:
		if _pending.is_empty(): return _select(window, desktop, current, button)
		if current.presents <= _pending.before and current.view == _pending.view: return ""
		error = _description(desktop, current)
		if not error.is_empty(): return error
		sample.selection = _pending
		_pending = {}
	else:
		sample.scores = panel.state.model.abilities.map(func(ability): return ability.score)
	if index == 3:
		if current.panel == proof.pages[0].panel or current.scene == proof.pages[0].scene:
			return "The reopened associate sheet retained a retired native owner"
		proof.pages.append(sample)
		return ""
	var slot: int = [2, 3, 0][index]
	var at: Variant = Check._point(window, desktop, epoch, slot)
	if at is String: return at
	button.call(window, at, true)
	button.call(window, at, false)
	if (slot == 0 and panel.wanted) or (slot != 0 and panel.page != slot - 1):
		return "The native associate control did not receive the click"
	proof.pages.append(sample)
	return ""

func retired(desktop, current: Variant, epoch: int, withdrawn: bool) -> String:
	var panel = desktop.sheet
	if current != null or panel.visible or panel.wanted or desktop.sheet_frame.alloy_view >= 0: return ""
	var header = desktop.sheet_frame.alloy_header
	if desktop.actor_id != proof.actor or desktop.current_sheet_target() != null or not desktop.sheet_context.is_empty() \
			or not panel.entry_nodes.is_empty() or "image_nodes" in panel or desktop.quick_bindings != _shortcuts \
			or header._record >= 0 or header._subject >= 0 or header._pixel.is_valid() \
			or header.rows != null or header.description != null or header.details != null:
		return "The retired associate retained a gameplay or rendering owner"
	for sample in proof.pages:
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", epoch, int(sample.view), 0, 0)
		if not stale is String or stale.is_empty(): return "The old associate sheet still accepts a pick"
	if not withdrawn:
		proof.closed = true
		return ""
	if desktop.open_character_record(proof.target) or panel.wanted or not _watch.sheetArt.requests.is_empty():
		return "The withdrawn creature reopened or requested Godot artwork"
	Check.stop_observing(desktop)
	proof.protected = true
	proof.stale = true
	proof.retired = true
	return ""
