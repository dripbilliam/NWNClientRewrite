extends RefCounted
## Reopen the cancelled package via the real Packages, Skills and Feats
## controls. The Cleric trial branches to Domains after the Feats OK hit.
const Post = preload("res://systems/native_data/creation_post_feats.gd")
const CHILDREN := ["packagesbutton", "package-configuration", "package-feats", "package-spells"]
const ROLES := [23, 24, 25, 28]
var _data := {}
var _interim := -1
var _ticket := []
var _index := -1
var _requests := []
var _prior := {}
var _skills := {}
var _feats := []
var _books := {}
var _events := [{"operation":"reset"}, {"operation":"recommend"}]
var retired_view := -1

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _click(session, dialog, tag: String, slot: int) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing native Package retry hit %d" % slot
	_data.picks.append(slot)
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	_interim = receipt.spells.returnedView
	if not receipt.has("subraceOK") or not receipt.spells.cancelled or not receipt.spells.restored \
			or front.main.view != _interim or not front.flow.enabled.packages or front.flow.completed.packages \
			or front.flow.enabled.customize or draft.classId != 1 or draft.packageId != receipt.packages.id \
			or not draft.known.is_empty() or creator.source_spells.owner != null or creator.source_post.stage != 0:
		return "Package retry requires the clean cancelled Bard draft"
	return _begin_retry(session, creator, receipt, "spellsOK")

func _begin_retry(session, creator, receipt: Dictionary, key: String) -> String:
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	_requests = [creator.package_request, creator.skills_request, creator.feats_request, creator.spells_request]
	_prior = receipt
	_index = receipt.packages.index
	_data = {"classId":draft.classId, "packageId":draft.packageId, "views":[], "issued":[], "presents":[], "picks":[]}
	receipt[key] = _data
	return _click(session, front.main, "packagesbutton", 5)

func preparing(creator) -> bool:
	var front = creator.source_frontend
	if not is_instance_valid(front) or not front.owns(front.ticket): return false
	match creator.phase:
		"package-preparing":
			return _data.picks.size() == 3 and front.child == CHILDREN[0] and front.owns(_ticket) \
					and front.packages_applying and front.packages.busy and creator.package_request == _requests[0] + 1
		"skills-preparing":
			return _data.picks.size() == 4 and front.child == CHILDREN[1] and front.owns(_ticket) \
					and front.skills_applying and front.skills.busy and creator.skills_request == _requests[1] + 1
		"feats-preparing":
			return _data.picks.size() == 6 and front.child == CHILDREN[2] and front.owns(_ticket) \
					and front.feats_applying and front.feats.busy and creator.feats_request == _requests[2] + 1
		"spells-opening":
			return _data.picks.size() == 7 and front.child == CHILDREN[3] and front.spells_applying \
					and not front.owns(_ticket) and creator.spells_request == _requests[3] + 1
		"spells-preparing":
			return _data.picks.size() == 8 and front.child == CHILDREN[3] and front.owns(_ticket) \
					and front.spells_applying and front.spells.busy and creator.spells_request == _requests[3] + 2
	return false

func poll(session, creator) -> String:
	if preparing(creator): return ""
	var step: int = _data.picks.size()
	if step < 1 or step > 8: return "Spells OK failed to return directly to CG_MAIN"
	var page := (step - 1) >> 1
	var front = creator.source_frontend
	var dialog = front.alloy_dialog()
	var draft: Dictionary = creator.rules.draft
	if front.child != CHILDREN[page] or not front.owns(front.ticket) or front.scope != creator.summary_identity() \
			or not is_instance_valid(dialog) or dialog is Control or not dialog.wanted or not dialog.modal_lease.active \
			or dialog.scope != front.ticket or front.main.visible or front.surface.visible or draft.classId != _data.classId \
			or draft.packageId != _data.packageId or front.packages_art != null or front.skills_art != null \
			or front.feats_art != null or front.spells_art != null:
		return "Package retry lost the current package or exclusive modal owner"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	var previous: int = _interim if page == 0 else _data.views[page - 1]
	if not panel is Dictionary or panel.role != ROLES[page] or panel.view != dialog.view or dialog.view <= previous \
			or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or state.preBrowserRetired != previous \
			or state.preNotice != null or state.inModule or state.mainGate or panel.pending or dialog.busy \
			or not dialog.modal_lease.admits() or not dialog.available() or not _stale(previous):
		return "Package retry presented a stale or covered choice"
	if panel.presents <= 0 or panel.issued <= 0: return ""
	if _data.views.size() == page:
		if front.owns(_ticket): return "Package retry retained the previous child ticket"
		_ticket = front.ticket.duplicate()
		_data.views.append(dialog.view)
		_data.issued.append(panel.issued)
		_data.presents.append(panel.presents)
	elif not front.owns(_ticket) or dialog.view != _data.views[page]:
		return "Package retry replaced its active chooser"
	if step <= 2:
		if not panel.packageChoice is Dictionary or dialog.state.entries[_index].id != _data.packageId \
				or not draft.skills.is_empty() or not draft.feats.is_empty() or not draft.known.is_empty():
			return "Reopened Packages retained an old allocation"
		if step == 1: return _click(session, dialog, "package:" + str(_index), 1000 + _index)
		if panel.packageChoice.selected != _index or dialog.state.selected_package() != _data.packageId \
				or panel.packageChoice.rows[_index].clip != "checkedup" or (int(panel.enabled) & 8) == 0:
			return "Reopened Packages changed the selected package"
		return _click(session, dialog, "configurepckg", 3)
	if not dialog.model.get("ready", false) or creator.package_request != _requests[0] + 1:
		return "Missing current package choices on Package retry"
	if step in [3, 5, 7]:
		if (int(panel.enabled) & 4) == 0: return "Missing native Recommend on Package retry"
		if step == 3 and (not panel.skills is Dictionary or not draft.skills.is_empty() or dialog.model.points != _prior.skills.points):
			return "Reopened Skills did not restore the full budget"
		if step == 5 and (not panel.feats is Dictionary or draft.skills != _skills or not dialog.model.selected.is_empty()):
			return "Reopened Feats lost accepted ranks or retained choices"
		if step == 7 and (not panel.spells is Dictionary or draft.feats != _feats or creator.spells_request != _requests[3] + 1 \
				or not creator.source_spells.receipt.events.is_empty() or dialog.model.remaining != _prior.spells.remaining):
			return "Reopened Spells lost accepted feats or retained spell choices"
		return _click(session, dialog, "recommendbutton", 2)
	if (int(panel.enabled) & 1) == 0: return "Package retry did not admit the current OK button"
	match step:
		4:
			if creator.skills_request != _requests[1] + 1 or draft.skills.size() != _prior.skills.recommended \
					or creator.rules.skill_balance() != _prior.skills.points - _prior.skills.spent:
				return "Reopened Skills did not reproduce the accepted ranks and point balance"
			_skills = draft.skills.duplicate()
		6:
			if creator.feats_request != _requests[2] + 1 or not dialog.model.canAccept \
					or dialog.model.selected.is_empty() \
					or (_data.classId == 1 and dialog.model.selected.size() != _prior.feats.recommended):
				return "Reopened Feats did not reproduce the allocation"
			for row in dialog.model.known:
				if row.enabled: _feats.append({"id":int(row.id), "kind":"source"})
		8:
			var route := Post.creation_source(creator.rules)
			var source = creator.source_spells
			if int(route.get("MinAssociateLevel", -1)) <= 1 or creator.source_post.stage != 3 \
					or creator.spells_request != _requests[3] + 2 or not dialog.model.canAccept \
					or source.receipt.completed or source.receipt.events != _events or source.state.source.pickSchool \
					or not source.current(creator.rules, creator.ui.text, creator.summary_identity()) \
					or not panel.spells is Dictionary or panel.spells.remaining != "0" or panel.spells.known.count <= 0:
				return "Spells OK lacks an eligible Bard book or a safe return to CG_MAIN"
			_books = draft.known.duplicate(true)
			retired_view = dialog.view
			_data.merge({"role":panel.role, "view":dialog.view, "scene":panel.scene, "camera":panel.camera,
					"panel":panel.panel, "requests":creator.spells_request - _requests[3]})
	return _click(session, dialog, "okbutton", 0)

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.spells
	var rules = creator.rules
	var source = creator.source_spells
	var draft: Dictionary = rules.draft
	if _data.picks.size() != 9 or _data.views.size() != 4 or retired_view != _data.view or front.main.view <= retired_view \
			or dialog.view > 0 or dialog.visible or dialog.modal_lease.active or dialog.popup.wanted or front.owns(_ticket) \
			or not _stale(retired_view) or front.spells_applying or creator.source_post.stage != 0 or creator.phase != "editing" \
			or not front.flow.completed.packages or not front.flow.enabled.customize or (int(panel.enabled) & (1 << 8)) == 0 \
			or front.flow.enabled.play or creator.spells_request != _requests[3] + 2:
		return "Spells OK failed to return the accepted package to CG_MAIN"
	if not source.current(rules, creator.ui.text, creator.summary_identity()) or not source.receipt.completed \
			or rules.creation_spell_selection != source.receipt or rules.creation_spell_text != creator.ui.text \
			or source.receipt.events != _events or not draft.get("sourceSpellChoices", false) \
			or draft.skills != _skills or draft.feats != _feats or draft.known != _books \
			or _books.size() != 10 or draft.memorized.size() != 10:
		return "CG_MAIN lost its committed spell selection or changed earlier choices"
	var known := 0
	var memorized := 0
	for level in 10:
		var prior: Dictionary = source.receipt.initialMemorized
		var initial: Array = prior.get(level, prior.get(str(level), []))
		if _books.get(level) != source.state.known[level] or draft.memorized.get(level) != initial:
			return "Spells OK changed the selected or prepared Bard spells"
		known += _books[level].size()
		memorized += initial.size()
	if known != receipt.spells.recommended or memorized != 0:
		return "Accepted spell books differ from the same package before Cancel"
	_data.merge({"books":_books.size(), "known":known, "memorized":memorized, "accepted":true,
			"customize":true, "stale":true, "unchanged":true, "returnedView":front.main.view})
	receipt.finalView = front.main.view
	return ""

func retired(creator) -> String:
	if not _data.get("accepted", false) or creator.spells_request != _requests[3] + 3 \
			or creator.source_spells.owner != null or creator.source_spells.state.ready \
			or not creator.source_spells.receipt.is_empty() or not creator.source_spells.scope.is_empty():
		return "Whole-draft Cancel retained the committed spell owner"
	_data.retired = true
	return ""
