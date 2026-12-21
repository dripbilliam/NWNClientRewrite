extends RefCounted
## Only the isolated Wizard's disposable creation draft can reach this check.
## Verify the editor with inert local keystrokes and Cancel it before Race OK.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const SAMPLE := "Trial"
const ROW := 1000
enum Step { OPEN, RECOMMENDED, GENERAL, CHOSEN, EDIT, TYPED, RESTORED, MAIN }
var _step := Step.OPEN
var _draft := {}
var _ticket := []
var _edit_scope := []
var _previous := -1
var _current := -1
var _data := {}
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX race workflow hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_draft = creator.rules.draft.duplicate(true)
	if _draft.raceId < 0 or _draft.subrace != "" or _draft.gender != receipt.gender.chosen \
			or not front.flow.completed.gender or not front.flow.enabled.race:
		return "Race requires a fresh draft immediately after Gender"
	_data = {"original":int(_draft.raceId), "picks":[], "visits":[]}
	receipt.race = _data
	return _open(session, front)

func _open(session, front) -> String:
	var race = front.race
	if race is Control or race.subrace is Control or "assets" in race or "row_buttons" in race \
			or "help_body" in race or "edit" in race.subrace or race.visible or race.subrace.visible \
			or front.flow.completed.race or front.flow.enabled.portrait or front.current_race != _draft.raceId:
		return "Unexpected Race owner or prior progress"
	_previous = front.main.view
	_current = -1
	var issue := _click(session, front.main, "racebutton", 7, Step.OPEN)
	if not issue.is_empty(): return issue
	if front.child != "racebutton" or not front.owns(front.ticket) or front.ticket == _ticket \
			or not race.visible or front.main.visible:
		return "Race did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	return ""

func _finish_race(session, front, cancel: bool) -> String:
	retired_view = front.race.view
	var issue := _click(session, front.race, "cancelbutton" if cancel else "okbutton", 1 if cancel else 0, Step.MAIN)
	if not issue.is_empty(): return issue
	if not front.child.is_empty() or front.owns(_ticket) or not front.main.visible or front.race.visible:
		return "Race did not return directly to CG_MAIN"
	return ""

func after_race(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var race = front.race
	var draft: Dictionary = creator.rules.draft
	if _step != Step.MAIN or front.main.view <= retired_view or not _stale(retired_view) \
			or race.view > 0 or race.presented or race.modal_lease.active or race.subrace.visible:
		return "Race retained an expired owner after dismissal"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	if _data.visits.size() == 1:
		if draft != _draft or front.current_race != _draft.raceId:
			return "Race Cancel mutated the creation draft"
		_data.cancelled = true
		return _open(session, front)
	var source: Dictionary = creator.rules.row("racialtypes", _data.id)
	if draft.gender != _draft.gender or draft.raceId != _data.id or draft.subrace != _draft.subrace \
			or draft.age != creator.rules.num(source, "Age") or not front.flow.completed.race \
			or not front.flow.enabled.portrait or (int(panel.enabled) & (1 << 6)) == 0:
		return "Race OK did not apply the alternate race and enable Portrait"
	_data.merge({"accepted":true, "stale":true, "portrait":true, "legacyIdle":true})
	receipt.finalView = front.main.view
	return ""

func _select_alternate(session, race, native: Dictionary) -> String:
	for i in race.state.entries.size():
		var entry: Dictionary = race.state.entries[i]
		var row: Dictionary = native.rows[i]
		if entry.id in [_data.recommended, _draft.raceId] or not row.enabled: continue
		var box: Rect2 = race.slot_bounds(ROW + i)
		if not box.has_area() or box.size.y < native.step * 0.5: continue
		if race.pick(box.get_center()) != ROW + i: return "Alternate Race row lost its CX pick"
		_data.index = i
		_data.id = int(entry.id)
		return _click(session, race, "race:" + str(i), ROW + i, Step.CHOSEN)
	return "No eligible alternate Race row in the installed list"

func _editor(session, race, panel: Dictionary) -> String:
	var edit = race.subrace
	if edit.scope != _edit_scope or race.subrace_scope != _edit_scope or edit.maximum != 20 or edit.title_ref != 8185 \
			or not edit.modal_lease.active or not edit.modal_lease.admits() or race.available() or race.view > 0 \
			or race.presented or panel.model.to_lower() != "pnl_util_ok" or panel.controls.size() != 4:
		return "Subrace did not exclusively own the CX edit window"
	var box: Dictionary = panel.controls[3]
	var message: Dictionary = panel.controls[2]
	if box.slot != 3 or box.text <= 0 or box.button <= 0 or message.slot != 2 or message.text <= 0:
		return "Missing native Subrace editor or prompt"
	if not box.visible or not message.drawn or not panel.controls[1].drawn: return ""
	if _step == Step.EDIT:
		if edit._read(3) != "" or not edit.is_visible_in_tree(): return "Subrace editor did not start empty"
		var issue := _click(session, edit, "editbox", 3, Step.TYPED)
		if not issue.is_empty(): return issue
		for i in SAMPLE.length():
			if not edit.is_visible_in_tree() or edit.view != _current or not edit.modal_lease.admits(): return "Subrace lost focus before typing"
			Keyboard._key(session.root, KEY_UNKNOWN, SAMPLE.unicode_at(i))
		return ""
	if edit._read(3) != SAMPLE: return "CX Subrace editor did not retain the temporary keystrokes"
	if not box.drawn: return ""
	_data.subrace = {"view":_current, "role":panel.role, "model":panel.model.to_lower(),
			"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "issued":panel.issued,
			"presents":panel.presents, "edit":box.text, "message":message.text, "edited":true}
	var issue := _click(session, edit, "cancelbutton", 1, Step.RESTORED)
	if not issue.is_empty(): return issue
	if edit.visible or edit.modal_lease.active or not race.subrace_scope.is_empty() or not race.wanted:
		return "Subrace Cancel did not retire the nested editor"
	_previous = _current
	_current = -1
	return ""

func _race(session, creator, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var race = front.race
	if not race.available() or not race.modal_lease.admits() or race.subrace.visible or race.subrace.view > 0 \
			or race.subrace.modal_lease.active or race.subrace_accepted or race.current_subrace != _draft.subrace \
			or panel.model.to_lower() != "pnl_chr_genm" or not panel.race is Dictionary:
		return "Missing Race authority or unexpected accepted Subrace"
	var native: Dictionary = panel.race
	var entries: Array = race.state.entries
	if front.race_values != entries or entries.size() < 2 or native.count != entries.size() or native.rows.size() != entries.size() \
			or native.model.to_lower() != "ctl_cg_lstbx20" or native.list <= 0 or native.list != panel.controls[7].button \
			or native.scene <= 0 or native.camera <= 0 \
			or native.step <= 0 or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Missing native Race list, rules, or scrollbar"
	if not native.clipped or native.selected != race.state.selected: return ""
	var image_count := 0
	for i in entries.size():
		var source_row: Dictionary = creator.rules.row("racialtypes", entries[i].id)
		var authored := str(creator.rules.cell(source_row, "Icon", ""))
		var item: Dictionary = native.rows[i]
		if creator.rules.num(source_row, "PlayerRace") == 0 or item.index != i or item.button <= 0 \
				or item.parent != (native.list if i == 0 else native.rows[i-1].button) \
				or entries[i].icon != authored or item.icon.to_lower() != authored.to_lower():
			return "Race row or icon disagrees with the active table"
		if authored.is_empty():
			if item.image != 0 or item.imageModel != null or item.imageParent != 0 or item.recipe != -1:
				return "An iconless Race acquired an image"
		else:
			if item.image <= 0 or str(item.imageModel).to_lower() != "gui_icon_1x1s" or item.imageParent != item.button:
				return "Race icon was not attached to its own row"
			image_count += 1
	_data.rowsChecked = entries.size()
	_data.iconsBound = image_count
	var index: int = race.state.selected
	if index < 0 or index >= entries.size(): return "Missing selected Race row"
	var choice: Dictionary = entries[index]
	var row: Dictionary = native.rows[index]
	var expected: int = _data.original
	if _step in [Step.RECOMMENDED, Step.GENERAL]: expected = 6
	elif _step in [Step.CHOSEN, Step.RESTORED]: expected = _data.id
	var source: Dictionary = creator.rules.row("racialtypes", expected)
	var icon := str(creator.rules.cell(source, "Icon", ""))
	if expected != choice.id or not row.enabled or row.nameText <= 0 or row.model.to_lower() != "ctl_cg_btn_class" \
			or row.clip != "checkedup":
		return "Race selection disagrees with the installed row or its CX checked state"
	if (not icon.is_empty() and row.recipe < 0) or row.nameVertices <= 0: return ""
	var title: int = 481 if _step == Step.GENERAL else creator.rules.num(source, "NamePlural")
	var description: int = 485 if _step == Step.GENERAL else creator.rules.num(source, "Description")
	if race.state.help_title != title or race.state.help_description != description:
		return "Race selection did not update the help references"
	var help: Dictionary = native.help
	var body: String = creator.ui.text.raw({"strRef":description})
	var encoded := Encoding.encode(body, 0, true, true)
	if body.is_empty() or not encoded.ready or help.inputBytes != encoded.bytes.size() or help.scene <= 0 or help.camera <= 0 \
			or help.text <= 0 or help.list <= 0 or help.list != panel.controls[6].button or help.text != panel.controls[6].text \
			or panel.controls[5].parent != help.list or not help.rail is Dictionary or help.rail.bar <= 0:
		return "Race help does not match the installed TLK or CX controls"
	if not help.clipped or help.vertices <= 0 or not panel.controls[5].drawn: return ""
	if _step == Step.OPEN:
		if _data.visits.is_empty():
			if (int(panel.enabled) & (1 << 2)) == 0: return "Recommend unavailable on the isolated draft"
			return _click(session, race, "recommendbutton", 2, Step.RECOMMENDED)
		_data.reopened = true
		return _select_alternate(session, race, native)
	if _step == Step.GENERAL:
		_data.merge({"general":true, "generalBytes":help.inputBytes, "generalVertices":help.vertices})
		return _finish_race(session, front, true)
	if _step == Step.RESTORED:
		var old: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_text", _previous, 3)
		if not old is String or "Stale" not in old or index != _data.index:
			return "Retired Subrace field was readable or Race selection changed"
		_data.subrace.merge({"cancelled":true, "unchanged":true, "stale":true, "returnedView":_current})
		return _finish_race(session, front, false)
	_data.visits.append({"view":_current, "role":panel.role, "model":panel.model.to_lower(),
			"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "issued":panel.issued,
			"presents":panel.presents, "id":choice.id, "index":index, "count":native.count,
			"list":native.list, "listScene":native.scene, "listCamera":native.camera, "button":row.button,
			"hasIcon":not icon.is_empty(), "image":row.image, "recipe":row.recipe, "nameText":row.nameText, "nameVertices":row.nameVertices,
			"helpTitle":title, "helpDescription":description, "helpScene":help.scene, "helpCamera":help.camera,
			"helpList":help.list, "text":help.text, "inputBytes":help.inputBytes, "vertices":help.vertices})
	if _step == Step.RECOMMENDED:
		_data.recommended = choice.id
		return _click(session, race, "title", 4, Step.GENERAL)
	var issue := _click(session, race, "subracebutton", 3, Step.EDIT)
	if not issue.is_empty(): return issue
	if not race.subrace.visible or race.subrace_scope.is_empty(): return "Subrace editor did not open"
	_edit_scope = race.subrace_scope.duplicate()
	_previous = _current
	_current = -1
	return ""

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var race = front.race
	if _step == Step.MAIN or front.child != "racebutton" or not front.owns(_ticket) or race.scope != _ticket \
			or not race.wanted or front.main.visible or front.surface.visible or not race.modal_lease.active \
			or creator.rules.draft != _draft or front.scope != creator.summary_identity():
		return "Race lost ownership or changed the draft before OK"
	var editing := _step in [Step.EDIT, Step.TYPED]
	var dialog = race.subrace if editing else race
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != (18 if editing else 17) or panel.view != dialog.view \
			or dialog.view <= _previous or state.preBrowserRetired != _previous or state.preNotice != null \
			or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or state.inModule or state.mainGate \
			or front.main.presented or front.main.view > 0 or panel.creation != null or panel.gender != null:
		return "CX did not replace the prior Race workflow view"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	if _current < 0:
		if not _stale(_previous): return "Previous Race workflow view still accepts input"
		_current = dialog.view
	elif dialog.view != _current:
		return "Unexpected Race workflow view replacement"
	return _editor(session, race, panel) if editing else _race(session, creator, panel)
