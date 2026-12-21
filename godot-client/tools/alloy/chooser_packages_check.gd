extends RefCounted
## Automatic CG_PACKAGE only. Never enter Configure Package or Customize.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const PackageRules = preload("res://systems/native_data/creation_package_rules.gd")
const ROW := 1000
enum Step { OPEN, MANUAL, RECOMMENDED, GENERAL, CANCELLED, AUTOMATIC }
var _step := Step.OPEN
var _ticket := []
var _data := {}
var _base := {}
var _entry := {}
var _previous := -1
var _view := -1
var _request := -1
var _interrupt := false
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing native Package hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_base = creator.rules.draft.duplicate(true)
	if front.main.view != receipt.attributesView or not receipt.attributes.accepted or not front.flow.completed.abilities \
			or not front.flow.enabled.packages or creator.rules.point_balance() != 0:
		return "Packages requires an accepted ability allocation"
	_request = creator.package_request
	_interrupt = receipt.has("subraceOK")
	_data = {"classId":_base.classId, "picks":[], "visits":[], "busyPresented":false}
	receipt.packages = _data
	return _open(session, creator)

func _open(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.packages
	if dialog is Control or "row_buttons" in dialog or "assets" in dialog or "frame" in dialog or "list" in dialog \
			or "help_body" in dialog or dialog.visible or front.packages_art != null or front.flow.completed.packages \
			or front.flow.enabled.customize:
		return "Unexpected Package owner or prior progress"
	_previous = front.main.view
	_view = -1
	var issue := _click(session, front.main, "packagesbutton", 5, Step.OPEN)
	if not issue.is_empty(): return issue
	if front.child != "packagesbutton" or not front.owns(front.ticket) or front.ticket == _ticket \
			or not dialog.visible or front.main.visible:
		return "Package did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	# Entering this panel clears derived choices even when Cancel is used.
	var draft: Dictionary = creator.rules.draft
	if not draft.get("packageSource", false) or not draft.packageEquipment.is_empty() or not draft.skills.is_empty() \
			or not draft.feats.is_empty() or not draft.known.is_empty() or not draft.memorized.is_empty() \
			or not draft.domains.is_empty() or draft.classId != _base.classId or draft.abilities != _base.abilities:
		return "Package entry did not reset the live draft's derived choices"
	if _entry.is_empty(): _entry = draft.duplicate(true)
	elif draft != _entry: return "Package reopen changed the initial draft"
	return ""

func _dismiss(session, creator, cancel: bool) -> String:
	var front = creator.source_frontend
	retired_view = _view
	if cancel and _interrupt:
		# Start the recommended package on rejoin and cancel before its
		# outstanding catalog reads can publish to this draft.
		var started := _click(session, front.packages, "okbutton", 0, Step.AUTOMATIC)
		if not started.is_empty(): return started
		var waiting: int = creator.jobs.size() + creator.resource_queue.size()
		if not front.owns(_ticket) or not front.packages.busy or creator.phase != "package-preparing" \
				or waiting < 1 or creator.package_request != _request + 1:
			return "Package cancellation did not reach a pending catalog read"
		var duplicate := _click(session, front.packages, "okbutton", 0, Step.AUTOMATIC)
		if not duplicate.is_empty(): return duplicate
		_entry.packageId = _data.recommended
		if creator.package_request != _request + 1 or creator.rules.draft != _entry:
			return "Busy Package accepted another operation"
		_data.interrupt = {"waiting":waiting, "duplicateDenied":true}
	var issue := _click(session, front.packages, "cancelbutton" if cancel else "okbutton",
			1 if cancel else 0, Step.CANCELLED if cancel else Step.AUTOMATIC)
	if not issue.is_empty(): return issue
	_data.requests = creator.package_request - _request
	if _data.requests != (1 if cancel else 2) + int(_interrupt): return "Missing or duplicate Package operation"
	if not cancel:
		_data.preparing = creator.phase == "package-preparing"
		_data.synchronous = not _data.preparing
		if _data.preparing:
			if not front.owns(_ticket) or not front.packages.busy or not front.packages_applying \
					or creator.rules.draft.packageId != _data.id:
				return "Automatic Package did not retain its pending owner"
			return ""
		if not front.child.is_empty(): return _error(front.packages.operation_status)
	if not front.child.is_empty() or front.owns(_ticket) or not front.main.visible or front.packages.visible:
		return "Package did not return directly to CG_MAIN"
	return ""

func _error(message: String) -> String:
	# Only known literal validation failures are safe diagnostics.
	if message in ["Package data changed. Choose the package again.", "The selected package has no active rule row.",
			"The automatic spell baseline is unavailable.", "The automatic package choices are unavailable.",
			"The automatic feat preferences are unavailable.", "The active automatic feat preferences have not arrived.",
			"The associate name is unavailable.", "The automatic spell baseline was not reset by package entry.",
			"The active automatic package row is unavailable.", "The active automatic package table is unavailable."]:
		return "Automatic Package refused. " + message
	return "Automatic Package refused at request %d for class %d package %d" % [_data.requests, _data.classId, _data.id]

func _pending(panel: Dictionary, dialog) -> String:
	if panel.presents <= _data.visits.back().presents: return ""
	var native: Dictionary = panel.packageChoice
	if not panel.pending or panel.enabled != 2 or native.selected != _data.index or native.count != _data.count \
			or dialog.operation_status.is_empty() or panel.controls[1].clip == "disabled":
		return "Unexpected automatic Package admission while preparing"
	for row in native.rows:
		if row.enabled or row.clip != "disabled": return "Preparing Package left a row active"
	var help: Dictionary = native.help
	var encoded := Encoding.encode(dialog.operation_status, 0, true, true)
	if encoded.ready and help.inputBytes == encoded.bytes.size() and help.vertices > 0 and help.clipped:
		_data.busyPresented = true
	return ""

func _verify_rows(creator, dialog, panel: Dictionary, native: Dictionary) -> String:
	var entries: Array = dialog.state.entries
	var ids: Array = creator.rules.packages()
	if entries.is_empty() or entries != creator.source_frontend.packages_context.entries or entries.size() != ids.size() \
			or native.count != entries.size() or native.rows.size() != entries.size() or native.list != panel.controls[7].button \
			or native.model.to_lower() != "ctl_cg_lstbx20" or native.list <= 0 or native.scene <= 0 or native.camera <= 0 \
			or native.step <= 0 or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Missing active package rows, list or scrollbar"
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var source: Dictionary = creator.rules.row("packages", ids[i])
		var row: Dictionary = native.rows[i]
		if entry.id != ids[i] or creator.rules.num(source, "ClassID") != _base.classId or creator.rules.num(source, "PlayerClass") == 0 \
				or entry.title != creator.rules.num(source, "Name") or entry.description != creator.rules.num(source, "Description") \
				or entry.name != creator.ui.text.raw({"strRef":entry.title}) or not row.enabled or row.index != i \
				or row.button <= 0 or row.nameText <= 0 or row.model.to_lower() != "ctl_cg_btn_class" \
				or row.parent != (native.list if i == 0 else native.rows[i - 1].button) \
				or row.image != 0 or row.imageParent != 0 or row.imageModel != null or row.recipe != -1:
			return "Package row disagrees with active package or CX ownership"
	if not _data.has("count"):
		_data.count = entries.size()
		_data.index = 1 if entries.size() > 1 else 0
		_data.id = entries[_data.index].id
	elif _data.count != entries.size() or _data.id != entries[_data.index].id:
		return "The active package table changed between actions"
	return ""

func _advance(session, creator, dialog, panel: Dictionary) -> String:
	var native: Dictionary = panel.packageChoice
	if panel.pending or panel.enabled != 15 or dialog.busy or not dialog.state.can_accept() or not dialog.available():
		return "Package choices or Configure unavailable on the isolated draft"
	var issue := _verify_rows(creator, dialog, panel, native)
	if not issue.is_empty(): return issue
	var index: int = _data.index if _step == Step.MANUAL else 0
	var choice: Dictionary = dialog.state.entries[index]
	var row: Dictionary = native.rows[index]
	if dialog.state.selected != index or dialog.state.selected_package() != choice.id:
		return "Package selection was not the expected catalog row"
	if native.selected != index or not native.clipped or row.nameVertices <= 0: return ""
	if row.clip != "checkedup": return "CX did not check the selected package row"
	var general := _step in [Step.OPEN, Step.GENERAL]
	var refs: Array = [483, 487] if general else [choice.title, choice.description]
	var help: Dictionary = native.help
	var encoded := Encoding.encode(creator.ui.text.raw({"strRef":refs[1]}), 0, true, true)
	if dialog.help_refs != refs or not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 \
			or help.list != panel.controls[6].button or help.text != panel.controls[6].text or panel.controls[5].parent != help.list \
			or not help.rail is Dictionary or help.rail.bar <= 0:
		return "Package help differs from the installed TLK or CX ownership"
	if not help.clipped or help.vertices <= 0 or not panel.controls[5].drawn: return ""
	match _step:
		Step.OPEN:
			if not _data.visits.is_empty(): _data.reopened = true
			return _click(session, dialog, "package:" + str(_data.index), ROW + _data.index, Step.MANUAL)
		Step.RECOMMENDED:
			_data.recommended = choice.id
			return _click(session, dialog, "title", 4, Step.GENERAL)
		Step.GENERAL:
			_data.merge({"generalBytes":help.inputBytes, "generalVertices":help.vertices})
			return _dismiss(session, creator, true)
	_data.visits.append({"view":_view, "role":panel.role, "model":panel.model.to_lower(),
			"scene":panel.scene, "camera":panel.camera, "panel":panel.panel, "issued":panel.issued,
			"presents":panel.presents, "id":choice.id, "index":index, "count":native.count, "enabled":panel.enabled,
			"list":native.list, "listScene":native.scene, "listCamera":native.camera, "button":row.button,
			"hasIcon":false, "image":row.image, "recipe":row.recipe, "nameText":row.nameText, "nameVertices":row.nameVertices,
			"helpTitle":refs[0], "helpDescription":refs[1], "helpScene":help.scene, "helpCamera":help.camera,
			"helpList":help.list, "text":help.text, "inputBytes":help.inputBytes, "vertices":help.vertices})
	if _data.visits.size() == 1: return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
	return _dismiss(session, creator, false)

func preparing(creator) -> bool:
	var front = creator.source_frontend
	return _step == Step.AUTOMATIC and _data.get("preparing", false) and is_instance_valid(front) \
			and front.owns(_ticket) and front.child == "packagesbutton" and front.packages_applying \
			and front.packages.busy and front.packages.view == _view and creator.package_request == _request + 2 + int(_interrupt) \
			and creator.rules.draft.packageId == _data.id

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.packages
	if _step == Step.AUTOMATIC and creator.phase == "editing": return _error(dialog.operation_status)
	if front.child != "packagesbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.wanted or front.main.visible or front.surface.visible or not dialog.modal_lease.active \
			or front.scope != creator.summary_identity():
		return "Package lost the active draft or child ticket"
	if _step != Step.AUTOMATIC and creator.rules.draft != _entry: return "Package preview mutated the draft"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 23 or panel.view != dialog.view or dialog.view <= _previous \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or state.preBrowserRetired != _previous or not panel.packageChoice is Dictionary or state.preNotice != null \
			or state.inModule or state.mainGate or panel.creation != null or front.main.presented or front.main.view > 0 \
			or not dialog.modal_lease.admits():
		return "CG_PACKAGE did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	if panel.controls.size() != 8: return "Missing CG_PACKAGE controls"
	for i in 8:
		var control: Dictionary = panel.controls[i]
		if control.slot != i: return "Incorrect CG_PACKAGE control owner"
		if i < 4 and (control.button <= 0 or control.model.to_lower() != "ctl_btn_pre_176"):
			return "Incorrect CG_PACKAGE action model"
		if i <= 4 and (control.text <= 0 or not control.drawn or not control.visible): return ""
	if _view < 0:
		if not _stale(_previous): return "Retired CG_MAIN still accepts input under Package"
		_view = dialog.view
		for slot in 5:
			if ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", _view, slot) != [66,67,127,159,160][slot]:
				return "Incorrect CG_PACKAGE caption reference"
	elif dialog.view != _view: return "Package action replaced its active owner"
	if _step == Step.AUTOMATIC: return _pending(panel, dialog)
	return _advance(session, creator, dialog, panel)

func finish(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.packages
	if _step not in [Step.CANCELLED, Step.AUTOMATIC] or front.main.view <= retired_view or not _stale(retired_view) \
			or dialog.visible or dialog.presented or dialog.view > 0 or dialog.modal_lease.active or front.packages_applying \
			or creator.phase != "editing" or creator.package_request != _request + _data.requests:
		return "Package retained an expired child or unfinished request"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	var rules = creator.rules
	var draft: Dictionary = rules.draft
	if _step == Step.CANCELLED:
		if draft != _entry or (int(panel.enabled) & (1 << 8)) != 0:
			return "Cancel changed the package or unlocked Customize"
		_data.cancelled = true
		if _interrupt: _data.interrupt.retired = true
		return _open(session, creator)
	if not front.flow.completed.packages or not front.flow.enabled.customize or (int(panel.enabled) & (1 << 8)) == 0 \
			or (int(panel.creation.encouraged) & (1 << 8)) == 0 or not draft.packageSource or draft.packageId != _data.id:
		return "Automatic Package did not complete and enable Customize"
	for key in ["classId", "raceId", "subrace", "gender", "portrait", "abilities", "lawChaos", "goodEvil"]:
		if draft.get(key) != _base.get(key): return "Automatic Package changed a prior draft choice"
	for key in ["sourceAutomaticFeats", "sourceAutomaticSpells"]:
		var saved: Dictionary = draft.get(key, {})
		if not saved.get("completed", false) or saved.get("scope") != creator.summary_identity():
			return "Missing current automatic Package receipt for " + key
	var source: Dictionary = rules.row("packages", _data.id)
	var tables := 0
	for field in ["SkillPref2DA", "FeatPref2DA", "SpellPref2DA", "Equip2DA"]:
		var table := PackageRules.resource(rules, source, field)
		if table.is_empty(): continue
		if not rules.tables.get(table, {}).get("orderedRows") is Array:
			return "Unresolved automatic Package table for " + field
		tables += 1
	var gold: Variant = PackageRules.scalar(rules, source, "Gold")
	if tables == 0 or draft.packageEquipment != PackageRules.equipment(rules, source) \
			or (gold != null and draft.get("packageGold") != (int(gold) & 0xffffffff)):
		return "Automatic Package did not use the active package catalog"
	var known := 0
	for spells in draft.known.values(): known += spells.size()
	_data.merge({"accepted":true, "stale":true, "legacyIdle":true, "prepared":true, "customize":true,
			"tables":tables, "skills":draft.skills.size(), "feats":draft.feats.size(),
			"equipment":draft.packageEquipment.size(), "known":known})
	receipt.finalView = front.main.view
	return ""
