extends RefCounted
## Run only during the isolated GodotQuick3 inventory trial. The script
## grants and withdraws the relationship. No local creature is installed.
const Check = preload("res://tools/alloy/sheet_check.gd")
var proof: Dictionary
var _watch := {}
var _shortcuts: Array

func open(desktop, actor: int, speaker: int) -> String:
	if desktop.sheet.wanted or desktop.current_sheet_target() != null or desktop.sheet_frame.alloy_view >= 0:
		return "A previous character sheet is still active"
	if not desktop.open_character_record(speaker) or desktop.current_sheet_target() != speaker:
		return "The current controlled creature could not open its associate record"
	var scope: Dictionary = desktop.sheet_request_scope()
	if scope.get("targetId") != speaker or actor == speaker or actor != desktop.actor_id:
		return "Wrong associate record request owner"
	if _watch.is_empty():
		proof = {"actor":actor, "target":speaker, "actorLifetime":scope.recordActorLifetime,
				"targetLifetime":scope.recordTargetLifetime, "pages":[], "closed":false, "retired":false,
				"protected":false, "stale":false}
		_shortcuts = desktop.quick_bindings.duplicate(true)
		Check.observe(desktop, _watch)
	elif scope.recordActorLifetime != proof.actorLifetime or scope.recordTargetLifetime != proof.targetLifetime:
		return "The associate record changed identity during the visit"
	return ""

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
	if desktop.actor_id != proof.actor or desktop.current_sheet_target() != null or not desktop.sheet_context.is_empty() \
			or not panel.entry_nodes.is_empty() or not panel.image_nodes.is_empty() or desktop.quick_bindings != _shortcuts:
		return "The retired associate retained a gameplay or rendering owner"
	for sample in proof.pages:
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"sheet_pick", epoch, int(sample.view), 0, 0)
		if not stale is String or stale.is_empty(): return "The old associate sheet still accepts a pick"
	if not withdrawn:
		proof.closed = true
		return ""
	if desktop.open_character_record(proof.target) or panel.wanted or not _watch.sheetArt.requests.is_empty():
		return "The withdrawn creature reopened or requested Godot artwork"
	for art in [desktop.sheet_frame.frame.art, desktop.art]:
		art.binding_requested.disconnect(art.get_meta(&"sheet_check_watch"))
		art.remove_meta(&"sheet_check_watch")
	panel.remove_meta(&"sheet_art_proof")
	proof.protected = true
	proof.stale = true
	proof.retired = true
	return ""
