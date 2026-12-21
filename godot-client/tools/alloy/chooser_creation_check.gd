extends RefCounted
## Isolated PRE_PLAYMOD trial. Change only a disposable draft through Spells,
## then cancel the draft. Never submit, export or change an installed character.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
var _ticket := []
var _source := {}
var _generation := -1
var _cancelled := false
var _scrolls := 0
var _initial_draft := {}
var _ticket_gender := []
var _parent_view := -1
var _child_view := -1
var _radio_changed := false
var _final_panel := -1
var _race_probe
var _subrace_probe
var _portrait_probe
var _class_probe
var _alignment_probe
var _attributes_probe
var _packages_probe
var _skills_probe
var _feats_probe
var _spells_probe
var _package_retry
var _appearance_probe
var _information_probe

func begin(session, lobby, chooser, proof: Dictionary) -> String:
	var creator = session.gameplay_ui.creator
	if creator.phase != "closed" or creator.view != null or not session.pending_creator.is_empty() \
			or not lobby.state.get("canCreate", false) or not session.creation_entry_current(proof.connection):
		return "New Character is unavailable for the current selection"
	_ticket = lobby.native_preview.accepted.duplicate()
	_source = lobby.selected_local_row().nativeFile.duplicate()
	proof.creation = {"draft":creator.draft_scope + 1, "picks":[0]}
	if not session.probe_browser_click(chooser, "newcharbutton", 0):
		return "CX New Character did not own the click"
	if chooser.visible or creator.phase == "closed" or creator.draft_scope != proof.creation.draft:
		return "New Character did not start exactly one draft"
	return ""

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _return_to_chooser(session, lobby, chooser, creator, proof: Dictionary) -> String:
	var receipt: Dictionary = proof.creation
	var front = creator.source_frontend
	if creator.phase != "closed" or creator.draft_scope <= receipt.draft or not creator.source_entered.is_empty() \
			or front.wanted or front.main.visible:
		return "Cancel retained the creation draft"
	if lobby.state.get("creating", true) or not lobby.can_select() or not chooser.is_visible_in_tree(): return ""
	if not chooser.is_current() or chooser.view <= receipt.finalView or not chooser.automatic_selection.is_empty() \
			or not chooser.show_pregenerated or chooser.row_keys.find(_ticket[1]) != proof.index \
			or front.main.view > 0 or front.main.presented:
		return "Cancel did not restore the original character selection"
	var reader = lobby.native_preview
	if not reader.error.is_empty() or reader.wanted != _ticket: return "Cancel changed the preview request"
	if reader.accepted.is_empty(): return ""
	if reader.accepted != _ticket or reader.value.is_empty(): return "Cancel changed the installed BIC preview"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.view != chooser.view or panel.role != 13 or panel.issued <= 0 \
			or state.preBrowserRetired != receipt.finalView or not _stale(receipt.finalView) \
			or panel.creation != null or panel.gender != null or panel.race != null:
		return "CG_MAIN was not retired on return to PRE_PLAYMOD"
	var native: Dictionary = panel.chooser
	if native.page != 0 or native.selected != proof.index or native.rows.size() != proof.count:
		return "Restored PRE_PLAYMOD selected a different row"
	# A new chooser need not retain the retired list's scroll position.
	var row: Rect2 = chooser.slot_bounds(proof.slot)
	if not row.has_area() or row.size.y < minf(10.0, native.step):
		var box: Rect2 = chooser.slot_bounds(28)
		if not box.has_area() or _scrolls >= proof.count: return "Restored chooser lost the selected row"
		var wheel := MOUSE_BUTTON_WHEEL_UP if proof.index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]: Pointer._button(session.root, box.get_center(), down, wheel)
		_scrolls += 1
		return ""
	var selected: Dictionary = native.rows[proof.index]
	if selected.clip != "checkedup" or selected.button <= 0 or chooser.pick(row.get_center()) != proof.slot:
		return "Restored chooser lost the selected native hit"
	if selected.nameVertices <= 0 or selected.captionVertices <= 0 or selected.recipe < 0: return ""
	var work = chooser.projection_work
	var scope := [lobby.connection, chooser.data_epoch, _ticket[1], chooser.interaction_epoch, _ticket]
	if work.wanted.size() != 3 or work.wanted[0] != scope or work.wanted[1] != chooser.text_owner.revision \
			or work.task >= 0 or not work.pending.is_empty() or not chooser.record_projection.get("ready", false) \
			or not native.record is Dictionary or native.record.page != 0 or native.record.details.vertices <= 0: return ""
	if _package_retry != null:
		var failure: String = _package_retry.retired(creator)
		if not failure.is_empty(): return failure
	receipt.merge({"returnedView":chooser.view, "stale":true, "restored":true, "unchanged":true})
	return ""

func _release_outside(window: Window, main, box: Rect2) -> String:
	# Release over a passive hit only, never over Play or a draft control.
	var area := window.get_visible_rect().grow(-4.0)
	for point: Vector2 in [area.position, area.end, Vector2(area.end.x, area.position.y), Vector2(area.position.x, area.end.y)]:
		if box.has_point(point) or main.pick(point) not in [-1, 11, 12, 13, 65]: continue
		var event := InputEventMouseMotion.new()
		event.position = point
		event.global_position = point
		event.relative = point - box.get_center()
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
		window.push_input(event, true)
		Pointer._button(window, point, false)
		if main._held != -1 or main._pressed != -1 or not main.visible:
			return "Releasing outside Cancel retained a press or closed the draft"
		return ""
	return "No passive release point outside Cancel"

func _open_gender(session, front, receipt: Dictionary) -> String:
	var gender = front.gender
	if gender is Control or "assets" in gender or "frame" in gender or "help_body" in gender \
			or gender.visible or front.flow.completed.portrait or front.flow.completed.gender:
		return "Unexpected Gender owner or draft progress"
	_parent_view = front.main.view
	var serial: int = front.serial
	if not session.probe_browser_click(front.main, "genderbutton", 10):
		return "CX Gender did not own the main button"
	if front.serial <= serial or front.child != "genderbutton" or not front.owns(front.ticket) \
			or not gender.visible or front.main.visible or front.ticket == _ticket_gender:
		return "Gender did not acquire a new child ticket"
	_ticket_gender = front.ticket.duplicate()
	_radio_changed = false
	receipt.gender.picks.append(10)
	return ""

func _poll_gender(session, creator, front, evidence: Dictionary) -> String:
	var gender = front.gender
	if front.child != "genderbutton" or not front.owns(_ticket_gender) or gender.scope != _ticket_gender \
			or not gender.visible or front.main.visible or creator.rules.draft != _initial_draft:
		return "Gender changed the draft or lost its child ticket before OK"
	if not gender.is_visible_in_tree(): return ""
	if front.surface.visible or not gender.modal_lease.active or not gender.modal_lease.admits():
		return "CG_SEX did not own the active modal"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 16 or panel.view != gender.view or gender.view <= _parent_view \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or panel.creation != null or state.preNotice != null or state.preBrowserRetired != _parent_view \
			or front.main.view > 0 or front.main.presented or state.inModule or state.mainGate:
		return "CG_SEX did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0 or not panel.gender is Dictionary: return ""
	var selected: int = evidence.chosen if _radio_changed else evidence.original
	var title: int = 445 + selected if _radio_changed else 203
	var description: int = 199 + selected if _radio_changed else 447
	if gender.state.selected != selected or gender.state.help_title != title or gender.state.help_description != description:
		return "Gender selection or help did not match the current choice"
	if panel.checks != (1 << selected): return ""
	if panel.controls.size() < 7: return "Missing CG_SEX controls"
	for slot in 7:
		var control: Dictionary = panel.controls[slot]
		if control.slot != slot or control.text <= 0: return "Missing CG_SEX caption"
		if not control.visible or not control.drawn: return ""
		if slot >= 4: continue
		var model := "ctl_btn_pre_178" if slot < 2 else "ctl_btn_pre_176"
		if control.button <= 0 or control.parent != panel.panel or control.model.to_lower() != model:
			return "Wrong CG_SEX button attachment"
	if panel.controls[selected].clip != "checkedup" or panel.controls[1 - selected].clip not in ["uncheckedup", "hilite"]:
		return "Gender radio state disagrees with CX"
	var help: Dictionary = panel.gender
	if help.model.to_lower() != "ctl_cg_help" or help.scene <= 0 or help.camera <= 0 \
			or help.list != panel.controls[6].button or help.text != panel.controls[6].text \
			or panel.controls[5].parent != help.list or not help.rail is Dictionary or help.rail.bar <= 0:
		return "Missing native Gender help or scrollbar"
	var body: String = front.main.text_owner.raw({"strRef":description})
	var encoded := Encoding.encode(body, 0, true, true)
	if body.is_empty() or not encoded.ready or help.inputBytes != encoded.bytes.size():
		return "Gender help does not match the installed TLK input"
	if not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	if not _radio_changed:
		if not _stale(_parent_view): return "Retired CG_MAIN accepted input under Gender"
		if not evidence.visits.is_empty(): evidence.reopened = true
		_child_view = gender.view
		var tag := "malebutton" if evidence.chosen == 0 else "femalebutton"
		if not session.probe_browser_click(gender, tag, evidence.chosen): return "Missing Gender radio hit"
		evidence.picks.append(evidence.chosen)
		_radio_changed = true
		return ""
	if gender.view != _child_view: return "Radio click replaced its Gender owner"
	var cancel: bool = evidence.visits.is_empty()
	var dismissal_slot := 3 if cancel else 2
	var visit := {"view":_child_view, "role":panel.role, "model":panel.model.to_lower(),
			"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "presents":panel.presents,
			"issued":panel.issued, "selected":selected, "checks":panel.checks, "helpTitle":title,
			"helpDescription":description, "helpScene":help.scene, "helpCamera":help.camera,
			"list":help.list, "text":help.text, "vertices":help.vertices, "inputBytes":help.inputBytes}
	if not session.probe_browser_click(gender, "cancelbutton" if cancel else "okbutton", dismissal_slot):
		return "Missing Gender dismissal hit"
	if not front.child.is_empty() or front.owns(_ticket_gender) or not front.main.visible or gender.visible:
		return "Gender did not return directly to CG_MAIN"
	evidence.picks.append(dismissal_slot)
	evidence.visits.append(visit)
	return ""

func _after_gender(session, creator, front, receipt: Dictionary, panel: Dictionary) -> String:
	var evidence: Dictionary = receipt.gender
	var visit: Dictionary = evidence.visits.back()
	if front.main.view <= _child_view or front.gender.view > 0 or front.gender.presented \
			or front.gender.visible or front.gender.modal_lease.active or not _stale(_child_view):
		return "CG_SEX did not retire on return to CG_MAIN"
	visit.returnedView = front.main.view
	if evidence.visits.size() == 1:
		if creator.rules.draft != _initial_draft or front.current_gender != evidence.original:
			return "Gender Cancel mutated the disposable draft"
		evidence.cancelled = true
		return _open_gender(session, front, receipt)
	var expected := _initial_draft.duplicate(true)
	expected.gender = evidence.chosen
	if creator.rules.draft != expected or front.current_gender != evidence.chosen \
			or not front.flow.completed.gender or not front.flow.enabled.race or (int(panel.enabled) & (1 << 7)) == 0:
		return "Gender OK did not commit only the new draft choice and enable Race"
	evidence.merge({"accepted":true, "stale":true, "legacyIdle":true})
	receipt.genderView = front.main.view
	_race_probe = preload("res://tools/alloy/chooser_race_check.gd").new()
	return _race_probe.begin(session, creator, receipt)

func poll(session, lobby, chooser, proof: Dictionary) -> String:
	var creator = session.gameplay_ui.creator
	var receipt: Dictionary = proof.creation
	var ack: Variant = lobby.state.get("selectionAck")
	if is_instance_valid(session.world) or creator.view != null or not ack is Dictionary \
			or ack.connection != proof.connection or ack.key != _ticket[1] or ack.requestId != proof.requestId \
			or lobby.native_serial != proof.requestId or not lobby.native_selection.is_empty() \
			or lobby.selected_local_row().get("nativeFile") != _source or not lobby.delete_lease.is_empty():
		return "New Character changed the pregame admission or existing local file"
	if _cancelled: return _return_to_chooser(session, lobby, chooser, creator, proof)
	if _spells_probe == null and _feats_probe != null and _feats_probe.accepted(creator):
		_spells_probe = preload("res://tools/alloy/chooser_spells_check.gd").new()
		var issue: String = _spells_probe.begin(creator, receipt, _feats_probe.spell_request)
		if not issue.is_empty(): return issue
	var preparing := false
	if _package_retry != null:
		preparing = _package_retry.preparing(creator)
	elif _spells_probe != null:
		preparing = _spells_probe.preparing(creator)
	elif _feats_probe != null:
		preparing = _feats_probe.preparing(creator)
	elif _skills_probe != null:
		preparing = _skills_probe.preparing(creator)
	elif creator.phase == "package-preparing" and _packages_probe != null:
		preparing = _packages_probe.preparing(creator)
	if creator.connection != proof.connection or creator.draft_scope != receipt.draft or chooser.visible \
			or (creator.phase not in ["loading", "editing"] and not preparing) or creator.build_task >= 0:
		return "Unexpected creation draft transition before Cancel"
	if not lobby.state.get("creating", false) or (creator.phase != "editing" and not preparing): return ""
	var front = creator.source_frontend
	if not is_instance_valid(front) or not front.wanted: return ""
	if receipt.has("view") and front.generation != _generation: return "Creation draft generation changed"
	if not front.child.is_empty():
		if _information_probe != null: return _information_probe.poll(session, creator)
		if _appearance_probe != null: return _appearance_probe.poll(session, creator)
		if _package_retry != null: return _package_retry.poll(session, creator)
		if front.child == "package-feats" and _feats_probe == null:
			if _skills_probe == null or not _skills_probe.accepted(creator): return "Unexpected transfer to Feats"
			_feats_probe = preload("res://tools/alloy/chooser_feats_check.gd").new()
			return _feats_probe.begin(creator, receipt)
		if _spells_probe != null: return _spells_probe.poll(session, creator)
		if _feats_probe != null: return _feats_probe.poll(session, creator)
		if _skills_probe != null: return _skills_probe.poll(session, creator)
		if _packages_probe != null: return _packages_probe.poll(session, creator)
		if _attributes_probe != null: return _attributes_probe.poll(session, creator)
		if _alignment_probe != null: return _alignment_probe.poll(session, creator)
		if _class_probe != null: return _class_probe.poll(session, creator)
		if _portrait_probe != null: return _portrait_probe.poll(session, creator)
		if _subrace_probe != null: return _subrace_probe.poll(session, creator, receipt)
		if _race_probe != null: return _race_probe.poll(session, creator)
		if _ticket_gender.is_empty(): return "Unexpected child before Gender"
		return _poll_gender(session, creator, front, receipt.gender)
	if not front.main.is_visible_in_tree(): return ""
	if front.surface.visible or front.gender.visible or front.gender.modal_lease.active:
		return "A child covered CG_MAIN before the next draft action"
	if _information_probe != null: _child_view = _information_probe.retired_view
	elif _appearance_probe != null: _child_view = _appearance_probe.retired_view
	elif _package_retry != null: _child_view = _package_retry.retired_view
	elif _spells_probe != null: _child_view = _spells_probe.retired_view
	elif _feats_probe != null: _child_view = _feats_probe.retired_view
	elif _skills_probe != null: _child_view = _skills_probe.retired_view
	elif _packages_probe != null: _child_view = _packages_probe.retired_view
	elif _attributes_probe != null: _child_view = _attributes_probe.retired_view
	elif _alignment_probe != null: _child_view = _alignment_probe.retired_view
	elif _class_probe != null: _child_view = _class_probe.retired_view
	elif _portrait_probe != null: _child_view = _portrait_probe.retired_view
	elif _subrace_probe != null: _child_view = _subrace_probe.retired_view
	elif _race_probe != null: _child_view = _race_probe.retired_view
	var main = front.main
	if main is Control or main.summary_view != null or not front.child.is_empty() or creator.source_fallback \
			or creator.source_entered != creator.summary_identity() or front.scope != creator.source_entered \
			or main.scope != front.scope or main.summary_index != 0:
		return "CG_MAIN did not own the active creation draft"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 15 or panel.view != main.view or main.view <= proof.confirm.view \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.creation is Dictionary or panel.gender != null or panel.race != null or panel.portrait != null \
			or panel.classChoice != null or panel.alignment != null or panel.attributes != null or panel.packageChoice != null \
			or panel.skills != null or panel.feats != null or panel.spells != null or panel.domains != null or panel.school != null or panel.associate != null or state.preNotice != null \
			or state.preBrowserRetired != (_child_view if _child_view > 0 else proof.view) \
			or chooser.view > 0 or chooser.presented or state.inModule or state.mainGate:
		receipt.ownership = {"main":main.view, "presented":main.presented, "current":main.is_current(),
			"retired":state.preBrowserRetired, "notice":state.preNotice != null, "module":state.inModule,
			"gate":state.mainGate, "chooser":chooser.view, "chooserPresented":chooser.presented}
		if panel is Dictionary:
			for field in ["role", "view", "model", "scene", "camera", "panel", "issued", "presents"]:
				receipt.ownership[field] = panel.get(field)
		return "CG_MAIN did not replace the retired chooser"
	if panel.issued <= 0 or panel.presents <= 0 or not panel.creation.record is Dictionary: return ""
	# The loading owner can already have presented before the first editing placement.
	if int(panel.enabled) != main._enabled: return ""
	var record: Dictionary = panel.creation.record
	if record.page != 0 or record.panel <= 0 or record.body <= 0 or record.title <= 0 or record.parent != panel.panel \
			or record.icons.size() != 6 or record.fields.size() != 25 or record.tabs.size() != 4:
		return "CG_MAIN did not attach its creation summary"
	var complete := _information_probe != null and receipt.has("informationOK")
	if (int(panel.enabled) & (1 << 2)) == 0 or ((int(panel.enabled) & (1 << 4)) != 0) != complete:
		return "Unexpected Play eligibility in the current draft"
	var cancel: Dictionary = panel.controls[2]
	var play: Dictionary = panel.controls[4]
	for control in [cancel, play]:
		if control.button <= 0 or control.model.to_lower() != "ctl_btn_pre_118" or control.parent != panel.panel:
			return "Missing CG_MAIN Cancel or Play control"
		if not control.drawn or not control.visible: return ""
	if cancel.slot != 2 or play.slot != 4 or (play.clip == "disabled") == complete: return "Unexpected CG_MAIN control state"
	var box: Rect2 = main.slot_bounds(2)
	if not box.has_area() or main.pick(box.get_center()) != 2: return "Missing native Cancel hit"
	if not receipt.has("view"):
		if not _stale(proof.view): return "Retired chooser accepted input during creation"
		_generation = front.generation
		receipt.merge({"view":main.view, "role":panel.role, "model":panel.model.to_lower(), "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "presents":panel.presents, "issued":panel.issued,
				"legacyIdle":true, "staleChooser":true, "playDisabled":true,
				"record":{"panel":record.panel, "body":record.body, "title":record.title,
					"icons":record.icons.size(), "fields":record.fields.size()}})
		_initial_draft = creator.rules.draft.duplicate(true)
		var original: int = _initial_draft.gender
		if original not in [0, 1] or front.current_gender != original or (int(panel.enabled) & (1 << 10)) == 0:
			return "Missing initial draft gender"
		receipt.gender = {"original":original, "chosen":1 - original, "picks":[], "visits":[]}
		return _open_gender(session, front, receipt)
	if _race_probe == null:
		if receipt.gender.visits.is_empty(): return "CG_SEX closed without a dismissal click"
		return _after_gender(session, creator, front, receipt, panel)
	if not receipt.has("choiceView"):
		if _subrace_probe == null:
			var returned: String = _race_probe.after_race(session, creator, receipt, panel)
			if not returned.is_empty() or not receipt.has("finalView"): return returned
			receipt.raceView = receipt.finalView
			# The isolated chooser dismisses Delete by Escape on the first
			# connection and by Cancel only on its second admission.
			if proof.confirm.dismiss == "cancel":
				receipt.erase("finalView")
				_subrace_probe = preload("res://tools/alloy/chooser_subrace_check.gd").new()
				return _subrace_probe.begin(session, creator, receipt)
		else:
			var result: String = _subrace_probe.finish(creator, receipt, panel)
			if not result.is_empty(): return result
		receipt.choiceView = receipt.finalView
		receipt.erase("finalView")
		_portrait_probe = preload("res://tools/alloy/chooser_portrait_check.gd").new()
		return _portrait_probe.begin(session, creator, receipt)
	if not receipt.has("portraitView"):
		var returned: String = _portrait_probe.finish(session, creator, receipt, panel)
		if not returned.is_empty() or not receipt.has("finalView"): return returned
		receipt.portraitView = receipt.finalView
		receipt.erase("finalView")
		_class_probe = preload("res://tools/alloy/chooser_class_check.gd").new()
		return _class_probe.begin(session, creator, receipt)
	if not receipt.has("classView"):
		var returned: String = _class_probe.finish(session, creator, receipt, panel)
		if not returned.is_empty() or not receipt.has("finalView"): return returned
		receipt.classView = receipt.finalView
		receipt.erase("finalView")
		_alignment_probe = preload("res://tools/alloy/chooser_alignment_check.gd").new()
		return _alignment_probe.begin(session, creator, receipt)
	if not receipt.has("alignmentView"):
		var returned: String = _alignment_probe.finish(session, creator, receipt, panel)
		if not returned.is_empty() or not receipt.has("finalView"): return returned
		receipt.alignmentView = receipt.finalView
		receipt.erase("finalView")
		_attributes_probe = preload("res://tools/alloy/chooser_attributes_check.gd").new()
		return _attributes_probe.begin(session, creator, receipt)
	if not receipt.has("attributesView"):
		var returned: String = _attributes_probe.finish(session, creator, receipt, panel)
		if not returned.is_empty() or not receipt.has("finalView"): return returned
		receipt.attributesView = receipt.finalView
		receipt.erase("finalView")
		_packages_probe = preload("res://tools/alloy/chooser_packages_check.gd").new()
		return _packages_probe.begin(session, creator, receipt)
	if not receipt.has("packagesView"):
		var returned: String = _packages_probe.finish(session, creator, receipt, panel)
		if not returned.is_empty() or not receipt.has("finalView"): return returned
		receipt.packagesView = receipt.finalView
		receipt.erase("finalView")
		_skills_probe = preload("res://tools/alloy/chooser_skills_check.gd").new()
		return _skills_probe.begin(session, creator, receipt)
	if not receipt.has("finalView"):
		if _information_probe != null:
			var result: String = _information_probe.finish(creator, receipt, panel)
			if not result.is_empty(): return result
			if not receipt.has("informationOK"):
				_information_probe = _information_probe.get_script().new()
				return _information_probe.begin(session, creator, receipt)
		elif _appearance_probe != null:
			var result: String = _appearance_probe.finish(creator, receipt, panel)
			if not result.is_empty(): return result
			if OS.get_environment("NWNANALOG_ALLOY_INFORMATION_CHECK") == "1":
				_information_probe = preload("res://tools/alloy/chooser_information_check.gd").new()
				return _information_probe.begin(session, creator, receipt)
		elif _package_retry != null:
			var result: String = _package_retry.finish(creator, receipt, panel)
			if not result.is_empty(): return result
			if (receipt.has("domains") and not receipt.has("domainsOK")) \
					or (receipt.has("school") and not receipt.has("schoolOK")) \
					or (receipt.has("associate") and not receipt.has("associateOK")):
				receipt.erase("finalView")
				_package_retry = _package_retry.get_script().new()
				return _package_retry.begin(session, creator, receipt)
		else:
			if _feats_probe != null:
				if _spells_probe == null: return "Feats OK skipped the Spells trial"
				var failure: String = _spells_probe.finish(creator, panel)
				if not failure.is_empty(): return failure
				failure = _feats_probe.finish(creator, panel, receipt.spells.view)
				if not failure.is_empty(): return failure
			var returned: String = _skills_probe.finish(creator, receipt, panel)
			if not returned.is_empty() or not receipt.has("finalView"): return returned
			receipt.erase("finalView")
			if _spells_probe != null:
				_package_retry = preload("res://tools/alloy/chooser_spells_accept_check.gd").new()
			elif receipt.classChoice.id == 3:
				_package_retry = preload("res://tools/alloy/chooser_associate_check.gd").new()
			elif receipt.classChoice.id == 10 and OS.get_environment("NWNANALOG_ALLOY_CREATION_FAMILIAR_CHECK") in ["1","cancel"]:
				_package_retry = preload("res://tools/alloy/chooser_familiar_check.gd").new()
			elif receipt.classChoice.id == 10:
				_package_retry = preload("res://tools/alloy/chooser_school_check.gd").new()
			else:
				_package_retry = preload("res://tools/alloy/chooser_domains_check.gd").new()
			return _package_retry.begin(session, creator, receipt)
		if _appearance_probe == null and receipt.has("associateOK") and OS.get_environment("NWNANALOG_ALLOY_APPEARANCE_CHECK") == "1":
			_appearance_probe = preload("res://tools/alloy/chooser_appearance_check.gd").new()
			return _appearance_probe.begin(session, creator, receipt)
		_final_panel = int(panel.panel)
		Pointer._button(session.root, box.get_center(), true)
		receipt.picks.append(2)
		return ""
	if main.view != receipt.finalView or panel.panel != _final_panel:
		return "Cancel press changed creation ownership"
	if not receipt.get("outside", false):
		if main._held != 2 or main._pressed != 2:
			receipt.capture = [main._held, main._pressed, main.presented, main._blocked(), main._covered(), main.record.revision]
			return "Cancel did not capture the real press"
		if cancel.clip != "down": return ""
		var issue := _release_outside(session.root, main, box)
		if issue.is_empty(): receipt.outside = true
		return issue
	if main._held >= 0 or main._pressed >= 0 or cancel.clip == "down": return ""
	if not session.probe_browser_click(main, "cancelbutton", 2): return "CX Cancel did not own the click"
	receipt.picks.append(2)
	_cancelled = true
	return ""
