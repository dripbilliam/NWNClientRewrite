extends RefCounted
## The rejoin draft accepts Feats, exercises the real spell book and cancels
## in CG_SPELLS. No spell acceptance, character submission or export.
const Feats = preload("res://tools/alloy/chooser_feats_check.gd")
const InfoProbe = preload("res://tools/alloy/chooser_feat_popups_check.gd")
const Layout = preload("res://systems/native_data/creation_spells_layout.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
enum Step { OPEN, DISABLED, LEVEL, SELECTED, INFO, ADDED, KNOWN, REMOVED, RECOMMENDED, CANCELLED }
var _step := Step.OPEN
var _data := {}
var _ticket := []
var _previous := -1
var _request := -1
var _skills := {}
var _feats := []
var _initial := {}
var _index := -1
var _scrolls := 0
var _events := []
var _popup := InfoProbe.new()
var retired_view := -1

func begin(creator, receipt: Dictionary, previous_request: int) -> String:
	var front = creator.source_frontend
	var dialog = front.spells
	var draft: Dictionary = creator.rules.draft
	if not receipt.has("subraceOK") or draft.classId != receipt.classChoice.id or draft.packageId != receipt.skills.packageId \
			or creator.source_post.stage != 3 or creator.spells_request != previous_request + 1 \
			or not front.owns(front.ticket) or front.child != "package-spells" or not dialog.wanted \
			or dialog is Control or "frame" in dialog or "assets" in dialog or "content" in dialog or "rows" in dialog \
			or "data_art" in dialog or "empty_label" in dialog or "bodies" in dialog or front.spells_art != null:
		return "Unexpected Spells owner after Feats OK"
	_request = previous_request
	_previous = receipt.feats.view
	_ticket = front.ticket.duplicate()
	_skills = draft.skills.duplicate()
	_feats = draft.feats.duplicate(true)
	_data = {"picks":[], "classId":draft.classId, "packageId":draft.packageId}
	receipt.spells = _data
	return ""

func preparing(creator) -> bool:
	var front = creator.source_frontend
	if not is_instance_valid(front) or not front.owns(_ticket) or not front.spells_applying: return false
	if _step == Step.OPEN:
		return creator.phase == "spells-opening" and creator.spells_request == _request + 1
	return _step == Step.RECOMMENDED and creator.phase == "spells-preparing" and front.spells.busy \
			and front.spells.view == _data.view and creator.spells_request == _request + 2

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX Spells hit %d" % slot
	_step = next
	_data.picks.append(slot)
	return ""

func _spell_books(creator) -> bool:
	var rules = creator.rules
	var source = creator.source_spells
	if not source.current(rules, creator.ui.text, creator.summary_identity()) or source.receipt.completed \
			or source.receipt.events != _events or source.receipt != rules.creation_spell_selection \
			or not rules.draft.get("sourceSpellChoices", false) or rules.draft.known.size() != 10 \
			or rules.draft.memorized != source.receipt.initialMemorized: return false
	for level in 10:
		if rules.draft.known.get(level) != source.state.known[level]: return false
	return true

func _choose(session, dialog, native: Dictionary, known: bool) -> String:
	var kind := "known" if known else "available"
	var side := int(known)
	var slot := (Feats.KNOWN if known else Feats.AVAILABLE) + _index
	var entry: Dictionary = dialog.model[kind][_index]
	var box: Rect2 = dialog.slot_bounds(slot)
	var arrow: Rect2 = dialog.slot_bounds(slot + Feats.ARROW)
	var viewport: Rect2 = dialog.slot_bounds(28 + side)
	if not viewport.has_area(): return "Missing native Spells viewport"
	if not box.has_area() or box.size.y < native.step * 0.6 or not arrow.has_area():
		var wheel := MOUSE_BUTTON_WHEEL_UP if _index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		var old: int = dialog._lists[side].top
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		_scrolls += 1
		if old == dialog._lists[side].top or _scrolls > native.count: return "Cannot reveal the current spell"
		return ""
	if not viewport.has_point(box.get_center()) or dialog.pick(box.get_center()) != slot \
			or dialog.pick(arrow.get_center()) != slot + Feats.ARROW or not entry.enabled:
		return "The selected Spells row or arrow lost its native hit"
	var row: Dictionary = native.rows[_index]
	if row.final: return "CX could not load the selected spell icon"
	if not row.resident or row.texture <= 0: return ""
	if not native.clipped or row.nameVertices <= 0 or row.recipe < 0: return ""
	_data[kind] = {"id":entry.id, "index":_index, "count":native.count, "list":native.list, "scene":native.scene,
			"camera":native.camera, "step":native.step, "scrolls":_scrolls, "nameText":row.nameText,
			"nameVertices":row.nameVertices, "button":row.button, "hasIcon":true, "image":row.image,
			"recipe":row.recipe, "texture":row.texture, "resident":row.resident, "arrow":row.arrow, "info":row.info}
	_scrolls = 0
	return _click(session, dialog, kind + ":" + str(_index), slot, Step.KNOWN if known else Step.SELECTED)

func _selected(dialog, native: Dictionary, kind: String) -> bool:
	var saved: Dictionary = _data[kind]
	var row: Dictionary = native.rows[_index]
	return dialog.selected[kind] == saved.id and _index == native.selected and row.clip == "checkedup" \
			and row.button == saved.button and row.image == saved.image and row.nameText == saved.nameText \
			and row.arrow == saved.arrow and row.info == saved.info

func _advance(session, creator, dialog, panel: Dictionary, controls: Dictionary, mask: int) -> String:
	var current: Dictionary = dialog.model
	var native: Dictionary = panel.spells
	var state = creator.source_spells.state
	match _step:
		Step.OPEN:
			var disabled: int = current.tabs.rfind(false)
			if disabled < 0 or current.remaining < 2 or current.cannotLearn or current.canAccept or not current.known.is_empty() \
					or not current.tabs[current.level] or not _stale(_previous):
				return "Missing editable first-level Bard choices or retired Feats owner"
			_initial = current.duplicate(true)
			var tab: Dictionary = native.levels[current.level]
			var level_button: int = controls[int(tab.slot)].button
			if level_button <= 0: return "Missing active spell tab owner"
			_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":dialog.view, "scene":panel.scene,
					"camera":panel.camera, "panel":panel.panel, "issued":panel.issued, "presents":panel.presents,
					"enabled":panel.enabled, "remainingText":controls[5].text, "remaining":current.remaining, "level":current.level,
					"tabMask":mask, "disabledLevel":disabled, "tabCount":native.levels.size(), "residentTabs":native.levels.filter(func(item): return item.resident).size(),
					"levelButton":level_button,
					"levelTexture":tab.texture, "levelRecipe":tab.recipe})
			return _click(session, dialog, "spelllevel" + str(disabled), 12 + disabled, Step.DISABLED)
		Step.DISABLED:
			if current != _initial or dialog._pressed >= 0 or dialog._held >= 0:
				return "Disabled spell level changed the selection or started an action"
			_data.disabled = true
			_events.append({"operation":"level", "id":current.level})
			return _click(session, dialog, "spelllevel" + str(current.level), 12 + current.level, Step.LEVEL)
		Step.LEVEL:
			if current != _initial: return "Reopening the active spell level changed the book"
			if _index < 0:
				for i in current.available.size():
					var entry: Dictionary = current.available[i]
					if not entry.enabled or not entry.icon is String or entry.icon.is_empty() or entry.name.is_empty(): continue
					if dialog.data_text.raw({"strRef":int(entry.description) & 0xffffffff}).is_empty(): continue
					_index = i
					break
				if _index < 0: return "No installed spell with a name, description and icon"
			return _choose(session, dialog, native.available, false)
		Step.SELECTED:
			if current != _initial or not _selected(dialog, native.available, "available"):
				return "Spells failed to retain its selected available row"
			_step = Step.INFO
			return _popup.begin(dialog, _data, _initial, true)
		Step.INFO:
			var issue := _popup.advance(session, dialog, native)
			if not issue.is_empty() or not _popup.finished: return issue
			if not _selected(dialog, native.available, "available"): return "Spell Info lost the selected available row"
			_events.append({"operation":"add", "id":_data.available.id})
			return _click(session, dialog, "available:" + str(_index) + ":arrow", Feats.AVAILABLE + Feats.ARROW + _index, Step.ADDED)
		Step.ADDED:
			if current.level != _initial.level or current.remaining != _initial.remaining - 1 or current.known.size() != 1 \
					or current.known[0].id != _data.available.id or state.known[current.level] != [_data.available.id] \
					or state.available_ids.has(_data.available.id) or current.available.size() + 1 != _initial.available.size():
				return "Spells add did not move the requested physical spell into Known"
			_data.added = true
			_data.afterAdd = current.remaining
			_index = 0
			return _choose(session, dialog, native.known, true)
		Step.KNOWN:
			if not _selected(dialog, native.known, "known") or _data.available.id != _data.known.id:
				return "Known spell selection does not match the current draft"
			_events.append({"operation":"remove", "id":_data.known.id})
			return _click(session, dialog, "known:" + str(_index) + ":arrow", Feats.KNOWN + Feats.ARROW + _index, Step.REMOVED)
		Step.REMOVED:
			if current != _initial or state.known != state.baseline: return "Spell removal did not restore both lists and the budget"
			_data.removed = true
			# The real creation editor resets the event receipt before Recommend.
			_events = [{"operation":"reset"}, {"operation":"recommend"}]
			return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
		Step.RECOMMENDED:
			if not current.canAccept or current.remaining != 0 or current.known.is_empty():
				return "Spell recommendation did not complete the pending book"
			var recommended := 0
			for level in 10:
				for id in state.known[level]:
					if state.baseline[level].has(id): continue
					if not state.eligible[level].has(id): return "Spell recommendation included an ineligible entry"
					recommended += 1
			if recommended < _initial.remaining: return "Incomplete spell recommendation"
			_data.merge({"recommended":recommended, "afterRecommend":current.remaining, "requests":creator.spells_request - _request})
			retired_view = dialog.view
			return _click(session, dialog, "cancelbutton", 1, Step.CANCELLED)
	return "CG_SPELLS unexpectedly remained active after Cancel"

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.spells
	var draft: Dictionary = creator.rules.draft
	if not front.owns(_ticket) or front.child != "package-spells" or dialog.scope != _ticket or not dialog.wanted \
			or not dialog.modal_lease.active or front.scope != creator.summary_identity() or front.spells_art != null \
			or front.main.visible or front.surface.visible or front.feats.visible or front.feats.modal_lease.active \
			or creator.source_post.stage != 3 or draft.classId != _data.classId or draft.packageId != _data.packageId \
			or draft.skills != _skills or draft.feats != _feats:
		return "CG_SPELLS lost the accepted Feats draft or its child owner"
	if preparing(creator): return ""
	if creator.spells_request != _request + (2 if _step == Step.RECOMMENDED else 1) or not _spell_books(creator):
		return "Spells lost the current book or changed the expected draft operations"
	if _step == Step.INFO and _popup.covered(): return _popup.modal(session, dialog)
	if not dialog.is_visible_in_tree(): return ""
	var current: Dictionary = creator.spell_source_model(creator.summary_identity())
	if not current.ready or dialog.model != current or front.spells_applying or dialog.busy \
			or not dialog.available() or not dialog.modal_lease.admits():
		return "Spells presented an obsolete set of choices"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 28 or panel.model.to_lower() != "pnl_chr_genm" or panel.view != dialog.view \
			or panel.view <= _previous or (_data.has("view") and panel.view != _data.view) or panel.scene <= 0 \
			or panel.camera <= 0 or panel.panel <= 0 or panel.pending or not panel.spells is Dictionary \
			or panel.feats != null or panel.creation != null or state.preNotice != null or state.preBrowserRetired != _previous \
			or front.feats.view > 0 or front.feats.presented or state.mainGate or state.inModule:
		return "CG_SPELLS did not exclusively replace the retired Feats chooser"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	var native: Dictionary = panel.spells
	if native.remaining != str(int(current.remaining)) or native.level != current.level \
			or native.available.scene == native.known.scene or native.available.camera == native.known.camera \
			or native.levels.size() != 10 or native.empty != current.empty or native.cannotLearn != current.cannotLearn:
		return "CX Spells counter, list identity or conditional label disagrees with the current book"
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	for slot in range(24):
		if slot == 8: continue
		if not controls.has(slot): return "Missing Spells control %d" % slot
		if slot in [7, 9] or (slot >= 12 and slot < 22): continue
		if (slot == 22 and not current.empty) or (slot == 23 and not current.cannotLearn): continue
		if controls[slot].text <= 0 or not controls[slot].drawn or not controls[slot].visible: return ""
	var mask := 0
	for i in 10:
		var slot: int = 12 + i
		var control: Dictionary = controls[slot]
		var tab: Dictionary = native.levels[i]
		if current.tabs[i]: mask |= 1 << i
		if control.button <= 0 or control.parent != native.available.list or control.model.to_lower() != "ctl_cg_btn_splvl" \
				or not control.visible or tab.slot != slot or tab.icon.to_lower() != Layout.ICONS[i] or tab.texture <= 0:
			return "Missing or detached SpellLevel button or native icon %d" % i
		if tab.final: return "CX could not load spell level icon %d" % i
		if not tab.resident: return ""
		if i == current.level and tab.recipe < 0: return ""
		if (control.clip == "disabled") == current.tabs[i] or (control.clip == "checkedup") != (i == current.level):
			return "SpellLevel clip differs from the editable levels"
	if panel.enabled != ((mask << 12) | 14 | int(current.canAccept)) or panel.checks != (1 << (12 + current.level)) \
			or (controls[0].clip == "disabled") == current.canAccept:
		return "CX Spells buttons disagree with level or acceptance"
	for kind in ["available", "known"]:
		var issue := Feats.check_list(dialog, native[kind], kind, controls[7 if kind == "available" else 9], true)
		if not issue.is_empty(): return issue
	return _advance(session, creator, dialog, panel, controls, mask)

func finish(creator, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.spells
	var source = creator.source_spells
	var rules = creator.rules
	if _step != Step.CANCELLED or not _data.has("view") or retired_view != _data.view or front.main.view <= retired_view \
			or not _stale(retired_view) or front.owns(_ticket) or dialog.visible or dialog.presented or dialog.view > 0 \
			or dialog.modal_lease.active or dialog.popup.wanted or dialog.popup.view > 0 or dialog.popup.modal_lease.active \
			or front.spells_applying or creator.phase != "editing" or panel.spells != null or creator.source_post.stage != 0 \
			or creator.spells_request != _request + 3 or source.owner != null or not source.receipt.is_empty() \
			or source.state.ready or not rules.creation_spell_selection.is_empty() or rules.creation_spell_text != null \
			or not rules.draft.known.is_empty() or not rules.draft.memorized.is_empty() or rules.draft.has("sourceSpellChoices"):
		return "Spells Cancel retained a modal, spell choice or operation"
	_data.merge({"returnedView":front.main.view, "cancelled":true, "restored":true, "stale":true, "legacyIdle":true})
	return ""
