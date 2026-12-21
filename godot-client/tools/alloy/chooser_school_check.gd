extends "res://tools/alloy/chooser_spells_accept_check.gd"
## Visit the Wizard's real School twice. The second choice must transfer to
## the current spell book. Cancel that book without opening an associate.
const School = preload("res://systems/native_data/creation_school_state.gd")
const Snapshot = preload("res://systems/native_data/creation_feat_snapshot.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Feats = preload("res://tools/alloy/chooser_feats_check.gd")
const FIRST := 16
var _reset := {}
var _accept := false
var _before := {}
var _slot_counts := {}

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	_accept = receipt.has("school")
	if _accept and (not receipt.school.cancelled or not receipt.school.restored or not receipt.school.stale):
		return "School OK requires a verified School cancellation"
	_interim = receipt.school.returnedView if _accept else receipt.skills.returnedView
	var route := Post.creation_source(creator.rules)
	if OS.get_environment("NWNANALOG_ALLOY_CREATION_CLASS") != "10" or receipt.has("subraceOK") \
			or not receipt.skills.cancelled or not receipt.skills.restored or front.main.view != _interim \
			or not front.flow.enabled.packages or front.flow.completed.packages or front.flow.enabled.customize \
			or draft.classId != 10 or draft.packageId != receipt.packages.id or creator.source_post.stage != 0 \
			or route.get("PickDomains") != 0 or route.get("PickSchool") != 1 \
			or route.get("SpellbookRestricted") != 1 or route.get("SkipSpellSelection") != 0 \
			or not draft.known.is_empty() or not draft.skills.is_empty() or not draft.feats.is_empty():
		return "School requires the cancelled Wizard package and a direct transfer to Spells"
	_reset = draft.duplicate(true)
	return _begin_retry(session, creator, receipt, "schoolOK" if _accept else "school")

func preparing(creator) -> bool:
	if creator.phase != "spells-opening": return super.preparing(creator)
	var front = creator.source_frontend
	return _accept and _data.picks.size() == 9 and creator.spells_request == _requests[3]+1 \
			and front.child == "package-spells" and front.spells_applying and not front.owns(_ticket) and front.owns(front.ticket)

func poll(session, creator) -> String:
	var step: int = _data.picks.size()
	if step < 7: return super.poll(session, creator)
	if step > 9: return "School did not return to CG_MAIN"
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	if not front.owns(front.ticket) or front.scope != creator.summary_identity() or front.main.visible or front.surface.visible \
			or front.feats.visible or front.feats.modal_lease.active or draft.classId != 10 or draft.packageId != _data.packageId \
			or draft.skills != _skills or _feats.is_empty() or draft.feats != _feats or creator.package_request != _requests[0]+1 \
			or creator.skills_request != _requests[1]+1 or creator.feats_request != _requests[2]+1:
		return "School lost its accepted Wizard package, Skills or Feats"
	if _accept and step == 9: return _spells(session, creator)
	var dialog = front.school
	if creator.phase != "editing" or creator.source_post.stage != 2 or front.child != "package-school" \
			or front.alloy_dialog() != dialog or dialog is Control or "frame" in dialog or "assets" in dialog \
			or "buttons" in dialog or "help" in dialog or dialog.scope != front.ticket or not dialog.wanted \
			or not dialog.modal_lease.active or creator.spells_request != _requests[3] or draft.school != _reset.school:
		return "Missing exclusive CG_SCHOOL owner or early specialization"
	if not dialog.is_visible_in_tree(): return ""
	var stats: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = stats.get("preBrowser")
	if not panel is Dictionary or panel.role != 30 or panel.view != dialog.view or panel.view <= _data.views[2] \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.school is Dictionary or panel.feats != null or stats.preNotice != null or panel.pending \
			or stats.preBrowserRetired != _data.views[2] or stats.mainGate or stats.inModule \
			or not dialog.modal_lease.admits() or not dialog.available():
		return "CG_SCHOOL did not replace Feats"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	var model: Dictionary = dialog.state.model
	if not _data.has("view"):
		if front.owns(_ticket) or not _stale(_data.views[2]) or model != School.choices(creator.rules) \
				or not model.ready or not model.recommended is int or not dialog.can_recommend:
			return "School did not load the current school and package tables"
		var choice := 1
		while choice in [model.recommended, draft.school]: choice += 1
		if _accept and (_prior.school.chosen != choice or _prior.school.recommended != model.recommended):
			return "Reopened School changed its package or draft"
		_ticket = front.ticket.duplicate()
		_before = draft.duplicate(true)
		_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":dialog.view, "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "draws":panel.issued, "frames":panel.presents,
				"enabled":panel.enabled, "initial":dialog.state.selected, "recommended":model.recommended, "chosen":choice})
	var index: int = 0 if step == 7 else (_data.chosen if step == 8 else _data.recommended)
	var entry: Dictionary = model.entries[index]
	var refs: Array = [381,381] if step == 7 else [entry.title,entry.description]
	if not front.owns(_ticket) or _data.view != dialog.view or panel.panel != _data.panel or draft != _before \
			or dialog.state.selected != index or dialog.help_refs != refs or panel.checks != 1 << (FIRST+index) \
			or panel.enabled != (7 | (511 << FIRST)):
		return "School selection, active choice gate, help or draft changed unexpectedly"
	var controls := {}
	for control in panel.controls:
		controls[int(control.slot)] = control
		if control.text <= 0: return "Missing native School caption"
		if not control.visible or not control.drawn: return ""
	if not controls.has_all([0,1,2,4,5,6]): return "Missing native School control"
	var labels := {0:66,1:67,2:127,4:381}
	for i in School.TAGS.size():
		var slot := FIRST + i
		labels[slot] = 5846 if i == 0 else 372 + i
		if not controls.has(slot): return "Missing School radio"
		var clip: String = controls[slot].clip
		if (i == index and clip != "checkedup") or (i != index and clip not in ["uncheckedup", "hilite"]):
			return "School radio does not match selected specialization"
	for slot in labels:
		if step == 7 and ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", dialog.view, slot) != labels[slot]:
			return "Incorrect installed School label"
		if slot == 4: continue
		var control: Dictionary = controls[slot]
		if control.button <= 0 or control.parent != panel.panel or control.model.to_lower() != ("ctl_btn_pre_360" if slot == FIRST else "ctl_btn_pre_176"):
			return "Missing or detached School radio or button"
	var help: Dictionary = panel.school
	var encoded := Encoding.encode(dialog.data_text.raw({"strRef":refs[1]}), 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 or not help.rail is Dictionary \
			or help.rail.bar <= 0 or help.model.to_lower() != "ctl_cg_help" or controls[6].button != help.list \
			or controls[6].text != help.text or controls[5].parent != help.list:
		return "School help differs from the installed TLK body"
	if not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	if step == 7:
		_data.merge({"generalBytes":help.inputBytes, "generalVertices":help.vertices})
		return _click(session, dialog, School.TAGS[_data.chosen], FIRST + _data.chosen)
	if step == 8:
		_data.merge({"helpTitle":refs[0], "helpDescription":refs[1], "text":help.text, "helpList":help.list,
				"inputBytes":help.inputBytes, "vertices":help.vertices, "checks":panel.checks, "button":controls[FIRST+index].button})
		if not _accept: return _click(session, dialog, "recommendbutton", 2)
		# Original 9c8c60 computes all ten spell slots before assigning the school.
		var slots := Snapshot.school_slot_reset(creator.rules)
		if not slots.ready or slots.school != draft.school or slots.counts.size() != 10:
			return "Missing active Wizard slot cache before School OK"
		_slot_counts = slots.counts.duplicate()
		return _click(session, dialog, "okbutton", 0)
	_data.recommendedHelp = true
	retired_view = dialog.view
	return _click(session, dialog, "cancelbutton", 1)

func _spells(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.spells
	var rules = creator.rules
	var draft: Dictionary = rules.draft
	var source = creator.source_spells
	if preparing(creator): return ""
	if front.owns(_ticket) or front.child != "package-spells" or front.alloy_dialog() != dialog \
			or dialog is Control or "frame" in dialog or "assets" in dialog or "rows" in dialog or front.spells_art != null \
			or dialog.scope != front.ticket or not dialog.wanted or not dialog.modal_lease.active \
			or creator.source_post.stage != 3 or creator.spells_request != _requests[3]+1 \
			or not source.current(rules, creator.ui.text, creator.summary_identity()) or source.receipt.completed \
			or not source.receipt.events.is_empty() or rules.creation_spell_selection != source.receipt \
			or not draft.get("sourceSpellSlots", false) or rules.creation_spell_slots != _slot_counts \
			or not draft.get("sourceSpellChoices", false) or not draft.memorized.is_empty() or draft.known.size() != 10 \
			or draft.school != _data.chosen or not source.state.source.pickSchool or source.state.source.school != draft.school:
		return "School OK did not transfer its specialization and original slot cache to the Wizard book"
	for level in 10:
		if draft.known[level] != source.state.known[level]: return "Changed Wizard book before Spells Cancel"
	if not dialog.is_visible_in_tree(): return ""
	var stats: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = stats.get("preBrowser")
	var current: Dictionary = creator.spell_source_model(creator.summary_identity())
	if not panel is Dictionary or panel.role != 28 or panel.model.to_lower() != "pnl_chr_genm" or panel.view != dialog.view \
			or panel.view <= _data.view or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.pending \
			or not panel.spells is Dictionary or panel.school != null or stats.preNotice != null or stats.preBrowserRetired != _data.view \
			or front.school.view > 0 or front.school.visible or front.school.modal_lease.active or not _stale(_data.view) \
			or stats.mainGate or stats.inModule or not dialog.available() or not dialog.modal_lease.admits() or dialog.busy \
			or not current.ready or current != dialog.model or panel.spells.level != current.level or (int(panel.enabled) & 2) == 0:
		return "CG_SPELLS did not replace School under the current draft"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	if not controls.has_all([1,7,9]) or controls[1].button <= 0: return "Missing Wizard Spells controls"
	if not controls[1].visible or not controls[1].drawn: return ""
	for kind in ["available", "known"]:
		var issue := Feats.check_list(dialog, panel.spells[kind], kind, controls[7 if kind == "available" else 9], true)
		if not issue.is_empty(): return issue
	_ticket = front.ticket.duplicate()
	retired_view = dialog.view
	_data.spells = {"role":panel.role, "view":dialog.view, "scene":panel.scene, "camera":panel.camera,
			"panel":panel.panel, "issued":panel.issued, "presents":panel.presents, "slots":_slot_counts.size()}
	return _book_action(session, dialog)

func _book_action(session, dialog) -> String:
	return _click(session, dialog, "cancelbutton", 1)

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var rules = creator.rules
	var source = creator.source_spells
	if _data.picks.size() != 10 or _data.views.size() != 3 or front.main.view <= retired_view or retired_view <= 0 \
			or not _stale(retired_view) or front.owns(_ticket) or creator.source_post.stage != 0 or creator.phase != "editing" \
			or front.flow.completed.packages or front.flow.enabled.customize or front.flow.enabled.play \
			or (int(panel.enabled) & (1 << 8)) != 0 or (int(panel.enabled) & (1 << 5)) == 0:
		return "Wizard cancellation did not return to CG_MAIN with the correct package gate"
	for child in [front.school, front.spells]:
		if child.view > 0 or child.visible or child.presented or child.modal_lease.active:
			return "Wizard cancellation retained a child view"
	var expected := _reset.duplicate(true)
	if _accept:
		expected.school = _data.chosen
		if not _data.has("spells") or retired_view != _data.spells.view or creator.spells_request != _requests[3]+2 \
				or front.spells_applying or source.owner != null or not source.receipt.is_empty() or source.state.ready \
				or not rules.creation_spell_selection.is_empty() or not rules.creation_spell_slots.is_empty() \
				or rules.creation_spell_text != null or not _stale(_data.view):
			return "Wizard Spells cancellation retained a spell owner, choice or slot"
		_data.spells.merge({"requests":creator.spells_request - _requests[3], "cancelled":true, "stale":true})
		_data.merge({"accepted":true, "unchanged":true})
	else:
		if retired_view != _data.view or creator.spells_request != _requests[3]:
			return "School Cancel touched an unexpected view or spell request"
		_data.merge({"cancelled":true, "restored":true})
	if rules.draft != expected or rules.skill_balance() != receipt.skills.points:
		return "Wizard cancellation did not reset only the expected draft choices"
	_data.merge({"returnedView":front.main.view, "stale":true, "legacyIdle":true})
	receipt.finalView = front.main.view
	return ""

func retired(creator) -> String:
	if not _data.get("accepted", false) or creator.source_post.stage != 0 or creator.source_spells.owner != null \
			or not _stale(retired_view) or not _stale(_data.view):
		return "Whole-draft Cancel retained a Wizard choice"
	_data.retired = true
	return ""
