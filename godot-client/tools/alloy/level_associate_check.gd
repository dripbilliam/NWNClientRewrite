extends "res://tools/alloy/level_feats_check.gd"
## First Wizard visit only. Accept the two draft additions and open the
## actual UTC-backed familiar record. Never accept or submit a familiar.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Children = preload("res://systems/native_data/level_up_child_models.gd")

var _changes: Dictionary
var _original: Array
var _ticket: Array
var _name_revision := -1
var _replacement := ""
var _record_probe := preload("res://tools/alloy/chooser_record_check.gd").new()

func _record_tab(session, pane, sheet: Dictionary, evidence: Dictionary) -> String:
	var page: int = _record_probe._page
	var entries: Array = pane.record.entries
	if pane.preview_serial != evidence.previewSerial or sheet.page != page or pane.record_index != page \
			or sheet.parent <= 0 or sheet.tabs.size() != 4 or sheet.tabs[page].clip != "checkedup" \
			or not sheet.roster is Dictionary or sheet.roster.list <= 0 or sheet.roster.count != entries.size() \
			or sheet.rows.size() != entries.size() or not sheet.fields.is_empty():
		return "Familiar tab lost the live record"
	var data: Dictionary = pane.summary_model.lists[str(page)]
	if entries != (data.entries if data.ready else []): return "Familiar rows do not match the accepted UTC"
	if not entries.is_empty() and not sheet.roster.clipped: return ""
	var chosen: int = _record_probe._entry
	if chosen < 0:
		for i in entries.size():
			if not entries[i].get("summary", false) and not entries[i].description.is_empty():
				return _record_probe._choose(session.root, pane, sheet, i)
	else:
		if pane.record.help_index != chosen or sheet.roster.selected != chosen or sheet.rows[chosen].definition != entries[chosen].id \
				or sheet.details.inputBytes != entries[chosen].description.size():
			return "Familiar record description differs from the selected entry"
		if not sheet.details.clipped or sheet.details.vertices <= 0: return ""
		evidence.descriptions.append(sheet.details.inputBytes)
	evidence.pageCounts.append(entries.size())
	if page == 3: evidence.step = "restored"
	return _record_probe._tab(session.root, pane, sheet, evidence)

func begin(session, spells, draft, evidence: Dictionary) -> String:
	_changes = draft.spells.changes(draft.tables)
	if not _changes.ready or evidence.spent != 2 or evidence.added.size() != 2 \
			or evidence.added[0] == evidence.added[1] or not draft.associate_value.is_empty():
		return "Incomplete Wizard spell choices before Associate"
	for level in 10:
		if not _changes.removed[level].is_empty() or _changes.known[level] != (evidence.added if level == evidence.level else []):
			return "Proposed spellbook differs from the two native picks"
	_original = [draft.received.get("fieldE34"), draft.received.get("fieldE48")]
	if _original.has(null): return "Familiar fields were not disclosed"
	if not session.probe_browser_click(spells, "okbutton", 0): return "Level Spells OK missed"
	if not matches(draft) or draft.navigation.stage != "associate": return "Spells did not advance to Associate"
	evidence.accepted = true
	evidence.step = "accepted"
	return ""

func matches(draft) -> bool:
	return draft.known_delta == _changes.known and draft.removed_delta == _changes.removed \
			and _original == [draft.received.get("fieldE34"), draft.received.get("fieldE48")]

func modal(session, pane, draw: Dictionary, evidence: Dictionary) -> String:
	var popup = pane.popup
	if evidence.step != "help" or not pane.modal_active or not popup.is_current() or not popup.modal_lease.admits() \
			or pane.available() or pane.scope != _ticket or pane.popup_identity != _scope or popup.scope != _scope:
		return "Familiar help lost its exclusive modal lease"
	if not popup.available(): return ""
	var panel: Variant = draw.get("levelNotice")
	if not panel is Dictionary or panel.view != popup.view or panel.view <= pane.view or panel.role != 32 \
			or panel.model.to_lower() != "pnl_util_ok" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.okScroll is Dictionary or draw.levelShown or not draw.levelNoticeShown or pane.presented \
			or not draw.levelPanel.pending or draw.levelPanel.enabled or draw.levelPanel.issued:
		return "Familiar help did not cover its native owner"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	if ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", pane.view, _pixel.x, _pixel.y) != -1 \
			or ClassDB.class_call_static(&"NwnAlloy", &"level_presented", pane.view) != 0:
		return "Covered Level Associate still received input"
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	var body: Dictionary = panel.okScroll
	var entry: Dictionary = pane.state.entries[evidence.index]
	var encoded := Encoding.encode(pane.data_text.raw({"strRef":int(entry.description) & 0xffffffff}), 0, true, true)
	if not controls.has_all([0,6]) or not encoded.ready or encoded.bytes.is_empty() or body.inputBytes != encoded.bytes.size() \
			or body.list != controls[6].button or body.model.to_lower() != "ctl_util_okscrol" or body.list <= 0 \
			or body.text != controls[6].text or body.text <= 0 or body.scene <= 0 or body.camera <= 0 \
			or not body.rail is Dictionary or body.rail.bar <= 0 or entry.id != evidence.id:
		return "Familiar information differs from the active hen_familiar entry"
	if not controls[0].drawn or not controls[6].drawn or not body.clipped or body.vertices <= 0: return ""
	evidence.info = {"role":panel.role, "view":popup.view, "presents":panel.presents,
			"inputBytes":body.inputBytes, "vertices":body.vertices, "covered":true}
	if not session.probe_browser_click(popup, "okbutton", 0): return "Familiar help dismissal missed"
	evidence.step = "closed"
	return ""

func _select_familiar(session, pane, native: Dictionary, evidence: Dictionary) -> String:
	var draft = pane._creator.source_runtime.source_owner
	var source := Children.associate(draft.received, draft.class_id, draft.tables, draft.text)
	if not source.ready or source.field != "familiar" or source.table != "hen_familiar" or source.classLevel != 16 \
			or source.choices.entries != pane.state.entries or (not source.name.is_empty() and source.name != pane.state.current_name):
		return "Familiar selections do not match the received Wizard and current table"
	for i in pane.state.entries.size():
		var entry: Dictionary = pane.state.entries[i]
		if i == pane.state.selected or entry.name.is_empty() or entry.description <= 0: continue
		if pane.data_text.raw({"strRef":int(entry.description) & 0xffffffff}).is_empty(): continue
		var box: Rect2 = pane.slot_bounds(1000 + i)
		if not box.has_area() or box.size.y < native.step * 0.5 or pane.pick(box.get_center()) != 1000 + i: continue
		if native.rows[i].nameVertices <= 0: return ""
		_ticket = pane.scope.duplicate()
		evidence.merge({"rows":native.count, "index":i, "id":entry.id, "initialSerial":pane.preview_serial,
				"list":native.list, "classLevel":source.classLevel})
		if not session.probe_browser_click(pane, "row:" + str(i), 1000 + i): return "Level familiar row missed"
		if pane.state.selected != i or pane.preview_serial <= evidence.initialSerial:
			return "Familiar selection did not request a new UTC"
		evidence.step = "selected"
		return ""
	return "No alternate visible familiar with active information"

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var draft = pane._creator.source_runtime.source_owner
	var state = pane.state
	var panel: Dictionary = draw.levelPanel
	var native: Dictionary = panel.associate
	var jobs = draft.associate_jobs
	if "name_edit" in pane or "summary_view" in pane or "data_art" in pane or "content" in pane \
			or pane.modal_active or not pane.bounds("cg_familiar").has_area() or not state.ready \
			or state.arcane != 1 or state.class_level != 16 or not controls.has_all([0,1,2,3,4,5,7]) \
			or controls[3].model.to_lower() != "ctl_cg_edit_fam" or controls[3].button <= 0 or controls[3].text <= 0 \
			or controls[7].button != native.list or native.model.to_lower() != "ctl_cg_fam" or native.list <= 0 \
			or native.scene <= 0 or native.camera <= 0 or native.rail.bar <= 0 or native.count != state.entries.size() \
			or native.rows.size() != native.count or native.count < 2:
		return "Missing current Wizard familiar list or native editor"
	if pane.generating or not native.clipped or native.selected != state.selected: return ""
	if not is_instance_valid(jobs) or not jobs.current(pane.scope) or not jobs.engine_text or not jobs.failure.is_empty():
		return "Missing active familiar UTC work or failed template"
	if evidence.step == "opening": return _select_familiar(session, pane, native, evidence)
	var row: Dictionary = native.rows[evidence.index]
	if pane.scope != _ticket or native.list != evidence.list or state.selected != evidence.index or state.selected_id() != evidence.id \
			or row.button <= 0 or row.model.to_lower() != "ctl_cg_btn_famil" or row.clip != "checkedup" \
			or row.nameText <= 0 or row.info <= 0 or row.infoParent != row.button:
		return "Familiar selection or list ownership changed"
	if not native.record is Dictionary or not pane.summary_model.get("ready", false) or row.nameVertices <= 0: return ""
	var preview: Dictionary = state.preview()
	var work = jobs.projection
	if pane.summary_identity != pane.list_identity() or pane.summary_model.revision != pane.data_text.revision \
			or not preview.ready or preview.type != 2027 or preview.physicalId != evidence.id \
			or jobs.pending.get("selection") != pane.preview_serial or jobs.pending.get("resource") != preview.resource \
			or jobs.pending.get("physicalId") != evidence.id or jobs.pending.get("type") != preview.type \
			or jobs.diagnostics.get("templateResource") != preview.resource or jobs.template.is_empty() \
			or work.wanted.size() != 3 or work.wanted[0] != _ticket + [pane.preview_serial, int(pane.data_text.revision)] \
			or not work.result.get("record", {}).get("ready", false) or not work.result.get("dependencies", []).is_empty():
		return "Familiar record did not belong to the active UTC request"
	var sheet: Dictionary = native.record
	if evidence.step == "records": return _record_tab(session, pane, sheet, evidence)
	if sheet.page != 0 or pane.record_index != 0 or sheet.scene <= 0 or sheet.camera <= 0 \
			or sheet.panel <= 0 or sheet.parent != panel.panel or sheet.tabs.size() != 4 or sheet.tabs[0].clip != "checkedup":
		return "Familiar record detached from its current panel"
	if sheet.title <= 0 or sheet.titleVertices <= 0 or sheet.icons.size() != 6 or sheet.fields.is_empty() \
			or sheet.fields.all(func(item): return item.vertices <= 0): return ""
	match evidence.step:
		"selected":
			evidence.templateResource = preview.resource
			evidence.previewSerial = pane.preview_serial
			evidence.recordVertices = sheet.titleVertices
			evidence.edit = controls[3].text
			evidence.merge({"tabs":[], "pageCounts":[], "descriptions":[]})
			evidence.step = "records"
			return _record_probe._tab(session.root, pane, sheet, evidence)
		"restored":
			if not sheet.rows.is_empty() or sheet.roster != null or pane.preview_serial != evidence.previewSerial:
				return "Familiar statistics retained a retired page"
			var event := InputEventMouseMotion.new()
			event.position = pane.slot_bounds(1000 + int(evidence.index)).get_center()
			event.global_position = event.position
			session.root.push_input(event, true)
			evidence.step = "hover"
		"hover":
			if not row.infoVisible: return ""
			var tag := "row:" + str(evidence.index) + ":help"
			var at: Vector2 = pane.bounds(tag).get_center()
			_pixel = session._alloy_renderer._pointer_pixel(at, session.root.get_final_transform(), session.root.size)
			if not session.probe_browser_click(pane, tag, 100000 + int(evidence.index)): return "Familiar help missed"
			_scope = _ticket + ["information", pane.preview_serial]
			if pane.popup_identity != _scope or not pane.modal_active: return "Familiar help has the wrong owner"
			evidence.step = "help"
		"closed":
			var issue := _returned(pane, draw, evidence.info)
			if not issue.is_empty(): return issue
			if preview.resource != evidence.templateResource or pane.preview_serial <= evidence.previewSerial:
				return "Familiar help lost the selected UTC on return"
			evidence.returnedSerial = pane.preview_serial
			if not session.probe_browser_click(pane, "nameeditbox", 3): return "Familiar name editor missed"
			evidence.step = "focus"
		"focus":
			if panel.focus != 3 or pane._read(3) != state.current_name: return "Missing native familiar name focus"
			_name_revision = pane.name_revision
			_replacement = "Alder" if state.current_name != "Alder" else "Willow"
			Keyboard._key(session.root, KEY_A, 0, true)
			for c in _replacement.length(): Keyboard._key(session.root, KEY_UNKNOWN, _replacement.unicode_at(c))
			evidence.step = "edited"
		"edited":
			if pane.name_revision <= _name_revision or panel.focus != 3 or pane._read(3) != _replacement \
					or state.current_name != _replacement or controls[3].text != evidence.edit or not controls[3].drawn \
					or pane.preview_serial != evidence.returnedSerial or preview.resource != evidence.templateResource:
				return "Familiar edit did not stay on the active name field and selected preview"
			evidence.nameEdited = true
			evidence.baselineProtected = true
			evidence.step = "cancel"
		_: return "Unexpected Level Associate step"
	return ""
