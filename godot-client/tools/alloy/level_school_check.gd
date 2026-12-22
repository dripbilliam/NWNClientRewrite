extends RefCounted
## The first Wizard level opens CG_SCHOOL before the private spellbook is
## initialized. Exercise the chooser and its recommendation, never School OK.
const School = preload("res://systems/native_data/creation_school_state.gd")
const Children = preload("res://systems/native_data/level_up_child_models.gd")
const Recommendations = preload("res://systems/native_data/level_up_post_recommendation.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const FIRST := 16
var _ticket: Array
var _buttons: Array
var _entries: Array

func _choose(session, pane, evidence: Dictionary, id: int, next: String) -> String:
	var refs: Array = pane.help_refs
	if not session.probe_browser_click(pane, School.TAGS[id], FIRST + id) or pane.state.selected != id:
		return "School pick did not select the physical school"
	if refs != pane.help_refs and pane.presented: return "School accepted new help before CX presentation"
	evidence.picks.append(FIRST + id)
	evidence.step = next
	return ""

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var draft = pane._creator.source_runtime.source_owner
	var panel: Dictionary = draw.levelPanel
	var help: Dictionary = panel.school
	var state = pane.state
	if not state.model.get("ready", false) or state.model.entries.size() != School.TAGS.size() \
			or draft.selected_school != -1 or not draft.known_delta.is_empty() or not draft.removed_delta.is_empty() \
			or not pane.bounds("cg_school").has_area() or "buttons" in pane or "help" in pane:
		return "School changed the accepted draft or retained a legacy owner"
	if evidence.step == "opening" and not evidence.has("initial"):
		var source := Children.school(draft.received, draft.tables, draft.class_id)
		if not source.ready or source.entries != state.model.entries or state.selected != 0:
			return "School did not open with the active level-up table and General selected"
		var choices := []
		for entry in source.entries:
			if entry.id == 0 or entry.id == source.recommended: continue
			if pane.data_text.raw({"strRef":entry.title}).is_empty() or pane.data_text.raw({"strRef":entry.description}).is_empty(): continue
			choices.append(entry.id)
		if choices.size() < 2: return "Need two distinct schools with active help"
		_ticket = pane.scope.duplicate()
		_entries = source.entries.duplicate(true)
		evidence.merge({"initial":state.selected, "first":choices[0], "second":choices[1], "picks":[],
				"canRecommend":pane.can_recommend, "recommended":-1, "classLevel":draft.navigation.class_level})
	var expected := 0
	match evidence.step:
		"opening": pass
		"first", "repeat": expected = evidence.first
		"second": expected = evidence.second
		"recommended":
			var result := Recommendations.lookup("school", draft.received, draft.class_id, draft.tables)
			if not result.ready or not result.apply or result.nativeValues.size() != 1 \
					or not draft.recommendation_diagnostics.has("school"):
				return "School recommendation did not return the Wizard package"
			expected = result.nativeValues[0]
			if expected < 0 or expected >= School.TAGS.size(): return "Invalid package school"
		_: return "Unexpected School step"
	if pane.scope != _ticket or state.model.entries != _entries or expected != state.selected \
			or panel.checks != (1 << (FIRST + expected)) or panel.enabled != (3 | (int(evidence.canRecommend) << 2) | (511 << FIRST)):
		return "School identity, radio selection or enabled controls diverged"
	var buttons := []
	for i in School.TAGS.size():
		var slot := FIRST + i
		var control: Dictionary = controls[slot]
		if control.button <= 0 or control.parent != panel.panel or not control.visible or control.text <= 0 \
				or control.model.to_lower() != ("ctl_btn_pre_360" if i == 0 else "ctl_btn_pre_176") \
				or (i == expected and control.clip != "checkedup") or (i != expected and control.clip not in ["uncheckedup", "hilite"]):
			return "School radio does not belong to the active selection"
		if evidence.step == "opening" and ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", pane.view, slot) != (5846 if i == 0 else 372 + i):
			return "Unexpected installed school caption reference"
		if not control.drawn: return ""
		buttons.append(control.button)
	if _buttons.is_empty(): _buttons = buttons
	if _buttons != buttons: return "School replaced the radio controls during selection"
	var entry: Dictionary = _entries[expected]
	var refs := [381, 381] if evidence.step == "opening" else [entry.title, entry.description]
	var encoded := Encoding.encode(pane.data_text.raw({"strRef":refs[1]}), 0, true, true)
	if pane.help_refs != refs or not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or help.scene <= 0 or help.camera <= 0 or help.list <= 0 or help.text <= 0 or help.rail.bar <= 0 \
			or help.model.to_lower() != "ctl_cg_help" or controls[5].parent != help.list \
			or controls[6].button != help.list or controls[6].text != help.text:
		return "School help differs from the installed source"
	if not controls[5].drawn or not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	match evidence.step:
		"opening":
			evidence.generalBytes = help.inputBytes
			return _choose(session, pane, evidence, evidence.first, "first")
		"first":
			evidence.helpBytes = help.inputBytes
			return _choose(session, pane, evidence, evidence.first, "repeat")
		"repeat":
			if evidence.helpBytes != help.inputBytes: return "Repeated school pick changed help"
			evidence.repeatStable = true
			return _choose(session, pane, evidence, evidence.second, "second")
		"second":
			if evidence.canRecommend:
				if not session.probe_browser_click(pane, "recommendbutton", 2): return "School recommendation missed"
				evidence.picks.append(2)
				evidence.step = "recommended"
				return ""
		"recommended":
			evidence.recommended = expected
			evidence.recommendedBytes = help.inputBytes
	evidence.baselineProtected = true
	evidence.step = "cancel"
	return ""
