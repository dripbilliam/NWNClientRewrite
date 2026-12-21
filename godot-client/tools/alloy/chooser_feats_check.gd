extends RefCounted
## Second private visit only. Inspect and edit ordinary and grouped feats.
## Continue through Feats OK into the scoped Spells trial.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Packages = preload("res://systems/native_data/creation_package_rules.gd")
const Tables = preload("res://systems/native_data/creation_feat_tables.gd")
const AVAILABLE := 100000
const KNOWN := 400000
const ARROW := 100000
enum Step { OPEN, AVAILABLE_SELECTED, ADDED, DENIED, KNOWN_SELECTED, REMOVED, POPUPS, RECOMMENDED, ACCEPTED }
var _step := Step.OPEN
var _ticket := []
var _data := {}
var _draft := {}
var _initial := {}
var _former := -1
var _requests := -1
var _package_request := -1
var _skill_request := -1
var _index := -1
var _known_index := -1
var _scrolls := [0, 0]
var _preferences := ""
var _popups
var retired_view := -1
var spell_request := -1
var _committed := []

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX Feats hit %d" % slot
	_step = next
	_data.picks.append(slot)
	return ""

func begin(creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.feats
	if not receipt.has("subraceOK") or front.child != "package-feats" or not front.owns(front.ticket) \
			or dialog is Control or not dialog.visible or front.feats_art != null or "frame" in dialog or "assets" in dialog \
			or "icons" in dialog or "data_art" in dialog or "bodies" in dialog or "foreground_labels" in dialog:
		return "Unexpected Feats owner on Skills acceptance"
	_former = receipt.skills.view
	_requests = creator.feats_request
	_package_request = creator.package_request
	_skill_request = creator.skills_request
	_ticket = front.ticket.duplicate()
	_draft = creator.rules.draft.duplicate(true)
	_initial = creator.feat_source_model(creator.summary_identity())
	if not _initial.ready or _initial != dialog.model or _initial.remaining < 1 or not _initial.selected.is_empty() \
			or _draft.skills.is_empty() or _draft.packageId != receipt.skills.packageId or not _draft.feats.is_empty():
		return "Feats did not admit current post-Skills requirements"
	_preferences = Packages.resource(creator.rules, creator.rules.row("packages", _draft.packageId), "FeatPref2DA")
	if _preferences.is_empty() or creator.rules.rows(_preferences).is_empty(): return "Missing installed package feat preferences"
	for i in _initial.available.size():
		var entry: Dictionary = _initial.available[i]
		if entry.has("children") or not entry.enabled or entry.name.is_empty() or entry.icon.is_empty(): continue
		if _initial.known.any(func(other): return other.name == entry.name): continue
		_index = i
		break
	if _index < 0: return "No eligible ungrouped feat in the admitted draft"
	_data = {"picks":[], "remaining":_initial.remaining}
	receipt.feats = _data
	return ""

func preparing(creator) -> bool:
	var front = creator.source_frontend
	return creator.phase == "feats-preparing" and _step == Step.RECOMMENDED and is_instance_valid(front) \
			and front.owns(_ticket) and front.child == "package-feats" and front.feats_applying and front.feats.busy \
			and front.feats.view == _data.view and creator.feats_request == _requests + 1 \
			and creator.package_request == _package_request and creator.skills_request == _skill_request

static func check_list(dialog, native: Dictionary, kind: String, box: Dictionary, spells := false) -> String:
	var entries: Array = dialog.model[kind]
	var known := kind == "known"
	var selected: int = dialog.selected[kind]
	var expected := "ctl_cg_lstbxft" if known else "ctl_cg_voice_bx"
	if spells:
		expected = "ctl_cg_spellhlp" if known else "ctl_cg_spells"
		var spell_id := selected
		selected = entries.find_custom(func(entry): return entry.id == spell_id)
	if native.model.to_lower() != expected or native.list != box.button \
			or native.list <= 0 or native.scene <= 0 or native.camera <= 0 or native.count != entries.size() \
			or native.rows.size() != entries.size() or native.selected != selected or native.step <= 0 \
			or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Missing native Feats list or incorrect selection for " + kind
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var row: Dictionary = native.rows[i]
		var icon: String = entry.icon if entry.icon is String else ""
		if row.index != i or row.button <= 0 or row.model.to_lower() != "ctl_cg_btn_feat" or row.nameText <= 0 \
				or row.enabled != entry.enabled or row.arrow <= 0 or row.arrowParent != row.button \
				or row.arrowModel.to_lower() != ("ctl_cg_btn_left" if known else "ctl_cg_btn_right") \
				or row.info <= 0 or row.infoParent != row.button or row.icon.to_lower() != icon.to_lower():
			return "Feats list enrollment disagrees with the current " + kind + " row"
		if icon.is_empty():
			if row.image != 0 or row.imageParent != 0 or row.recipe != -1: return "Unexpected Feats image"
		elif row.image <= 0 or row.imageParent != row.button or str(row.imageModel).to_lower() != "gui_icon_1x1s":
			return "The Feats icon is detached from its row"
		if not entry.enabled and row.clip != "disabled": return "A granted feat stayed interactive"
	return ""

func _choose(session, dialog, native: Dictionary, known: bool) -> String:
	var side := int(known)
	var kind := "known" if known else "available"
	var index := _known_index if known else _index
	var slot := (KNOWN if known else AVAILABLE) + index
	var entry: Dictionary = dialog.model[kind][index]
	if not entry.enabled or entry.has("children") or entry.id != _initial.available[_index].id:
		return "The intended ungrouped Feats selection changed"
	var viewport: Rect2 = dialog.slot_bounds(28 + side)
	if not viewport.has_area(): return "Missing CX Feats viewport"
	var box: Rect2 = dialog.slot_bounds(slot)
	var arrow: Rect2 = dialog.slot_bounds(slot + ARROW)
	if not box.has_area() or box.size.y < native.step * 0.6 or not arrow.has_area():
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		var old: int = dialog._lists[side].top
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		_scrolls[side] += 1
		if old == dialog._lists[side].top or _scrolls[side] > native.count:
			return "Feats refused a required " + kind + " scroll"
		return ""
	if not viewport.has_point(box.get_center()) or dialog.pick(box.get_center()) != slot \
			or dialog.pick(arrow.get_center()) != slot + ARROW:
		return "The intended Feats row or arrow lost its native hit"
	var row: Dictionary = native.rows[index]
	if not native.clipped or row.nameVertices <= 0 or row.recipe < 0: return ""
	var tag := kind + ":" + str(index)
	if _step in [Step.OPEN, Step.DENIED]:
		_data[kind] = {"id":entry.id, "index":index, "count":native.count, "list":native.list, "scene":native.scene,
				"camera":native.camera, "step":native.step, "scrolls":_scrolls[side], "nameText":row.nameText,
				"nameVertices":row.nameVertices, "button":row.button, "hasIcon":true, "image":row.image,
				"recipe":row.recipe, "arrow":row.arrow, "info":row.info}
		return _click(session, dialog, tag, slot, Step.KNOWN_SELECTED if known else Step.AVAILABLE_SELECTED)
	var saved: Dictionary = _data[kind]
	if native.selected != index or row.clip != "checkedup" or row.button != saved.button or row.nameText != saved.nameText \
			or row.image != saved.image or row.arrow != saved.arrow or row.info != saved.info:
		return "Feats selection did not retain its real " + kind + " row"
	return _click(session, dialog, tag + ":arrow", slot + ARROW, Step.REMOVED if known else Step.ADDED)

func _verify_recommendation(creator, model: Dictionary) -> String:
	var chosen: Array = model.selected
	if creator.feats_request != _requests + 1 or chosen.is_empty() \
			or model.remaining != _initial.remaining - chosen.size():
		return "Feats Recommend did not allocate from the selected package"
	var preferences: Dictionary = creator.rules.tables[_preferences]
	var found := 0
	for i in creator.rules.rows(_preferences).size():
		var ref := Tables.integer(preferences, i, "FeatIndex")
		if not ref.ready: return "Invalid installed feat preference"
		if ref.ok and (int(ref.value) & 65535) == chosen[found]:
			found += 1
			if found == chosen.size(): break
	if found != chosen.size(): return "Recommended feats are not in active package order"
	for id in chosen:
		if not model.known.any(func(entry): return entry.id == id and entry.enabled):
			return "A recommended feat is absent from the native Known list"
	_data.merge({"recommended":chosen.size(), "afterRecommend":model.remaining, "requests":1})
	return ""

func _advance(session, creator, dialog, native: Dictionary) -> String:
	var model: Dictionary = dialog.model
	match _step:
		Step.OPEN, Step.AVAILABLE_SELECTED:
			if model != _initial: return "Inspecting an available feat changed the actual selection"
			return _choose(session, dialog, native.available, false)
		Step.ADDED, Step.DENIED, Step.KNOWN_SELECTED:
			var id: int = _data.available.id
			_known_index = _initial.known.size()
			if model.selected != [id] or model.remaining != _initial.remaining - 1 \
					or model.known.size() != _known_index + 1 or model.known[_known_index].id != id \
					or model.known.slice(0, _known_index) != _initial.known:
				return "The add arrow did not add just the requested ungrouped feat"
			_data.merge({"added":true, "afterAdd":model.remaining})
			if _step == Step.ADDED:
				if _known_index <= 0 or model.known[0].enabled or native.known.rows[0].clip != "disabled":
					return "Expected a granted feat before the new Known choice"
				if not session.probe_browser_click(dialog, "known:0:arrow", KNOWN + ARROW):
					return "Missing native granted feat arrow"
				_step = Step.DENIED
				return ""
			if _step == Step.DENIED:
				if dialog.busy or dialog.selected.known != -1 or creator.source_frontend.feats_applying \
						or creator.feats_request != _requests or dialog.popup.wanted or dialog._held >= 0 or dialog._pressed >= 0:
					return "Granted feat click started a selection or pending action"
				_data.denied = {"slot":KNOWN + ARROW, "id":model.known[0].id, "arrow":native.known.rows[0].arrow, "unchanged":true}
			return _choose(session, dialog, native.known, true)
		Step.REMOVED:
			if model != _initial or not creator.source_feats.selected.is_empty():
				return "Removing the chosen feat did not restore both lists and the budget"
			_data.removed = true
			_popups = preload("res://tools/alloy/chooser_feat_popups_check.gd").new()
			_step = Step.POPUPS
			return _popups.begin(dialog, _data, _initial)
		Step.POPUPS:
			var problem: String = _popups.advance(session, dialog, native)
			if not problem.is_empty() or not _popups.finished: return problem
			return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
		Step.RECOMMENDED:
			var issue := _verify_recommendation(creator, model)
			if not issue.is_empty(): return issue
			if not model.canAccept or not receipt_ready(creator): return "The recommended Feats draft cannot continue to Spells"
			for row in model.known:
				if row.enabled: _committed.append({"id":int(row.id), "kind":"source"})
			spell_request = creator.spells_request
			retired_view = dialog.view
			return _click(session, dialog, "okbutton", 0, Step.ACCEPTED)
	return "Feats unexpectedly remained open after OK"

func receipt_ready(creator) -> bool:
	var source := preload("res://systems/native_data/creation_post_feats.gd").creation_source(creator.rules)
	return _draft.classId == 1 and source.get("SpellbookRestricted") == 1 and source.get("SkipSpellSelection") == 0 \
			and source.get("PickDomains") == 0 and source.get("PickSchool") == 0

func accepted(creator) -> bool:
	var front = creator.source_frontend
	return _step == Step.ACCEPTED and front.child == "package-spells" and not front.owns(_ticket) \
			and not front.feats.visible and not front.feats.modal_lease.active and not _committed.is_empty() \
			and creator.rules.draft.feats == _committed and creator.rules.draft.get("sourceFeatChoices", false) \
			and creator.rules.draft.skills == _draft.skills and creator.feats_request == _requests + 1 \
			and creator.package_request == _package_request and creator.skills_request == _skill_request

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.feats
	if not front.owns(_ticket) or front.child != "package-feats" or dialog.scope != _ticket or not dialog.wanted \
			or not dialog.modal_lease.active or front.scope != creator.summary_identity() or front.main.visible \
			or front.surface.visible or front.skills.visible or front.skills.modal_lease.active or front.feats_art != null \
			or creator.package_request != _package_request or creator.skills_request != _skill_request or creator.rules.draft != _draft:
		return "Feats lost its Skills owner or committed the draft before acceptance"
	if _step == Step.POPUPS and _popups.covered(): return _popups.modal(session, dialog)
	if preparing(creator) or not dialog.is_visible_in_tree(): return ""
	var current: Dictionary = creator.feat_source_model(creator.summary_identity())
	if not current.ready or dialog.model != current or current.selected != creator.source_feats.selected:
		return "Feats presented obsolete eligibility, choices or class data"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 25 or panel.model.to_lower() != "pnl_chr_genm" or panel.view != dialog.view \
			or panel.view <= _former or (_data.has("view") and _data.view != dialog.view) or panel.scene <= 0 \
			or panel.camera <= 0 or panel.panel <= 0 or panel.enabled != 14 + int(current.canAccept) or panel.pending \
			or not panel.feats is Dictionary or panel.skills != null or panel.creation != null or state.preNotice != null \
			or state.preBrowserRetired != _former or front.skills.view > 0 or front.skills.presented \
			or state.mainGate or state.inModule or not dialog.available() or not dialog.modal_lease.admits() or dialog.busy:
		return "CG_FEATS did not exclusively replace the retired Skills view"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	for slot in [0,1,2,3,4,5,6,7,9,10,11]:
		if not controls.has(slot): return "Missing Feats control %d" % slot
		if slot in [7,9]: continue
		if controls[slot].text <= 0 or not controls[slot].drawn or not controls[slot].visible: return ""
	if not _data.has("view"):
		if not _stale(_former): return "Retired Skills still accepts input under Feats"
		_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":dialog.view,
				"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "issued":panel.issued,
				"presents":panel.presents, "enabled":panel.enabled, "remainingText":controls[5].text})
	var native: Dictionary = panel.feats
	if native.remaining != str(int(current.remaining)) or (controls[0].clip != "disabled") != current.canAccept \
			or native.available.scene == native.known.scene or native.available.camera == native.known.camera:
		return "Feats list views, remaining points or acceptance differ from the current choice"
	for kind in ["available", "known"]:
		var issue := check_list(dialog, native[kind], kind, controls[7 if kind == "available" else 9])
		if not issue.is_empty(): return issue
	return _advance(session, creator, dialog, native)

func finish(creator, panel: Dictionary, next_view: int) -> String:
	var front = creator.source_frontend
	var dialog = front.feats
	if _step != Step.ACCEPTED or not _data.has("view") or retired_view != _data.view or next_view <= retired_view or front.main.view <= next_view \
			or not _stale(retired_view) or front.owns(_ticket) or dialog.visible or dialog.presented or dialog.view > 0 \
			or dialog.modal_lease.active or front.feats_applying or creator.phase != "editing" or panel.feats != null \
			or creator.package_request != _package_request or creator.skills_request != _skill_request \
			or creator.feats_request != _requests + 1 or not creator.source_feats.selected.is_empty() \
			or not creator.rules.draft.feats.is_empty() or not creator.rules.draft.skills.is_empty():
		return "Feats retained its chooser, actions or draft choices after Spells Cancel"
	_data.merge({"returnedView":next_view, "accepted":true, "restored":true, "stale":true, "legacyIdle":true})
	return ""
