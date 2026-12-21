extends RefCounted
## Opt-in PRE_PLAYMOD probe. Use only the current disposable draft. Disabled
## classes can still be inspected, but must never commit through the OK button.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const ROW := 1000
enum Step { OPEN, RECOMMENDED, GENERAL, INSPECT, DISABLED, DENIED, SELECT, CHOSEN, MAIN }
var _step := Step.OPEN
var _data := {}
var _draft := {}
var _ticket := []
var _previous := -1
var _view := -1
var _disabled := -1
var _first_class := -1
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX Class hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_draft = creator.rules.draft.duplicate(true)
	if front.main.view != receipt.portraitView or not receipt.portrait.accepted or _draft.portrait.is_empty() \
			or not front.flow.completed.portrait or not front.flow.enabled["class"]:
		return "Class requires an accepted Portrait on the current draft"
	_data = {"original":int(_draft.classId), "picks":[], "visits":[]}
	if not receipt.has("subraceOK"):
		match OS.get_environment("NWNANALOG_ALLOY_CREATION_CLASS"):
			"3": _first_class = 3
			"10": _first_class = 10
			_: _first_class = 2
	receipt.classChoice = _data
	return _open(session, front)

func _open(session, front) -> String:
	var dialog = front.class_chooser
	if dialog is Control or "assets" in dialog or "row_buttons" in dialog or "help_body" in dialog \
			or "list" in dialog or "frame" in dialog or dialog.visible or front.class_art != null \
			or front.flow.completed["class"] or front.flow.enabled.align:
		return "Unexpected Class owner or prior progress"
	_previous = front.main.view
	_view = -1
	var issue := _click(session, front.main, "classbutton", 3, Step.OPEN)
	if not issue.is_empty(): return issue
	if front.child != "classbutton" or not front.owns(front.ticket) or front.ticket == _ticket \
			or not dialog.visible or front.main.visible:
		return "Class did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	return ""

func _check_rows(creator, entries: Array, native: Dictionary) -> String:
	var rules = creator.rules
	var bound := 0
	var disabled := 0
	var alternate := -1
	var restricted := -1
	var ids := {}
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var source: Dictionary = rules.row("classes", entry.id)
		var row: Dictionary = native.rows[i]
		var icon := str(rules.cell(source, "Icon", ""))
		var available: bool = rules.class_requirement(entry.id).is_empty()
		if rules.num(source, "PlayerClass") == 0 or ids.has(entry.id) or entry.enabled != available \
				or entry.title != rules.num(source, "Name") or entry.description != rules.num(source, "Description") \
				or entry.name != creator.ui.text.raw({"strRef":entry.title}) or row.enabled != available \
				or row.index != i or row.button <= 0 or row.nameText <= 0 or row.model.to_lower() != "ctl_cg_btn_class" \
				or row.parent != (native.list if i == 0 else native.rows[i - 1].button) \
				or entry.icon != icon or row.icon.to_lower() != icon.to_lower():
			return "Class row, eligibility or icon differs from the current catalog"
		ids[entry.id] = true
		if icon.is_empty():
			if row.image != 0 or row.imageModel != null or row.imageParent != 0 or row.recipe != -1:
				return "An iconless Class acquired an image"
		else:
			if row.image <= 0 or str(row.imageModel).to_lower() != "gui_icon_1x1s" or row.imageParent != row.button:
				return "The Class icon is not attached to its CX row"
			bound += 1
		if not available:
			disabled += 1
			if _disabled < 0: _disabled = i
		elif _first_class >= 0:
			if entry.id == _first_class: alternate = i
		elif entry.id not in [_data.original, 4, 6]:
			# Paladin has a special automatic Alignment result.
			if alternate < 0: alternate = i
			if restricted < 0 and rules.num(source, "AlignRestrict") > 0: restricted = i
	if restricted >= 0: alternate = restricted
	if alternate < 0: return "No alternate eligible Class on the active server"
	if not _data.visits.is_empty() and (_data.id != entries[alternate].id or _data.index != alternate \
			or _data.rowsChecked != entries.size() or _data.disabledCount != disabled):
		return "Class publication changed while reopening the same draft"
	_data.merge({"rowsChecked":entries.size(), "iconsBound":bound, "disabledCount":disabled,
			"index":alternate, "id":entries[alternate].id}, true)
	return ""

func _select(session, dialog, native: Dictionary) -> String:
	var index: int = _disabled if _step == Step.INSPECT else _data.index
	var viewport: Rect2 = dialog.slot_bounds(28)
	if not viewport.has_area(): return "Missing native Class list viewport"
	var box: Rect2 = dialog.slot_bounds(ROW + index)
	if not box.has_area() or box.size.y < native.step * 0.5:
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		var old: int = dialog._lists[0].top
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		if old == dialog._lists[0].top: return "Class list refused a required scroll"
		return ""
	if not viewport.has_point(box.get_center()): return "Class selection escaped its native viewport"
	return _click(session, dialog, "class:" + str(index), ROW + index, Step.DISABLED if _step == Step.INSPECT else Step.CHOSEN)

func _dismiss(session, front, cancel: bool) -> String:
	retired_view = _view
	var issue := _click(session, front.class_chooser, "cancelbutton" if cancel else "okbutton", 1 if cancel else 0, Step.MAIN)
	if not issue.is_empty(): return issue
	if front.owns(_ticket) or not front.child.is_empty() or front.class_chooser.visible or not front.main.visible:
		return "Class did not return directly to CG_MAIN"
	return ""

func _check_choice(session, creator, dialog, panel: Dictionary, native: Dictionary, controls: Dictionary) -> String:
	var index: int = dialog.state.selected
	if index < 0 or index >= native.count: return "Missing current Class selection"
	var choice: Dictionary = dialog.state.entries[index]
	var row: Dictionary = native.rows[index]
	var allowed := _step not in [Step.DISABLED, Step.DENIED]
	if (_step == Step.OPEN and index != 0) or (_step in [Step.RECOMMENDED, Step.GENERAL] and choice.id != 4) \
			or (_step == Step.CHOSEN and index != _data.index) or (not allowed and index != _disabled) \
			or row.clip != "checkedup" or row.enabled != allowed or dialog.state.can_accept() != allowed \
			or ((int(panel.enabled) & 1) != 0) != allowed or (controls[0].clip != "disabled") != allowed:
		return "Class selection or OK eligibility disagrees with the displayed row"
	var title: int = 480 if _step == Step.GENERAL else choice.title
	var description: int = 484 if _step == Step.GENERAL else choice.description
	var help: Dictionary = native.help
	var body: String = creator.ui.text.raw({"strRef":description})
	var encoded := Encoding.encode(body, 0, true, true)
	if dialog.help_refs != [title, description] or body.is_empty() or not encoded.ready or help.inputBytes != encoded.bytes.size() \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 or not help.rail is Dictionary \
			or help.rail.bar <= 0 or help.list != controls[6].button or help.text != controls[6].text or controls[5].parent != help.list:
		return "Class help did not match the active TLK and native controls"
	if not help.clipped or help.vertices <= 0 or not controls[5].drawn or row.nameVertices <= 0 \
			or (row.image > 0 and row.recipe < 0): return ""
	var front = creator.source_frontend
	match _step:
		Step.OPEN:
			if not _data.visits.is_empty():
				_data.reopened = true
				_step = Step.SELECT
				return _select(session, dialog, native)
			if (int(panel.enabled) & 4) == 0: return "Class Recommend unavailable on this draft"
			return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
		Step.GENERAL:
			_data.merge({"general":true, "generalBytes":help.inputBytes, "generalVertices":help.vertices})
			if _disabled < 0: return _dismiss(session, front, true)
			_step = Step.INSPECT
			return _select(session, dialog, native)
		Step.DENIED:
			if dialog._held >= 0 or dialog._pressed >= 0: return "Disabled Class acceptance retained input"
			_data.disabled.okDenied = true
			return _dismiss(session, front, true)
	var sample := {"view":_view, "role":panel.role, "model":panel.model.to_lower(),
			"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "issued":panel.issued,
			"presents":panel.presents, "id":choice.id, "index":index, "count":native.count,
			"list":native.list, "listScene":native.scene, "listCamera":native.camera, "button":row.button,
			"hasIcon":row.image > 0, "image":row.image, "recipe":row.recipe, "nameText":row.nameText, "nameVertices":row.nameVertices,
			"helpTitle":title, "helpDescription":description, "helpScene":help.scene, "helpCamera":help.camera,
			"helpList":help.list, "text":help.text, "inputBytes":help.inputBytes, "vertices":help.vertices}
	if _step == Step.DISABLED:
		_data.disabled = sample
		sample.top = native.top
		if not session.probe_browser_click(dialog, "okbutton", 0): return "Disabled OK has no native hit"
		_step = Step.DENIED
		return ""
	_data.visits.append(sample)
	if _step == Step.RECOMMENDED:
		_data.recommended = choice.id
		return _click(session, dialog, "title", 4, Step.GENERAL)
	return _dismiss(session, front, false)

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.class_chooser
	if _step == Step.MAIN or front.child != "classbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.wanted or front.main.visible or front.surface.visible or not dialog.modal_lease.active \
			or creator.rules.draft != _draft or front.scope != creator.summary_identity():
		return "Class lost its owner or changed the draft before OK"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 20 or panel.view != dialog.view or dialog.view <= _previous \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or state.preBrowserRetired != _previous or not panel.classChoice is Dictionary or state.preNotice != null \
			or state.inModule or state.mainGate or panel.creation != null or front.main.presented or front.main.view > 0 \
			or not dialog.modal_lease.admits() or not dialog.available():
		return "CG_CLASS did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	var native: Dictionary = panel.classChoice
	var entries: Array = dialog.state.entries
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	if not controls.has_all([0,1,2,4,5,6,7]) or front.class_values.entries != entries or entries.size() < 2 \
			or native.count != entries.size() or native.rows.size() != entries.size() or native.list != controls[7].button \
			or native.model.to_lower() != "ctl_cg_lstbx20" or native.list <= 0 or native.scene <= 0 or native.camera <= 0 \
			or native.step <= 0 or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Missing CX Class table, list or scrollbar"
	if not native.clipped or native.selected != dialog.state.selected or native.top != dialog._lists[0].top: return ""
	if _view < 0:
		if not _stale(_previous): return "Retired CG_MAIN admitted input under Class"
		_view = dialog.view
	elif _view != dialog.view: return "Class replaced its active view"
	if _step in [Step.INSPECT, Step.SELECT]: return _select(session, dialog, native)
	var issue := _check_rows(creator, entries, native)
	if not issue.is_empty(): return issue
	return _check_choice(session, creator, dialog, panel, native, controls)

func finish(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.class_chooser
	if _step != Step.MAIN or front.main.view <= retired_view or not _stale(retired_view) \
			or dialog.visible or dialog.presented or dialog.view > 0 or dialog.modal_lease.active:
		return "Class retained an expired child view"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	var draft: Dictionary = creator.rules.draft
	if _data.visits.size() == 1:
		if draft != _draft or front.context.classBase != _draft.classId:
			return "Class Cancel changed the local draft"
		_data.cancelled = true
		return _open(session, front)
	if draft.classId != _data.id or front.context.classBase != _data.id or not front.flow.completed["class"] \
			or not front.flow.enabled.align or (int(panel.enabled) & 1) == 0 or (int(panel.creation.encouraged) & 1) == 0 \
			or draft.raceId != _draft.raceId or draft.gender != _draft.gender or draft.subrace != _draft.subrace \
			or draft.portrait != _draft.portrait or panel.creation.record.portrait.is_empty():
		return "Class OK did not apply the chosen class and enable Alignment on the same draft"
	_data.merge({"accepted":true, "stale":true, "legacyIdle":true, "alignment":true})
	receipt.finalView = front.main.view
	return ""
