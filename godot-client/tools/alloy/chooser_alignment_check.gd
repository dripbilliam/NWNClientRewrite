extends RefCounted
## The private chooser trial edits only its new local draft. The original
## recommendation is programmatic; a disabled radio must reject a direct hit.
const Alignment = preload("res://systems/native_data/creation_alignment_state.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const FIRST := 16
const SCORES := [85, 50, 15]
const RECOMMENDATIONS := [7, 6, 1, 4, 6, 1, 0, 6, 4, 7, 1]
enum Step { OPEN, ALTERNATE, RECOMMENDED, CHOSEN, GENERAL, DENIED, MAIN }
var _step := Step.OPEN
var _draft := {}
var _ticket := []
var _data := {}
var _mask := 0
var _previous := -1
var _view := -1
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX Alignment hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_draft = creator.rules.draft.duplicate(true)
	var id: int = _draft.classId
	if front.main.view != receipt.classView or not receipt.classChoice.accepted or id != receipt.classChoice.id \
			or not front.flow.completed["class"] or not front.flow.enabled.align:
		return "Alignment requires the accepted draft class"
	var original := Alignment.Rules.category(_draft.lawChaos) * 3 + Alignment.Rules.category(_draft.goodEvil)
	var recommended: int = RECOMMENDATIONS[id] if id < RECOMMENDATIONS.size() else 0
	var disabled := -1
	var chosen := -1
	_mask = 7
	for i in Alignment.TAGS.size():
		if creator.rules.alignment_allowed(creator.rules.cls(), SCORES[i % 3], SCORES[i / 3]):
			_mask |= 1 << (FIRST + i)
			if chosen < 0 and i not in [original, recommended]: chosen = i
		elif disabled < 0: disabled = i
	if chosen < 0 or (disabled < 0 and id not in [2,10]): return "Missing expected alignment choices for this class"
	_data = {"classId":id, "original":original, "chosen":chosen, "disabled":disabled, "recommended":recommended,
			"goodEvil":SCORES[chosen % 3], "lawChaos":SCORES[chosen / 3], "picks":[], "visits":[]}
	receipt.alignment = _data
	return _open(session, front)

func _open(session, front) -> String:
	var dialog = front.alignment
	if dialog is Control or "assets" in dialog or "buttons" in dialog or "frame" in dialog or "help" in dialog \
			or dialog.visible or front.flow.completed.align or front.flow.enabled.abilities:
		return "Unexpected Alignment owner or prior progress"
	_previous = front.main.view
	_view = -1
	var issue := _click(session, front.main, "alignbutton", 0, Step.OPEN)
	if not issue.is_empty(): return issue
	if front.child != "alignbutton" or not front.owns(front.ticket) or front.ticket == _ticket \
			or not dialog.visible or front.main.visible:
		return "Alignment did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	return ""

func _dismiss(session, front, cancel: bool) -> String:
	retired_view = _view
	var issue := _click(session, front.alignment, "cancelbutton" if cancel else "okbutton", 1 if cancel else 0, Step.MAIN)
	if not issue.is_empty(): return issue
	if not front.child.is_empty() or front.owns(_ticket) or not front.main.visible or front.alignment.visible:
		return "Alignment did not return directly to CG_MAIN"
	return ""

func _check_controls(dialog, panel: Dictionary, controls: Dictionary, index: int) -> String:
	var labels := {0:66, 1:67, 2:127, 4:111}
	for i in Alignment.TAGS.size():
		var slot := FIRST + i
		labels[slot] = 112 + i
		if dialog.state.enabled[i] != ((_mask & (1 << slot)) != 0):
			return "Alignment restrictions differ from the current class"
		var clip: String = controls[slot].clip
		if (i == index and clip != "checkedup") or (i != index and clip not in ["uncheckedup", "hilite"]):
			return "Alignment radio pose differs from the selected choice"
	for slot in labels:
		var control: Dictionary = controls[slot]
		if _view < 0 and ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", dialog.view, slot) != labels[slot]:
			return "Unexpected installed CG_ALIGNMENT label reference"
		if slot == 4: continue
		var model := "ctl_btn_pre_118" if slot >= FIRST else "ctl_btn_pre_176"
		if control.button <= 0 or control.parent != panel.panel or control.model.to_lower() != model:
			return "Missing CX Alignment control attachment"
	return ""

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.alignment
	if _step == Step.MAIN or front.child != "alignbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.wanted or front.main.visible or front.surface.visible or not dialog.modal_lease.active \
			or creator.rules.draft != _draft or front.scope != creator.summary_identity():
		return "Alignment lost its owner or changed the draft before acceptance"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 21 or panel.view != dialog.view or dialog.view <= _previous \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or state.preBrowserRetired != _previous or not panel.alignment is Dictionary or state.preNotice != null \
			or state.inModule or state.mainGate or panel.creation != null or front.main.presented or front.main.view > 0 \
			or not dialog.available() or not dialog.modal_lease.admits():
		return "CG_ALIGNMENT did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	var index: int = _data.chosen
	if _step == Step.OPEN: index = _data.original
	if _step == Step.RECOMMENDED: index = _data.recommended
	var refs: Array = [260, 458] if _step in [Step.GENERAL, Step.DENIED] else Alignment.HELP[index]
	if front.alignment_context.data != creator.rules.cls() or dialog.state.class_id != _data.classId \
			or dialog.state.selected != index or dialog.help_refs != refs or dialog.state.enabled.size() != 9 \
			or panel.enabled != _mask or panel.checks != (1 << (FIRST + index)):
		return "Alignment selection, class mask or help differs from the current draft"
	var controls := {}
	for control in panel.controls:
		if control.text <= 0: return "Missing native Alignment caption"
		if not control.drawn or not control.visible: return ""
		controls[int(control.slot)] = control
	if not controls.has_all([0,1,2,4,5,6,16,17,18,19,20,21,22,23,24]):
		return "Incomplete CG_ALIGNMENT control set"
	var issue := _check_controls(dialog, panel, controls, index)
	if not issue.is_empty(): return issue
	if _view < 0:
		if not _stale(_previous): return "Retired CG_MAIN still accepts input under Alignment"
		_view = dialog.view
	elif dialog.view != _view: return "Alignment changed view during radio selection"
	var help: Dictionary = panel.alignment
	var body: String = creator.ui.text.raw({"strRef":refs[1]})
	var encoded := Encoding.encode(body, 0, true, true)
	if body.is_empty() or not encoded.ready or help.inputBytes != encoded.bytes.size() or help.model.to_lower() != "ctl_cg_help" \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 or not help.rail is Dictionary \
			or help.rail.bar <= 0 or help.list != controls[6].button or help.text != controls[6].text or controls[5].parent != help.list:
		return "Alignment help did not match the installed TLK and native controls"
	if not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	var cancel: bool = _data.visits.is_empty()
	match _step:
		Step.OPEN:
			if not cancel: _data.reopened = true
			return _click(session, dialog, Alignment.TAGS[_data.chosen], FIRST + _data.chosen, Step.ALTERNATE if cancel else Step.CHOSEN)
		Step.ALTERNATE:
			return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
		Step.RECOMMENDED:
			_data.recommendBytes = help.inputBytes
			return _click(session, dialog, Alignment.TAGS[_data.chosen], FIRST + _data.chosen, Step.CHOSEN)
		Step.GENERAL:
			_data.merge({"generalBytes":help.inputBytes, "generalVertices":help.vertices})
			if _data.disabled < 0: return _dismiss(session, front, true)
			return _click(session, dialog, Alignment.TAGS[_data.disabled], FIRST + _data.disabled, Step.DENIED)
		Step.DENIED:
			if dialog._held >= 0 or dialog._pressed >= 0: return "Unavailable Alignment retained a press"
			_data.disabledDenied = true
			return _dismiss(session, front, true)
	_data.visits.append({"view":_view, "role":panel.role, "scene":panel.scene, "camera":panel.camera,
			"panel":panel.panel, "presents":panel.presents, "issued":panel.issued, "enabled":panel.enabled,
			"checks":panel.checks, "button":controls[FIRST + index].button, "disabledButton":controls[FIRST + _data.disabled].button if _data.disabled >= 0 else 0,
			"helpTitle":refs[0], "helpDescription":refs[1], "helpScene":help.scene, "helpCamera":help.camera,
			"helpList":help.list, "text":help.text, "vertices":help.vertices, "inputBytes":help.inputBytes})
	if cancel: return _click(session, dialog, "title", 4, Step.GENERAL)
	return _dismiss(session, front, false)

func finish(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.alignment
	if _step != Step.MAIN or front.main.view <= retired_view or not _stale(retired_view) \
			or dialog.visible or dialog.presented or dialog.view > 0 or dialog.modal_lease.active:
		return "Alignment retained an expired child view"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	if _data.visits.size() == 1:
		if creator.rules.draft != _draft: return "Alignment Cancel changed the draft"
		_data.cancelled = true
		return _open(session, front)
	var expected := _draft.duplicate(true)
	expected.goodEvil = _data.goodEvil
	expected.lawChaos = _data.lawChaos
	var label: String = creator.ui.text.raw({"strRef":112 + _data.chosen})
	if creator.rules.draft != expected or not front.flow.completed.align or not front.flow.enabled.abilities \
			or (int(panel.enabled) & 2) == 0 or (int(panel.creation.encouraged) & 2) == 0 \
			or label.is_empty() or not front.summary_model.labels.classes.text.contains(", " + label + "\n"):
		return "Alignment OK did not commit just the selected axes and enable Abilities"
	_data.merge({"accepted":true, "stale":true, "legacyIdle":true, "help":true, "abilities":true})
	receipt.finalView = front.main.view
	return ""
