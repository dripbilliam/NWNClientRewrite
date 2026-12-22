extends RefCounted
## First-visit Level Up only. Keep the native parent and the original server
## request alive while reading Info and choosing or removing a bonus feat.
const Lists = preload("res://tools/alloy/chooser_feats_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")

var _initial: Dictionary
var _info := -1
var _family := -1
var _choice := -1
var _pixel := Vector2i.ZERO
var _scope: Array
var _scrolls := 0

func _begin(pane, evidence: Dictionary) -> String:
	_initial = pane.model.duplicate(true)
	if not _initial.selected.is_empty() or _initial.remaining != evidence.normal + evidence.bonus \
			or _initial.known.is_empty() or _initial.known[0].enabled or pane.popup.wanted or pane.popup is Control:
		return "Level Feats did not open with the original Known list and live bonus"
	for i in _initial.available.size():
		var entry: Dictionary = _initial.available[i]
		if not entry.enabled: continue
		if entry.has("children"):
			if entry.children.is_empty(): continue
			if _family < 0 or entry.children.size() > _initial.available[_family].children.size():
				_family = i
			continue
		if _info < 0 and entry.icon is String and not entry.icon.is_empty() \
				and not pane.data_text.raw({"strRef":int(entry.description) & 0xffffffff}).is_empty():
			_info = i
	if _info < 0: return "No eligible Fighter feat with live information"
	evidence.merge({"available":_initial.available.size(), "known":_initial.known.size(),
			"remaining":_initial.remaining, "groupAvailable":_family >= 0, "infoIndex":_info})
	if _family >= 0:
		var family: Dictionary = _initial.available[_family]
		var tables: Dictionary = pane._creator.source_runtime.source_owner.tables
		evidence.blankRows = []
		for child in family.children:
			var ref := preload("res://systems/native_data/creation_feat_tables.gd").integer(tables.feat, child.id, "FEAT")
			if not ref.ready or not ref.ok: return "Level Feats group source is unavailable"
			var tlk: Dictionary = pane.data_text.fetch_reference(int(ref.value) & 0xffffffff)
			if child.name != tlk.text: return "Level Feats group entry differs from active text"
			if child.name.strip_edges().is_empty():
				evidence.blankRows.append({"id":child.id,"ref":ref.value,"found":tlk.found,"custom":pane.data_text.custom.count})
		var layer: Dictionary = pane.catalog.location("feat", 2017).get("layer", {})
		evidence.featLayer = layer.get("kind","")
		evidence.featRows = tables.feat.orderedRows.size()
		# Never choose an unlabeled command. Still open and verify that
		# every source row survives unchanged, then use the real Cancel.
		evidence.emptyGroup = evidence.blankRows.size() == family.children.size()
		if not evidence.emptyGroup:
			_choice = 1 if family.children.size() > 1 else 0
			if family.children[_choice].name.strip_edges().is_empty():
				_choice = family.children.find_custom(func(child): return not child.name.strip_edges().is_empty())
		evidence.id = _initial.available[_info].id if evidence.emptyGroup else family.children[_choice].id
		evidence.groupIndex = _family
	else:
		evidence.id = _initial.available[_info].id
	evidence.step = "hover"
	return ""

func _row(session, pane, lists: Dictionary, index: int, evidence: Dictionary) -> String:
	var known: bool = evidence.step == "remove"
	var kind := "known" if known else "available"
	var native: Dictionary = lists[kind]
	var slot := (400000 if known else 100000) + index
	var row: Rect2 = pane.slot_bounds(slot)
	var arrow: Rect2 = pane.slot_bounds(slot + 100000)
	if not row.has_area() or row.size.y < native.step * 0.6 or not arrow.has_area():
		var side := int(known)
		var viewport: Rect2 = pane.slot_bounds(28 + side)
		if not viewport.has_area(): return "Missing Level Feats viewport"
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		var before: int = pane._lists[side].top
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		_scrolls += 1
		if before == pane._lists[side].top or _scrolls > native.count: return "Level Feats scroll missed the requested row"
		return ""
	_scrolls = 0
	var live: Dictionary = native.rows[index]
	if not native.clipped or live.nameVertices <= 0: return ""
	if not live.enabled: return "Chosen Level Feats row is unavailable"
	if evidence.step == "hover":
		if pane.pick(row.get_center()) != slot: return "Level Feats row did not receive the pointer"
		var motion := InputEventMouseMotion.new()
		motion.position = row.get_center()
		motion.global_position = motion.position
		evidence.hoverFrame = session._alloy_renderer.frame_count
		session.root.push_input(motion, true)
		if pane._hint != slot: return "Level %s row missed the motion event" % pane.level_stage
		evidence.step = "hovered"
		return ""
	var info: bool = evidence.step == "hovered"
	if info:
		# Godot can finish a draw while CX is still on the pre-motion frame.
		if session._alloy_renderer.frame_count <= evidence.hoverFrame:
			evidence.samePresentation = true
			return ""
		evidence.hoverPresented = session._alloy_renderer.frame_count
		if not live.infoVisible: return "Level %s hover did not expose Info (slot %d, hit %d)" % [pane.level_stage, slot, pane._hint]
	var tag := kind + ":" + str(index) + (":info" if info else ":arrow")
	var point: Vector2 = pane.bounds(tag).get_center()
	_pixel = session._alloy_renderer._pointer_pixel(point, session.root.get_final_transform(), session.root.size)
	if not session.probe_browser_click(pane, tag, slot + (200000 if info else 100000)):
		return "Level Feats information or arrow missed"
	if info or (not known and index == _family):
		if not pane.popup.wanted or pane.popup.information != info or pane.popup.entry != _initial.available[index] \
				or not pane.popup.is_current() or pane.popup.scope != pane.popup_identity or pane.popup.scope == _scope:
			return "Level Feats did not admit the popup for the chosen row"
		_scope = pane.popup.scope.duplicate()
		evidence.step = "info" if info else "group"
	else:
		evidence.step = "removed" if known else "granted"
	return ""

func modal(session, pane, draw: Dictionary, evidence: Dictionary) -> String:
	var popup = pane.popup
	var info: bool = evidence.step == "info"
	if evidence.step not in ["info", "group", "selected"] or not popup.wanted or not popup.is_current() \
			or popup.information != info or pane.popup_identity != _scope or popup.scope != _scope \
			or not popup.modal_lease.admits() or pane.available() or pane.model != _initial:
		return "Level Feats popup lost ownership or altered the covered draft"
	if not popup.available(): return ""
	var parent: Dictionary = draw.levelPanel
	var notice: Variant = draw.get("levelNotice")
	if not notice is Dictionary or notice.view != popup.view or notice.role != (26 if info else 27) \
			or not notice.featPopup is Dictionary or notice.scene <= 0 or notice.camera <= 0 or notice.panel <= 0 \
			or notice.pending or draw.levelShown or not draw.levelNoticeShown or not parent.pending \
			or parent.enabled != 0 or parent.issued != 0 or pane.presented:
		return "Level Feats popup did not own the sole native input surface"
	if notice.issued <= 0 or notice.presents <= 0: return ""
	var blocked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", pane.view, _pixel.x, _pixel.y)
	if blocked != -1 or ClassDB.class_call_static(&"NwnAlloy", &"level_presented", pane.view) != 0:
		return "Covered Level Feats still received input"
	var body: Dictionary = notice.featPopup
	if body.text <= 0 or body.list <= 0 or body.rail.bar <= 0: return "Missing Level Feats popup body"
	var empty: bool = not info and evidence.emptyGroup
	if body.lines <= 0 or (not empty and body.vertices <= 0): return ""
	var entry: Dictionary = _initial.available[_info if info else _family]
	var raw: String
	if info:
		raw = pane.data_text.raw({"strRef":int(entry.description) & 0xffffffff})
		if popup.description() != raw or body.final or body.image <= 0 or body.icon.to_lower() != entry.icon.to_lower():
			return "Level Feats information does not match its catalog entry"
		if not body.resident or body.recipe < 0 or body.texture <= 0: return ""
	else:
		raw = "".join(entry.children.map(func(child): return child.name))
		var selected := _choice if evidence.step == "selected" or entry.children.size() == 1 else -1
		if body.count != entry.children.size() or popup.selected != selected or body.selected != selected \
				or (int(notice.enabled) & 1) != int(selected >= 0) or body.selectionColor != (-1 if selected < 0 else 1):
			return "Level Feats group selection or OK state changed before the pick"
		# RequestDescription has no text scene to submit for an all-empty page.
		if body.lines != entry.children.size() or body.clipped == empty: return "Unexpected Level Feats group document"
		if empty and (body.inputBytes != 0 or body.vertices != 0): return "Unexpected group text for unresolved names"
		if evidence.step == "group" and not empty:
			if not session.probe_browser_click(popup, "row:" + str(_choice), 1000 + _choice) or popup.selected != _choice:
				return "Level Feats group selection missed"
			if selected < 0 and (popup.presented or popup.available()):
				return "Level Feats group accepted a selection before presentation"
			evidence.step = "selected"
			return ""
	var encoded := Encoding.encode(raw, 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty() != empty or body.inputBytes != encoded.bytes.size():
		return "Level Feats popup text differs from the selected source"
	var receipt := {"view":popup.view, "role":notice.role, "inputBytes":body.inputBytes,
			"vertices":body.vertices, "covered":true, "presents":notice.presents}
	if info:
		evidence.info = receipt
	else:
		receipt.merge({"count":body.count, "selected":body.selected, "lines":body.lines, "clipped":body.clipped, "cancelled":empty})
		evidence.group = receipt
	var command := "closebutton" if info else ("cancelbutton" if empty else "okbutton")
	if not session.probe_browser_click(popup, command, 1 if empty else 0):
		return "Level Feats popup close missed"
	evidence.step = "closed" if info else ("cancelled" if empty else "granted")
	return ""

func _returned(pane, draw: Dictionary, receipt: Dictionary) -> String:
	if draw.levelNoticeRetired != receipt.view or pane.popup.wanted or pane.popup.view > 0 \
			or pane.popup.modal_lease.active or not pane.popup_identity.is_empty():
		return "Level Feats popup did not return its lease"
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", int(receipt.view), 0, 0)
	var key: Variant = ClassDB.class_call_static(&"NwnAlloy", &"level_presented", int(receipt.view))
	if not hit is String or "Stale" not in hit or not key is String or "Stale" not in key:
		return "Level Feats popup remained active after close"
	receipt.stale = true
	receipt.returnedView = pane.view
	return ""

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var panel: Dictionary = draw.levelPanel
	var native: Dictionary = panel.feats
	var model: Dictionary = pane.model
	if native.remaining != str(int(model.remaining)) or bool(int(panel.enabled) & 1) != model.canAccept \
			or native.available.scene == native.known.scene or native.available.camera == native.known.camera:
		return "Level Feats lists or budget diverged from the draft"
	for kind in ["available", "known"]:
		var issue := Lists.check_list(pane, native[kind], kind, controls[7 if kind == "available" else 9])
		if not issue.is_empty(): return issue
	if evidence.step == "opening": return _begin(pane, evidence)
	if evidence.step in ["info", "group", "selected"]: return "Level Feats popup disappeared before close"
	if evidence.step in ["granted", "protected", "remove"]:
		if model.selected != [evidence.id] or model.remaining != evidence.remaining - 1 \
				or model.known.size() != evidence.known + 1 or model.known.slice(0, evidence.known) != _initial.known \
				or model.known[-1].id != evidence.id or not model.known[-1].enabled:
			return "Level Feats did not grant exactly the requested choice"
		if evidence.step == "granted":
			if evidence.groupAvailable and not evidence.emptyGroup:
				var problem := _returned(pane, draw, evidence.group)
				if not problem.is_empty(): return problem
			evidence.granted = true
			evidence.afterGrant = model.remaining
			if not session.probe_browser_click(pane, "known:0:arrow", 500000): return "Missing protected feat hit"
			evidence.step = "protected"
			return ""
		if pane.selected.known != -1: return "A protected feat click changed the selection"
		evidence.baselineProtected = true
		evidence.step = "remove"
		return _row(session, pane, native, evidence.known, evidence)
	if model != _initial: return "Inspection or removal changed the original level-up draft"
	match evidence.step:
		"hover", "hovered":
			return _row(session, pane, native, _info, evidence)
		"closed":
			var problem := _returned(pane, draw, evidence.info)
			if not problem.is_empty(): return problem
			evidence.step = "grant"
		"cancelled":
			var problem := _returned(pane, draw, evidence.group)
			if not problem.is_empty(): return problem
			evidence.step = "ordinary"
		"grant", "ordinary":
			return _row(session, pane, native, _family if evidence.groupAvailable and evidence.step == "grant" else _info, evidence)
		"removed":
			evidence.removed = true
			evidence.step = "cancel"
		_: return "Unexpected Level Feats step"
	return ""
