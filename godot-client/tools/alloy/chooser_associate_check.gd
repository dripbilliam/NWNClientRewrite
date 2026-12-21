extends "res://tools/alloy/chooser_spells_accept_check.gd"
## First visit, opt-in Druid draft only. The name editor writes through on
## each edit. Only OK commits the selected physical hen_companion row.
const Choices = preload("res://systems/native_data/creation_associate_state.gd")
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
enum Step { INITIAL, SELECTED, SKILLS, STATS, HOVER, HELP, CLOSED, GENERATED, FOCUS, EDITED }
var _step := Step.INITIAL
var _reset := {}
var _entered := {}
var _accept := false
var _initial_serial := -1
var _initial_id := -1
var _name_revision := -1
var _popup_scope := []
var _pixel := Vector2i.ZERO
var _replacement := ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	_accept = receipt.has("associate")
	if _accept and (not receipt.associate.cancelled or not receipt.associate.restored or not receipt.associate.stale):
		return "Companion OK requires a verified cancellation"
	_interim = receipt.associate.returnedView if _accept else receipt.skills.returnedView
	var route := Post.creation_source(creator.rules)
	if OS.get_environment("NWNANALOG_ALLOY_CREATION_CLASS") != "3" or receipt.has("subraceOK") \
			or not receipt.skills.cancelled or not receipt.skills.restored or front.main.view != _interim \
			or not front.flow.enabled.packages or front.flow.completed.packages or front.flow.enabled.customize \
			or draft.classId != 3 or draft.packageId != receipt.packages.id or creator.source_post.stage != 0 \
			or route.get("MinAssociateLevel") != 1 or route.get("Arcane") != 0 or route.get("PickDomains") != 0 \
			or route.get("PickSchool") != 0 or route.get("SpellbookRestricted") != 0 \
			or not draft.known.is_empty() or not draft.skills.is_empty() or not draft.feats.is_empty():
		return "Companion trial requires a fresh Druid package with a direct transfer from Feats"
	_reset = draft.duplicate(true)
	return _begin_retry(session, creator, receipt, "associateOK" if _accept else "associate")

func _preview_ready(creator, dialog) -> bool:
	var capture: Dictionary = creator.associate_preview
	var work = creator.associate_work
	if dialog.summary_identity != dialog.list_identity() or not creator.associate_request_current(capture) \
			or capture.ticket != _ticket or capture.value.selection != dialog.preview_serial \
			or capture.value.physicalId != dialog.state.selected_id() or capture.value.type != 2027 \
			or capture.value.resource != dialog.state.preview().resource \
			or creator.associate_templates.get(capture.value.resource, {}).get("type") != "UTC ":
		return false
	return work.task < 0 and work.pending.is_empty() and work.wanted.size() == 3 \
			and work.wanted[0] == _ticket + [dialog.preview_serial, int(creator.ui.text.revision)] \
			and work.result.get("record", {}).get("ready", false) and work.result.get("dependencies", []).is_empty()

func _tab(session, dialog, slot: int) -> String:
	var box: Rect2 = dialog.slot_bounds(slot)
	if not box.has_area() or dialog.pick(box.get_center()) != slot: return "Missing companion record tab"
	for down in [true,false]: Pointer._button(session.root, box.get_center(), down)
	if dialog.record_index != slot - 16: return "Companion record tab did not change"
	_data.tabs.append(slot)
	return ""

func _help(session, dialog, stats: Dictionary) -> String:
	var popup = dialog.popup
	if not dialog.modal_active or dialog.popup_identity != _popup_scope or popup.scope != _popup_scope \
			or not popup.wanted or not popup.modal_lease.admits() or dialog.available() or dialog.view != _data.view:
		return "Companion help lost its exclusive modal owner"
	if not popup.is_visible_in_tree(): return ""
	var panel: Variant = stats.preNotice
	if not panel is Dictionary or panel.view != popup.view or panel.view <= dialog.view or panel.role != 32 \
			or panel.model.to_lower() != "pnl_util_ok" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.okScroll is Dictionary or not stats.preBrowser is Dictionary or stats.preBrowser.role != 31 \
			or stats.preBrowser.view != dialog.view or dialog.presented or stats.mainGate or stats.inModule:
		return "Companion help did not cover its owner"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", dialog.view, _pixel.x, _pixel.y)
	if not hit is int or hit != -1: return "Covered companion row still admitted native input"
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	var help: Dictionary = panel.okScroll
	var entry: Dictionary = dialog.state.entries[_data.index]
	var encoded := Encoding.encode(dialog.data_text.raw({"strRef":int(entry.description) & 0xffffffff}), 0, true, true)
	if not controls.has_all([0,6]) or not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or help.list != controls[6].button or help.model.to_lower() != "ctl_util_okscrol" or help.list <= 0 \
			or help.text != controls[6].text or help.text <= 0 or help.scene <= 0 or help.camera <= 0 \
			or not help.rail is Dictionary or help.rail.bar <= 0 or entry.id != _data.id:
		return "Companion help differs from the current hen_companion row"
	if not controls[0].drawn or not controls[6].drawn or not help.clipped or help.vertices <= 0: return ""
	_data.help = {"role":panel.role, "view":popup.view, "model":panel.model.to_lower(), "scene":panel.scene,
			"camera":panel.camera, "panel":panel.panel, "issued":panel.issued, "presents":panel.presents,
			"text":help.text, "inputBytes":help.inputBytes, "vertices":help.vertices, "covered":true}
	_step = Step.CLOSED
	return _click(session, popup, "okbutton", 0)

func poll(session, creator) -> String:
	if _data.picks.size() < 7: return super.poll(session, creator)
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	var dialog = front.associate
	if creator.phase != "editing" or creator.source_post.stage != 4 or front.child != "package-associate" \
			or not front.owns(front.ticket) or front.scope != creator.summary_identity() or dialog.scope != front.ticket \
			or not dialog.wanted or not dialog.modal_lease.active or front.main.visible or front.surface.visible \
			or front.feats.visible or front.feats.modal_lease.active or front.associate_art != null \
			or dialog is Control or "frame" in dialog or "assets" in dialog or "name_edit" in dialog \
			or "summary_view" in dialog or "data_art" in dialog or "content" in dialog or "list" in dialog:
		return "Missing exclusive native companion owner"
	if draft.classId != 3 or draft.packageId != _data.packageId or draft.skills != _skills or _feats.is_empty() \
			or draft.feats != _feats or creator.package_request != _requests[0]+1 or creator.skills_request != _requests[1]+1 \
			or creator.feats_request != _requests[2]+1 or creator.spells_request != _requests[3]:
		return "Companion chooser lost the accepted Druid package"
	var stats: Dictionary = session._alloy_renderer.stats()
	if _step == Step.HELP: return _help(session, dialog, stats)
	if not dialog.is_visible_in_tree() or not dialog.state.ready or dialog.generating: return ""
	var panel: Variant = stats.get("preBrowser")
	if not panel is Dictionary or panel.view != dialog.view or panel.view <= _data.views[2] or panel.role != 31 \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.associate is Dictionary or panel.feats != null or stats.preNotice != null or dialog.modal_active \
			or stats.preBrowserRetired != _data.views[2] or stats.mainGate or stats.inModule \
			or not dialog.available() or not dialog.modal_lease.admits():
		return "CG_FAMILIAR did not replace Feats or restore its presentation"
	if panel.presents <= 0 or panel.issued <= 0 or not panel.associate.record is Dictionary: return ""
	var native: Dictionary = panel.associate
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	if not controls.has_all([0,1,2,3,4,5,7]) or controls[3].model.to_lower() != "ctl_cg_edit_fam" \
			or controls[3].button <= 0 or controls[3].text <= 0 or controls[7].button != native.list \
			or native.model.to_lower() != "ctl_cg_fam" or native.list <= 0 or native.scene <= 0 or native.camera <= 0 \
			or not native.rail is Dictionary or native.rail.bar <= 0 or native.count != dialog.state.entries.size() \
			or native.rows.size() != native.count or native.count < 2 or dialog.state.arcane != 0 or dialog.state.class_level != 1:
		return "Incomplete companion list, editor or active class"
	if native.selected != dialog.state.selected or not native.clipped: return ""
	for slot in [0,1,2,4,5]:
		if not controls[slot].visible or not controls[slot].drawn: return ""
	for i in int(native.count):
		var row: Dictionary = native.rows[i]
		if row.index != i or row.button <= 0 or row.model.to_lower() != "ctl_cg_btn_famil" or row.nameText <= 0 \
				or row.parent != (native.list if i == 0 else native.rows[i-1].button) or row.info <= 0 \
				or row.infoParent != row.button or (row.clip == "checkedup") != (i == native.selected):
			return "Companion list row or help control lost its native owner"
	if not _data.has("view"):
		if not _stale(_data.views[2]): return "Feats remained active over CG_FAMILIAR"
		_ticket = front.ticket.duplicate()
	elif dialog.view != _data.view or not front.owns(_ticket) or native.list != _data.list or panel.panel != _data.panel:
		return "A companion interaction replaced its owning view"
	if not _preview_ready(creator, dialog): return ""
	return _advance(session, creator, dialog, panel, controls)

func _advance(session, creator, dialog, panel: Dictionary, controls: Dictionary) -> String:
	var draft: Dictionary = creator.rules.draft
	var native: Dictionary = panel.associate
	var sheet: Dictionary = native.record
	var state = dialog.state
	var page := 1 if _step == Step.SKILLS else 0
	if sheet.page != page or dialog.record_index != page or sheet.scene <= 0 or sheet.camera <= 0 \
			or sheet.panel <= 0 or sheet.parent != panel.panel or sheet.tabs.size() != 4 or sheet.tabs[page].clip != "checkedup":
		return "Companion summary is attached to the wrong preview or page"
	if page == 0:
		if sheet.title <= 0 or sheet.titleVertices <= 0 or sheet.icons.size() != 6 or sheet.fields.is_empty(): return ""
		if sheet.fields.all(func(item): return item.vertices <= 0): return ""
		for part in sheet.portrait:
			if part.recipe < 0: return ""
	if _step == Step.INITIAL:
		var choices := Choices.choices(creator.rules.tables.get("hen_companion"), 0, 1, creator.ui.text)
		if not choices.ready or choices.entries != state.entries or state.current_name != draft.companionName \
				or draft.companion != (0 if _reset.companion == -1 else _reset.companion):
			return "Companion did not enter with the current 2DA choices, type and draft name"
		_initial_serial = dialog.preview_serial
		_initial_id = state.selected_id()
		var candidate_index := -1
		for i in state.entries.size():
			var candidate: Dictionary = state.entries[i]
			if candidate.id in [draft.companion, _initial_id] or candidate.description <= 0: continue
			var box: Rect2 = dialog.slot_bounds(1000+i)
			if box.has_area() and box.size.y >= native.step*0.5 and dialog.pick(box.get_center()) == 1000+i:
				candidate_index = i
				break
		if candidate_index < 0: return "No visible alternate companion with an installed description"
		var candidate_row: Dictionary = native.rows[candidate_index]
		if candidate_row.nameVertices <= 0: return ""
		_data.merge({"view":dialog.view, "role":panel.role, "model":panel.model.to_lower(), "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "draws":panel.issued, "frames":panel.presents,
				"list":native.list, "listScene":native.scene, "listCamera":native.camera, "count":native.count,
				"index":candidate_index, "id":state.entries[candidate_index].id, "button":candidate_row.button, "nameText":candidate_row.nameText,
				"nameVertices":candidate_row.nameVertices, "edit":controls[3].text})
		_entered = draft.duplicate(true)
		_step = Step.SELECTED
		return _click(session, dialog, "row:" + str(candidate_index), 1000+candidate_index)
	var index: int = _data.index
	var row: Dictionary = native.rows[index]
	if _step == Step.SELECTED:
		# Changing the selected index republishes the CX list. Observe the
		# selected button after that publication, then require its lifetime.
		if row.nameVertices <= 0: return ""
		_data.merge({"button":row.button, "nameText":row.nameText, "nameVertices":row.nameVertices}, true)
	if state.selected != index or state.selected_id() != _data.id or _data.id == _initial_id \
			or dialog.preview_serial <= _initial_serial or row.button != _data.button or row.nameText != _data.nameText \
			or draft.companion != _entered.companion or state.current_name != draft.companionName \
			or controls[3].text != _data.edit or _data.edit <= 0:
		return "Selection failed to rebind its preview or prematurely committed the companion"
	match _step:
		Step.SELECTED:
			_data.preview = {"initial":_initial_serial, "serial":dialog.preview_serial, "scene":sheet.scene,
					"camera":sheet.camera, "panel":sheet.panel, "title":sheet.title,
					"fields":sheet.fields.size(), "portrait":sheet.portrait.size()}
			if _accept:
				_name_revision = dialog.name_revision
				if not session.probe_browser_click(dialog, "gennamebutton", 2): return "Missing Generate Name hit"
				_data.generateSlot = 2
				_step = Step.GENERATED
				return ""
			_data.tabs = []
			_step = Step.SKILLS
			return _tab(session, dialog, 17)
		Step.SKILLS:
			if not sheet.roster is Dictionary or sheet.roster.list <= 0 or sheet.roster.scene <= 0 or sheet.roster.camera <= 0 \
					or sheet.roster.count <= 0 or sheet.roster.count != dialog.record.entries.size() or sheet.rows.size() != sheet.roster.count \
					or not creator.associate_work.result.skills.get("ready", false):
				return "Missing current companion skill record"
			_data.skills = {"scene":sheet.roster.scene, "camera":sheet.roster.camera, "list":sheet.roster.list, "count":sheet.roster.count}
			_step = Step.STATS
			return _tab(session, dialog, 16)
		Step.STATS:
			var motion := InputEventMouseMotion.new()
			motion.position = dialog.slot_bounds(1000+index).get_center()
			motion.global_position = motion.position
			session.root.push_input(motion, true)
			_step = Step.HOVER
			return ""
		Step.HOVER:
			if not row.infoVisible: return "Companion hover did not expose its Help control"
			var tag := "row:" + str(index) + ":help"
			var at: Vector2 = dialog.bounds(tag).get_center()
			_pixel = session._alloy_renderer._pointer_pixel(at, session.root.get_final_transform(), session.root.size)
			var issue := _click(session, dialog, tag, 100000+index)
			if not issue.is_empty(): return issue
			_popup_scope = dialog.popup_identity.duplicate()
			if _popup_scope.is_empty() or not dialog.popup.wanted: return "Missing current companion help lease"
			_step = Step.HELP
			return ""
		Step.CLOSED:
			var stats: Dictionary = session._alloy_renderer.stats()
			if stats.preNoticeRetired != _data.help.view or not _stale(_data.help.view) or dialog.popup.view > 0 \
					or dialog.popup.wanted or dialog.popup.modal_lease.active or not dialog.popup_identity.is_empty():
				return "Companion Help retained a retired input owner"
			_data.help.stale = true
		Step.GENERATED:
			if dialog.name_revision <= _name_revision or state.current_name.is_empty() or not creator.associate_names.failure.is_empty() \
					or not creator.associate_name_jobs.is_empty() or not creator.associate_name_request.is_empty():
				return "Generate Name did not complete on the current draft"
			_data.generated = true
		Step.FOCUS:
			if panel.focus != 3 or dialog._read(3) != state.current_name: return "Missing focused native companion editor"
			_name_revision = dialog.name_revision
			_replacement = "Alder" if _accept else "Willow"
			if _replacement == state.current_name: _replacement += "s"
			Keyboard._key(session.root, KEY_A, 0, true)
			for i in _replacement.length(): Keyboard._key(session.root, KEY_UNKNOWN, _replacement.unicode_at(i))
			_step = Step.EDITED
			return ""
		Step.EDITED:
			if panel.focus != 3 or dialog.name_revision <= _name_revision or dialog._read(3) != _replacement \
					or draft.companionName != _replacement or not controls[3].drawn or dialog.generating:
				return "Companion editor did not publish only the current name"
			_data.edited = true
			retired_view = dialog.view
			return _click(session, dialog, "okbutton" if _accept else "cancelbutton", 0 if _accept else 1)
	_step = Step.FOCUS
	return _click(session, dialog, "nameeditbox", 3)

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.associate
	if _step != Step.EDITED or not _data.get("edited", false) or retired_view != _data.view or front.main.view <= retired_view \
			or dialog.view > 0 or dialog.visible or dialog.presented or dialog.modal_lease.active or front.owns(_ticket) \
			or not _stale(retired_view) or creator.source_post.stage != 0 or creator.phase != "editing" or front.flow.enabled.play \
			or not creator.associate_preview.is_empty() or not creator.associate_work.wanted.is_empty() \
			or not creator.associate_name_request.is_empty() or not creator.associate_name_jobs.is_empty():
		return "Companion did not release its preview, name request or input scope"
	var expected := _entered.duplicate(true) if _accept else _reset.duplicate(true)
	expected.companionName = _replacement
	expected.companion = _data.id if _accept else _entered.companion
	if creator.rules.draft != expected or front.flow.completed.packages != _accept or front.flow.enabled.customize != _accept \
			or ((int(panel.enabled) & (1 << 8)) != 0) != _accept:
		return "Companion wrote an unexpected choice or changed the wrong package gate"
	if _accept: _data.merge({"accepted":true, "customize":true, "unchanged":true})
	else: _data.merge({"cancelled":true, "restored":true})
	_data.merge({"returnedView":front.main.view, "stale":true, "legacyIdle":true})
	receipt.finalView = front.main.view
	return ""

func retired(creator) -> String:
	if not _data.get("accepted", false) or creator.source_post.stage != 0 or not _stale(retired_view) \
			or not creator.associate_preview.is_empty() or not creator.associate_name_jobs.is_empty():
		return "Whole-draft Cancel retained a companion owner"
	_data.retired = true
	return ""
