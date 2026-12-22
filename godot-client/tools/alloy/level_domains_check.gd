extends "res://tools/alloy/chooser_domains_check.gd"
## Use the same physical rows, chosen hooks and CX hit checks as creation.
## Mode 1 belongs to the current Level Up ticket and resolves its own package.
const Children = preload("res://systems/native_data/level_up_child_models.gd")
const Recommendations = preload("res://systems/native_data/level_up_post_recommendation.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")

var _entries: Array = []
var _scrolls := 0

func _begin_domains(pane, draft, evidence: Dictionary) -> String:
	var state = pane.state
	var source := Children.domains(draft.received, draft.tables, draft.text, draft.class_id)
	if not source.ready or source.entries != state.model.entries or not state.chosen.is_empty() \
			or state.selected_chosen != -1 or state.selected_available != -1:
		return "Level Domains did not open the active Cleric choices"
	_data = evidence
	_data.picks = []
	_ticket = pane.scope.duplicate()
	_entries = source.entries.duplicate(true)
	var named := []
	for entry in _entries:
		_ids.append(entry.id)
		if entry.name != pane.data_text.raw({"strRef":entry.title}): return "Level Domains lost its installed name"
		if not entry.name.strip_edges().is_empty() and not pane.data_text.raw({"strRef":entry.description}).is_empty():
			named.append(entry.id)
	if _ids != state.available_ids or named.size() < 3:
		return "Need three labeled domain choices with active help"
	evidence.merge({"rows":_ids.size(), "first":named[0], "second":named[1], "blocked":named[2],
			"canRecommend":pane.can_recommend, "recommended":[]})
	return ""

func _pick(session, pane, native: Dictionary, id: int, slot: int, next: String) -> String:
	var chosen: bool = pane.state.chosen.has(id)
	var index: int = (pane.state.chosen if chosen else pane.state.available_ids).find(id)
	if index < 0: return "Level Domains lost a requested physical row"
	var row: Dictionary = native.chosen[index] if chosen else native.rows[index]
	var rect: Rect2 = pane.slot_bounds(slot + id)
	if not rect.has_area() or pane.pick(rect.get_center()) != slot + id:
		if chosen: return "Level Domains lost a chosen hook"
		var before: int = pane._lists[0].top
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]: Pointer._button(session.root, pane.slot_bounds(28).get_center(), down, wheel)
		_scrolls += 1
		if _scrolls > _ids.size() or before == pane._lists[0].top: return "Level Domains row did not become pickable"
		return ""
	_scrolls = 0
	if row.nameVertices <= 0: return ""
	if not pane.state.entry(id).icon.is_empty():
		if row.final or row.image <= 0: return "Missing Level Domains icon"
		if not row.resident or row.recipe < 0 or row.texture <= 0: return ""
	var suffix := ":add" if slot == 2000 else (":remove" if slot == 3000 else "")
	var issue := _domain_click(session, pane, id, suffix, slot)
	if not issue.is_empty(): return issue
	_data.step = next
	return ""

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var draft = pane._creator.source_runtime.source_owner
	var state = pane.state
	var panel: Dictionary = draw.levelPanel
	var native: Dictionary = panel.domains
	if not state.model.get("ready", false): return "Level Domains has no active domain table"
	if evidence.step == "opening" and not evidence.has("rows"):
		var issue := _begin_domains(pane, draft, evidence)
		if not issue.is_empty(): return issue
	if pane.scope != _ticket or state.model.entries != _entries or native.model.to_lower() != "ctl_cg_lstbx20" \
			or native.list != controls[7].button or native.list <= 0 or native.scene <= 0 or native.camera <= 0 \
			or native.rail.bar <= 0 or not _rows_match(native, state):
		return "Level Domains changed its rows, physical order or attachments"
	if not native.clipped: return ""
	var pair := [evidence.first, evidence.second]
	var expected := []
	var selected := -1
	var available := -1
	var subject := -1
	match evidence.step:
		"opening": pass
		"help":
			subject = evidence.first
			available = _ids.find(subject)
		"first":
			expected = [evidence.first]
			subject = evidence.first
			selected = 0
		"pair", "blocked":
			expected = pair
			subject = evidence.second
			selected = 1
		"removed":
			expected = [evidence.second]
			subject = evidence.first
			available = state.available_ids.find(subject)
		"recommended":
			var result := Recommendations.lookup("domains", draft.received, draft.class_id, draft.tables)
			if not result.ready or not result.apply or not draft.recommendation_diagnostics.has("domains"):
				return "Cleric domain recommendations did not return an active package"
			expected = result.nativeValues
			if expected.size() != 2 or expected[0] == expected[1] or state.model.recommended != expected:
				return "Level Domains did not receive two distinct package choices"
			selected = 0
			subject = expected[0]
		_: return "Unexpected Level Domains trial step"
	var complete := expected.size() == 2
	if state.chosen != expected or state.selected_chosen != selected or state.selected_available != available \
			or state.can_accept() != complete or panel.enabled != (2 | int(complete) | (int(evidence.canRecommend) << 2)) \
			or state.available_ids != _ids.filter(func(id): return not expected.has(id)):
		return "Level Domains changed selection, press permissions or available IDs"
	var refs := [6011, 5985]
	if subject >= 0:
		var entry: Dictionary = state.entry(subject)
		refs = [entry.title, entry.description]
	var encoded := Encoding.encode(pane.data_text.raw({"strRef":refs[1]}), 0, true, true)
	var help: Dictionary = native.help
	if pane.help_refs != refs or not encoded.ready or help.inputBytes != encoded.bytes.size() \
			or help.model.to_lower() != "ctl_cg_clericd" or help.text != controls[6].text \
			or help.list != controls[6].button or controls[5].parent != help.list or help.text <= 0 or help.rail.bar <= 0:
		return "Level Domains help differs from the active TLK and selected row"
	if not encoded.bytes.is_empty() and (not help.clipped or help.lines <= 0 or help.vertices <= 0): return ""
	if not pane.data_text.raw({"strRef":refs[0]}).is_empty() and not controls[5].drawn: return ""
	match evidence.step:
		"opening": return _pick(session, pane, native, evidence.first, 1000, "help")
		"help":
			evidence.helpBytes = help.inputBytes
			return _pick(session, pane, native, evidence.first, 2000, "first")
		"first": return _pick(session, pane, native, evidence.second, 2000, "pair")
		"pair":
			if not _click(session, pane, "domain:" + str(evidence.blocked) + ":add", 2000 + evidence.blocked).is_empty():
				return "Level Domains disabled third add missed"
			if not pane.presented or state.chosen != pair: return "Level Domains admitted a third choice"
			evidence.step = "blocked"
		"blocked":
			if pane._held >= 0 or pane._pressed >= 0: return "Disabled domain arrow retained input"
			evidence.fullBlocked = true
			return _pick(session, pane, native, evidence.first, 3000, "removed")
		"removed":
			evidence.removed = true
			if evidence.canRecommend:
				var issue := _click(session, pane, "recommendbutton", 2)
				if not issue.is_empty(): return issue
				evidence.step = "recommended"
				return ""
		"recommended": evidence.recommended = expected.duplicate()
	if evidence.step in ["removed", "recommended"]:
		evidence.baselineProtected = draft.selected_domains.is_empty() and draft.domain_grants.is_empty()
		if not evidence.baselineProtected: return "Level Domains modified the accepted draft"
		evidence.step = "cancel"
	return ""
