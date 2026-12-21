extends "res://tools/alloy/chooser_school_check.gd"
## Optional continuation of the Wizard trial. The existing School test
## owns Configure, cancellation, re-entry and the first Spells presentation.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Choices = preload("res://systems/native_data/creation_associate_state.gd")
var _cancel := OS.get_environment("NWNANALOG_ALLOY_CREATION_FAMILIAR_CHECK") == "cancel"
var _entered := {}
var _generated := -1
var _initial := -1
var _edited := false
var _replacement := ""
var _book := {}

func _book_action(session, dialog) -> String:
	return _click(session, dialog, "recommendbutton", 2)

func preparing(creator) -> bool:
	if creator.phase != "spells-preparing": return super.preparing(creator)
	var front = creator.source_frontend
	return _accept and _data.picks.size() == 10 and creator.spells_request == _requests[3]+2 \
			and front.child == "package-spells" and front.spells_applying and front.spells.busy and front.owns(_ticket)

func poll(session, creator) -> String:
	if not _accept or _data.picks.size() < 10: return super.poll(session, creator)
	var front = creator.source_frontend
	var draft: Dictionary = creator.rules.draft
	var book = creator.source_spells
	if preparing(creator): return ""
	if draft.school != _data.chosen or draft.skills != _skills or draft.feats != _feats \
			or creator.spells_request != _requests[3]+2 or not book.current(creator.rules, creator.ui.text, creator.summary_identity()):
		return "Wizard lost the accepted draft before familiar admission"
	if _data.picks.size() == 10:
		if not front.spells.is_visible_in_tree() or front.spells.busy: return ""
		if front.child != "package-spells" or front.spells.view != _data.spells.view or not front.owns(_ticket) \
				or not front.spells.model.canAccept or book.receipt.completed or book.receipt.events != _events:
			return "Wizard recommendation did not leave a complete book for Familiar"
		_books = draft.known.duplicate(true)
		return _click(session, front.spells, "okbutton", 0)
	var dialog = front.associate
	if front.child != "package-associate" or front.alloy_dialog() != dialog or dialog is Control or front.associate_art != null \
			or front.surface.visible or front.spells.visible or front.spells.modal_lease.active or front.spells_applying \
			or creator.source_post.stage != 4 or not book.receipt.completed or book.receipt != creator.rules.creation_spell_selection \
			or draft.known != _books or draft.memorized.size() != 10:
		return "Wizard Spells OK did not transfer the book to CX Familiar"
	if not dialog.is_visible_in_tree() or not dialog.state.ready or dialog.generating: return ""
	var panel: Variant = session._alloy_renderer.stats().get("preBrowser")
	if not panel is Dictionary or panel.role != 31 or panel.view != dialog.view or not panel.associate is Dictionary \
			or not dialog.modal_lease.admits() or dialog.scope != front.ticket or not _stale(_data.spells.view):
		return "Familiar does not own the CX session"
	if panel.presents <= 0 or panel.issued <= 0 or not dialog.available(): return ""
	var capture: Dictionary = creator.associate_preview
	var state = dialog.state
	var native: Dictionary = panel.associate
	if dialog.summary_identity != dialog.list_identity() or not creator.associate_request_current(capture) \
			or capture.value.selection != dialog.preview_serial or capture.value.resource != state.preview().resource \
			or creator.associate_templates.get(capture.value.resource, {}).get("type") != "UTC " or native.selected != state.selected:
		return ""
	var sheet: Dictionary = native.record
	if sheet.page != 0 or sheet.titleVertices <= 0 or sheet.fields.is_empty(): return ""
	if not _data.has("familiar"):
		var prepared_books := preload("res://systems/native_data/creation_spells_validation.gd").preparations(creator.rules, book.state, book.receipt)
		if not prepared_books.ready: return "Missing familiar spell preparation inputs"
		var choices := Choices.choices(creator.rules.tables.get("hen_familiar"), 1, 1, creator.ui.text)
		if state.arcane != 1 or not choices.ready or choices.entries != state.entries or state.current_name != draft.familiarName:
			return "Wrong current familiar choices or name"
		var edit := 0
		for c in panel.controls:
			if c.slot == 3: edit = int(c.text)
		var known := 0
		var prepared := 0
		for level in 10:
			if draft.known[level] != book.state.known[level] or draft.memorized[level] != prepared_books.books[level]: return "Spell level changed at familiar admission"
			known += draft.known[level].size()
			prepared += draft.memorized[level].size()
		_book = book.receipt.duplicate(true)
		_data.spells.merge({"known":known, "memorized":prepared, "accepted":true, "stale":true, "requests":2})
		for i in state.entries.size():
			if state.entries[i].id in [draft.familiar, state.selected_id()]: continue
			var bounds: Rect2 = dialog.slot_bounds(1000+i)
			if not bounds.has_area() or dialog.pick(bounds.get_center()) != 1000+i: continue
			_initial = dialog.preview_serial
			_ticket = front.ticket.duplicate()
			_entered = draft.duplicate(true)
			_data.familiar = {"classId":draft.classId, "packageId":draft.packageId, "arcane":state.arcane,
					"role":panel.role, "model":panel.model.to_lower(), "scene":panel.scene, "camera":panel.camera,
					"panel":panel.panel, "view":dialog.view, "draws":panel.issued, "frames":panel.presents, "edit":edit,
					"list":native.list, "listScene":native.scene, "listCamera":native.camera, "count":native.count,
					"index":i, "id":state.entries[i].id, "picks":[1000+i]}
			if not session.probe_browser_click(dialog, "row:"+str(i), 1000+i): return "Missing familiar row hit"
			return ""
		return "Missing alternate familiar"
	var a: Dictionary = _data.familiar
	if not front.owns(_ticket) or dialog.view != a.view or state.selected_id() != a.id or capture.value.physicalId != a.id \
			or dialog.preview_serial <= _initial or draft.familiar != _entered.familiar or draft.familiarName != state.current_name:
		return "Familiar selection failed to rebind or committed early"
	if _generated < 0:
		var row: Dictionary = native.rows[a.index]
		if row.nameVertices <= 0: return ""
		a.merge({"button":row.button, "nameText":row.nameText, "nameVertices":row.nameVertices,
				"preview":{"initial":_initial, "serial":dialog.preview_serial, "panel":sheet.panel, "scene":sheet.scene,
				"camera":sheet.camera, "title":sheet.title, "fields":sheet.fields.size(), "portrait":sheet.portrait.size()}})
		_generated = dialog.name_revision
		if not session.probe_browser_click(dialog, "gennamebutton", 2): return "Missing familiar generation hit"
		a.generateSlot = 2
		return ""
	if not a.has("generated"):
		if dialog.name_revision <= _generated or state.current_name.is_empty() or not creator.associate_names.failure.is_empty():
			return "Familiar name worker did not complete"
		a.generated = true
		if not session.probe_browser_click(dialog, "nameeditbox", 3): return "Missing familiar name edit hit"
		a.picks.append(3)
		return ""
	if panel.focus != 3 or dialog._read(3) != state.current_name: return "Familiar editor lost focus or its active name"
	if not _edited:
		_replacement = "Fern" if state.current_name != "Fern" else "Sprig"
		Keyboard._key(session.root, KEY_A, 0, true)
		for i in _replacement.length(): Keyboard._key(session.root, KEY_UNKNOWN, _replacement.unicode_at(i))
		_edited = true
		return ""
	if draft.familiarName != _replacement: return "Familiar name did not reach the draft"
	retired_view = dialog.view
	a.edited = true
	var slot := 1 if _cancel else 0
	if not session.probe_browser_click(dialog, "cancelbutton" if _cancel else "okbutton", slot): return "Missing familiar dismissal"
	a.picks.append(slot)
	return ""

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	if not _accept: return super.finish(creator, receipt, panel)
	var front = creator.source_frontend
	var rules = creator.rules
	if not _data.has("familiar") or not _edited or front.main.view <= retired_view or front.owns(_ticket) \
			or not _stale(retired_view) or front.associate.modal_lease.active or front.associate.visible or creator.source_post.stage != 0 \
			or not creator.associate_preview.is_empty() or not creator.associate_work.wanted.is_empty() \
			or not creator.associate_name_request.is_empty() or not creator.associate_name_jobs.is_empty() \
			or front.flow.completed.packages == _cancel or front.flow.enabled.customize == _cancel or front.flow.enabled.play:
		return "Familiar retained an owner or incorrect package gate"
	var a: Dictionary = _data.familiar
	if _cancel:
		if creator.source_spells.owner != null or not creator.source_spells.receipt.is_empty() or not rules.creation_spell_selection.is_empty() \
				or not rules.draft.known.is_empty() or not rules.draft.memorized.is_empty() or not rules.creation_spell_slots.is_empty() \
				or rules.draft.familiar != _entered.familiar or rules.draft.familiarName != _replacement:
			return "Familiar Cancel retained provisional spell choices or committed a type"
	else:
		var expected := _entered.duplicate(true)
		expected.familiar = a.id
		expected.familiarName = _replacement
		if rules.draft != expected or creator.source_spells.receipt != _book or rules.creation_spell_selection != _book:
			return "Familiar OK changed the earlier book or failed to commit the selected familiar"
	receipt.finalView = front.main.view
	a.merge({"accepted":not _cancel, "cancelled":_cancel, "customize":not _cancel, "stale":true,
			"legacyIdle":true, "unchanged":true, "returnedView":receipt.finalView})
	_data.merge({"accepted":true, "unchanged":true, "stale":true, "legacyIdle":true, "returnedView":receipt.finalView})
	return ""

func retired(creator) -> String:
	var issue := super.retired(creator)
	if not issue.is_empty(): return issue
	if creator.source_spells.owner != null or not creator.associate_preview.is_empty() or not _stale(_data.spells.view):
		return "Wizard retirement kept the familiar or spell owner"
	_data.familiar.retired = true
	return ""
