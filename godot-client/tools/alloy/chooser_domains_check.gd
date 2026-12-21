extends "res://tools/alloy/chooser_spells_accept_check.gd"
## The first visit reopens the same Cleric package after Skills Cancel.
## Cancel once, then repeat Configure and accept on the same disposable draft.
const Domains = preload("res://systems/native_data/creation_domains_state.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
var _reset := {}
var _ids := []
var _rows := {}
var _accept := false
var _expected := {}

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	_accept = receipt.has("domains")
	if _accept and (not receipt.domains.cancelled or not receipt.domains.restored or not receipt.domains.stale):
		return "Domains OK requires a verified Domains cancellation"
	_interim = receipt.domains.returnedView if _accept else receipt.skills.returnedView
	if receipt.has("subraceOK") or not receipt.skills.cancelled or not receipt.skills.restored \
			or front.main.view != _interim or not front.flow.enabled.packages or front.flow.completed.packages \
			or front.flow.enabled.customize or draft.classId != 2 or draft.packageId != receipt.packages.id \
			or Post.creation_source(creator.rules).get("PickDomains") != 1 or creator.source_post.stage != 0 \
			or not draft.domains.is_empty() or not draft.skills.is_empty() or not draft.feats.is_empty():
		return "Domains requires the cancelled Cleric package"
	_reset = draft.duplicate(true)
	return _begin_retry(session, creator, receipt, "domainsOK" if _accept else "domains")

func _rows_match(native: Dictionary, state) -> bool:
	if native.count != state.available_ids.size() or native.rows.size() != native.count \
			or native.chosen.size() != state.chosen.size() or native.selected != state.selected_available \
			or native.selectedChosen != state.selected_chosen or native.count + native.chosen.size() != _ids.size():
		return false
	for chosen in [false, true]:
		var ids: Array = state.chosen if chosen else state.available_ids
		var rows: Array = native.chosen if chosen else native.rows
		for i in rows.size():
			var row: Dictionary = rows[i]
			var id: int = ids[i]
			var parent: int = native.help.list if chosen else (native.list if i == 0 else rows[i-1].button)
			if row.id != id or row.index != i or row.parent != parent or row.model.to_lower() != "ctl_cg_btn_dom" \
					or row.button <= 0 or row.nameText <= 0 or row.add <= 0 or row.remove <= 0 \
					or row.addVisible == chosen or row.removeVisible != chosen \
					or row.arrowParent != row.button or row.removeParent != row.button \
					or row.icon.to_lower() != state.entry(id).icon.to_lower():
				return false
			var identity := [row.button, row.nameText, row.image, row.add, row.remove]
			if _rows.has(id) and _rows[id] != identity: return false
			_rows[id] = identity
	return true

func _domain_click(session, dialog, id: int, suffix: String, base: int) -> String:
	var issue := _click(session, dialog, "domain:" + str(id) + suffix, base + id)
	if not issue.is_empty(): return issue
	if dialog.presented:
		return "Domains admitted another press before the changed list was presented"
	return ""

func poll(session, creator) -> String:
	var step: int = _data.picks.size()
	if step < 7: return super.poll(session, creator)
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	var dialog = front.domains
	if step > (8 if _accept else 13) or creator.phase != "editing" or front.child != "package-domains" or front.alloy_dialog() != dialog \
			or not front.owns(front.ticket) or front.scope != creator.summary_identity() or dialog.scope != front.ticket \
			or not dialog.wanted or not dialog.modal_lease.active or front.main.visible or front.surface.visible \
			or front.feats.visible or front.feats.modal_lease.active or front.domains_art != null or dialog is Control \
			or "frame" in dialog or "assets" in dialog or "row_nodes" in dialog or "icons" in dialog or "help_body" in dialog:
		return "CG_DOMAIN lost the exclusive modal owner"
	if creator.source_post.stage != 1 or draft.classId != 2 or draft.packageId != _data.packageId \
			or draft.skills != _skills or _feats.is_empty() or draft.feats != _feats or not draft.domains.is_empty() \
			or creator.package_request != _requests[0]+1 or creator.skills_request != _requests[1]+1 \
			or creator.feats_request != _requests[2]+1 or creator.spells_request != _requests[3]:
		return "Domains changed the accepted Feats, Skills or package before submission"
	if not dialog.is_visible_in_tree(): return ""
	var stats: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = stats.get("preBrowser")
	if not panel is Dictionary or panel.role != 29 or panel.view != dialog.view or panel.view <= _data.views[2] \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.domains is Dictionary or panel.feats != null or stats.preNotice != null or panel.pending \
			or stats.preBrowserRetired != _data.views[2] or stats.mainGate or stats.inModule \
			or not dialog.modal_lease.admits() or not dialog.available():
		return "CG_DOMAIN did not replace the Feats presentation"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	var state = dialog.state
	var native: Dictionary = panel.domains
	if not _data.has("view"):
		if front.owns(_ticket) or not _stale(_data.views[2]) or not state.model.ready \
				or state.model != Domains.choices(creator.rules, creator.ui.text) or not state.can_recommend() \
				or not dialog.can_recommend or state.model.entries.size() < 3:
			return "Domains did not load the current game table and package recommendations"
		for entry in state.model.entries: _ids.append(entry.id)
		_ticket = front.ticket.duplicate()
		_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":dialog.view, "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "draws":panel.issued, "frames":panel.presents,
				"list":native.list, "listScene":native.scene, "listCamera":native.camera, "count":native.count})
	if not front.owns(_ticket) or _data.view != dialog.view or panel.panel != _data.panel \
			or native.list != _data.list or native.scene != _data.listScene or native.camera != _data.listCamera \
			or native.list <= 0 or native.scene <= 0 or native.camera <= 0 or native.model.to_lower() != "ctl_cg_lstbx20" \
			or not native.rail is Dictionary or native.rail.bar <= 0 or not _rows_match(native, state):
		return "Incorrect native domain row, attachment or physical ID"
	if not native.clipped: return ""
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	if not controls.has_all([0,1,2,4,5,6,7]) or controls[7].button != native.list:
		return "Incomplete CG_DOMAIN control set"
	for slot in [0,1,2,4,5,6]:
		if controls[slot].text <= 0: return "Missing domain caption"
		if not controls[slot].visible or not controls[slot].drawn: return ""
	return _advance(session, creator, dialog, panel, controls, step)

func _advance(session, creator, dialog, panel: Dictionary, controls: Dictionary, step: int) -> String:
	var state = dialog.state
	var native: Dictionary = panel.domains
	var help: Dictionary = native.help
	var paired := step >= 12 or (_accept and step == 8)
	var id: int = _ids[0] if step == 7 or _accept else _data.manual.id
	var entry: Dictionary = state.entry(state.model.recommended[0] if paired else id)
	var refs: Array = [6011, 5985] if step == 7 else [entry.title, entry.description]
	var encoded := Encoding.encode(dialog.data_text.raw({"strRef":refs[1]}), 0, true, true)
	if dialog.help_refs != refs or not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 or not help.rail is Dictionary \
			or help.rail.bar <= 0 or help.model.to_lower() != "ctl_cg_clericd" or controls[6].button != help.list \
			or controls[6].text != help.text or controls[5].parent != help.list:
		return "Domains help differs from the selected physical row or TLK body"
	if not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	var expected: Array = state.model.recommended if paired else ([id] if step in [9,10] else [])
	if state.chosen != expected or panel.enabled != (7 if paired else 6) \
			or state.can_accept() != paired or state.selected_chosen != (0 if not expected.is_empty() else -1) \
			or state.selected_available != (0 if not paired and step in [8,11] else -1):
		return "Domains selection, recommendation order or acceptance gate diverged"
	if expected.is_empty() and state.available_ids != _ids: return "Domains lost the original row order"
	for chosen in native.chosen:
		if chosen.nameVertices <= 0 or chosen.image <= 0 or not chosen.resident or chosen.recipe < 0 \
				or chosen.texture <= 0: return ""
	if _accept:
		if _data.count != _prior.domains.count or state.model.recommended != _prior.domains.recommended:
			return "The reopened Cleric package changed its available or recommended domains"
		if step == 7: return _click(session, dialog, "recommendbutton", 2)
		var route := Post.creation_source(creator.rules)
		if route.get("PickDomains") != 1 or route.get("PickSchool") != 0 or route.get("MinAssociateLevel", -1) <= 1 \
				or (route.get("SpellbookRestricted") != 0 and route.get("SkipSpellSelection") != 1):
			return "Domains OK lacks a direct return to CG_MAIN"
		_data.recommended = state.chosen.duplicate()
		_data.granted = []
		for chosen_id in state.chosen:
			_data.granted.append(state.entry(chosen_id).grantedFeat)
		_expected = creator.rules.draft.duplicate(true)
		_expected.domains = state.chosen.duplicate()
		retired_view = dialog.view
		return _click(session, dialog, "okbutton", 0)
	match step:
		7:
			var row: Dictionary = native.rows[0]
			if row.nameVertices <= 0 or row.image <= 0 or not row.resident or row.recipe < 0 or row.texture <= 0: return ""
			_data.manual = {"id":id, "index":row.index, "button":row.button, "nameText":row.nameText,
					"nameVertices":row.nameVertices, "image":row.image, "texture":row.texture, "recipe":row.recipe,
					"resident":row.resident, "add":row.add, "remove":row.remove}
			_data.merge({"helpList":help.list, "generalBytes":help.inputBytes, "generalVertices":help.vertices})
			return _domain_click(session, dialog, id, "", 1000)
		8:
			_data.merge({"helpTitle":refs[0], "helpDescription":refs[1], "text":help.text,
					"inputBytes":help.inputBytes, "vertices":help.vertices})
			return _domain_click(session, dialog, id, ":add", 2000)
		9:
			_data.added = true
			return _domain_click(session, dialog, id, "", 1000)
		10:
			return _domain_click(session, dialog, id, ":remove", 3000)
		11:
			_data.removed = true
			return _click(session, dialog, "recommendbutton", 2)
		12:
			_data.recommended = state.chosen.duplicate()
			_data.blocked = state.available_ids.front()
			# A disabled add arrow must leave the presented selection intact.
			var issue := _click(session, dialog, "domain:" + str(_data.blocked) + ":add", 2000 + _data.blocked)
			if not issue.is_empty(): return issue
			if not dialog.presented or state.chosen != _data.recommended or state.selected_chosen != 0:
				return "Disabled domain arrow changed the presented pair"
			return ""
		13:
			if _data.blocked in state.chosen or dialog._held >= 0 or dialog._pressed >= 0:
				return "A third domain was admitted or retained its press"
			_data.denied = true
			retired_view = dialog.view
			return _click(session, dialog, "cancelbutton", 1)
	return "Unexpected Domains probe step"

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.domains
	if _data.picks.size() != (9 if _accept else 14) or _data.views.size() != 3 or retired_view != _data.view or front.main.view <= retired_view \
			or dialog.view > 0 or dialog.visible or dialog.presented or dialog.modal_lease.active or front.owns(_ticket) \
			or not _stale(retired_view) or creator.source_post.stage != 0 or creator.phase != "editing" \
			or creator.spells_request != _requests[3] or front.flow.enabled.play:
		return "Domains did not retire its input and return to CG_MAIN"
	if _accept:
		if creator.rules.draft != _expected or not front.flow.completed.packages or not front.flow.enabled.customize \
				or (int(panel.enabled) & (1 << 8)) == 0 or (int(panel.enabled) & (1 << 4)) != 0:
			return "Domains OK changed another selection or did not complete the package"
		var granted: Array = creator.rules.granted_feats()
		for feat in _data.granted:
			if feat not in granted: return "Accepted domain missing from the current feat grants"
		_data.merge({"returnedView":front.main.view, "stale":true, "accepted":true, "unchanged":true, "customize":true})
		receipt.finalView = front.main.view
		return ""
	if creator.rules.draft != _reset or creator.rules.skill_balance() != receipt.skills.points \
			or front.flow.completed.packages or front.flow.enabled.customize \
			or (int(panel.enabled) & (1 << 8)) != 0 or (int(panel.enabled) & (1 << 5)) == 0:
		return "Domains Cancel did not restore the draft and retire its input"
	_data.merge({"returnedView":front.main.view, "stale":true, "cancelled":true, "restored":true, "legacyIdle":true})
	receipt.finalView = front.main.view
	return ""

func retired(creator) -> String:
	if not _data.get("accepted", false) or creator.source_post.stage != 0 or not _stale(retired_view):
		return "Whole-draft Cancel retained the Domains owner"
	_data.retired = true
	return ""
