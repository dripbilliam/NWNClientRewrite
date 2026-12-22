extends "res://tools/alloy/level_feats_check.gd"
## Level Spells shares the two lists, arrow hits and CG_SPELLINFO with
## Feats. The Wizard's active spellbook keeps existing spells off both lists.
const Layout = preload("res://systems/native_data/creation_spells_layout.gd")

var spend := false
var _baseline: Array = []
var _other := -1

func _start(pane, state, evidence: Dictionary) -> String:
	_initial = pane.model.duplicate(true)
	if not state.source.memorizes or not state.source.learnScroll or state.source.classLevel != 16 \
			or state.known != state.baseline or state.baseline.size() != 10 or not _initial.known.is_empty() \
			or _initial.level <= 0 or _initial.remaining != 2 or _initial.canAccept or _initial.cannotLearn \
			or pane.popup is Control or pane.popup.wanted:
		return "Expected the Wizard's two unspent choices and current spellbook"
	_baseline = state.baseline.duplicate(true)
	var draft = pane._creator.source_runtime.source_owner
	var context: Dictionary = draft.spells.context
	var books: Dictionary = draft.received.spellbooks
	var received: Array = books.get(str(context.classIndex), books.get(context.classIndex)).known
	var disclosed: Array = received.map(func(id): return int(id))
	var original := []
	for level in 10:
		original.append_array(_baseline[level])
		if _initial.tabs[level] and level != _initial.level and not _baseline[level].is_empty(): _other = level
	original.sort()
	disclosed.sort()
	if original != disclosed: return "Level Spells baseline differs from the received class spellbook"
	if original.is_empty() or _other < 0: return "No prior Wizard spells to verify on a second active level"
	for i in _initial.available.size():
		var entry: Dictionary = _initial.available[i]
		if not entry.enabled or not entry.icon is String or entry.icon.is_empty() or entry.name.strip_edges().is_empty(): continue
		if pane.data_text.raw({"strRef":int(entry.description) & 0xffffffff}).is_empty(): continue
		# Removal reinserts at the lower bound. Pick a unique name so
		# exact ordering is also observable after the refund.
		if _initial.available.any(func(row): return row.id != entry.id and row.name == entry.name): continue
		_info = i
		break
	if _info < 0: return "No eligible Wizard spell with a name, description and icon"
	evidence.merge({"level":_initial.level, "otherLevel":_other, "baselineCount":original.size(),
			"available":_initial.available.size(), "known":_initial.known.size(), "remaining":_initial.remaining,
			"index":_info, "id":_initial.available[_info].id})
	if not pane._is_button(12 + _other): return "Missing spell level control"
	evidence.step = "other"
	return ""

func _level(session, pane, level: int) -> String:
	if not session.probe_browser_click(pane, "spelllevel" + str(level), 12 + level):
		return "Level Spells tab missed"
	return ""

func _spend(session, pane, native: Dictionary, state, evidence: Dictionary) -> String:
	var model: Dictionary = pane.model
	var ids: Array = evidence.added
	var expected := _baseline.duplicate(true)
	expected[evidence.level].append_array(ids)
	if model.level != evidence.level or state.known != expected or model.remaining != evidence.remaining - ids.size() \
			or model.known.map(func(entry): return entry.id) != ids:
		return "Wizard's draft spellbook differs from the requested additions"
	if model.remaining == 0:
		if not model.canAccept or not pane._is_button(0): return "Completed Wizard spells could not be accepted"
		evidence.spent = ids.size()
		evidence.step = "accept"
		return ""
	for index in model.available.size():
		var entry: Dictionary = model.available[index]
		if not entry.enabled or entry.name.strip_edges().is_empty() or entry.id in ids: continue
		# Use the same native arrow and scroll path as the refund check.
		evidence.step = "grant"
		var issue := _row(session, pane, native, index, evidence)
		if not issue.is_empty(): return issue
		if evidence.step == "granted": ids.append(entry.id)
		evidence.step = "spending"
		return ""
	return "No named spell available for the remaining Wizard choice"

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var draft = pane._creator.source_runtime.source_owner
	var state = draft.spells.state
	var model: Dictionary = pane.model
	var panel: Dictionary = draw.levelPanel
	var native: Dictionary = panel.spells
	if native.remaining != str(int(model.remaining)) or native.level != model.level or state.selected_level != model.level \
			or native.empty != model.empty or native.cannotLearn != model.cannotLearn or native.levels.size() != 10 \
			or native.available.scene == native.known.scene or native.available.camera == native.known.camera \
			or bool(int(panel.enabled) & 1) != model.canAccept or panel.checks != (1 << (12 + int(model.level))):
		return "Level Spells controls or budget differ from the active book"
	for level in 10:
		var slot := 12 + level
		var tab: Dictionary = native.levels[level]
		var control: Dictionary = controls[slot]
		if tab.final or tab.slot != slot or tab.icon.to_lower() != Layout.ICONS[level] or tab.texture <= 0 \
				or control.button <= 0 or control.parent != native.available.list or not control.visible \
				or bool(int(panel.enabled) & (1 << slot)) != model.tabs[level] \
				or (control.clip == "disabled") == model.tabs[level] or (control.clip == "checkedup") != (level == model.level):
			return "Level Spells tab %d differs from this Wizard's current choices" % level
		if not tab.resident or (level == model.level and tab.recipe < 0): return ""
	for kind in ["available", "known"]:
		var issue := Lists.check_list(pane, native[kind], kind, controls[7 if kind == "available" else 9], true)
		if not issue.is_empty(): return issue
		for entry in model[kind]:
			if state.baseline[model.level].has(entry.id): return "A previously learned spell entered an editable list"
	if evidence.step == "opening":
		var issue := _start(pane, state, evidence)
		if not issue.is_empty(): return issue
		return _level(session, pane, _other)
	if state.baseline != _baseline: return "A pick changed the Wizard's baseline book"
	if evidence.step == "spending": return _spend(session, pane, native, state, evidence)
	if evidence.step == "other":
		if model.level != _other or not model.known.is_empty() or state.known != _baseline or model.remaining != evidence.remaining:
			return "Level change exposed a protected Wizard spell or changed the budget"
		evidence.otherKnown = _baseline[_other].size()
		evidence.step = "hover"
		return _level(session, pane, evidence.level)
	if evidence.step in ["granted", "remove"]:
		var expected := _baseline.duplicate(true)
		expected[evidence.level].append(evidence.id)
		if state.known != expected or state.available_ids.has(evidence.id) or model.level != evidence.level \
				or model.available.size() != evidence.available - 1 or model.remaining != evidence.remaining - 1 \
				or model.known.size() != 1 or model.known[0].id != evidence.id or not model.known[0].enabled:
			return "Level Spells did not move exactly the chosen spell into Known"
		evidence.granted = true
		evidence.afterGrant = model.remaining
		evidence.step = "remove"
		return _row(session, pane, native, 0, evidence)
	if model != _initial or state.known != _baseline: return "Spell lists, budget or protected book changed unexpectedly"
	match evidence.step:
		"hover", "hovered", "grant":
			return _row(session, pane, native, _info, evidence)
		"closed":
			var issue := _returned(pane, draw, evidence.info)
			if not issue.is_empty(): return issue
			if pane.selected.available != evidence.id or native.available.selected != _info:
				return "Spell Info lost the selected physical spell"
			evidence.step = "grant"
		"removed":
			evidence.removed = true
			evidence.baselineProtected = true
			evidence.afterRemove = model.remaining
			if spend:
				evidence.added = []
				evidence.step = "spending"
			else:
				evidence.step = "cancel"
		_: return "Unexpected Level Spells step"
	return ""
