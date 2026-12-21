extends RefCounted
## Isolated Druid draft only. No field contents or names go into the receipt.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const VALUES := ["Willow", "Grove", "38", "River\nValley"]
const TAGS := ["firstnameedit", "lastnameedit", "ageedit", "descedit"]
var retired_view := -1
var _probe := {}
var _ticket := []
var _draft := {}
var _editors := []
var _accept := false
var _next := -1
var _stage := "appearance"
var _polls := 0

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	if creator.rules.draft.classId != 3 or not receipt.appearance.cancelled or front.main.view != receipt.finalView \
			or not front.flow.enabled.customize or front.flow.enabled.play or creator.preview != null:
		return "Information requires the restored CX Appearance draft"
	_accept = receipt.has("information")
	_probe = {"previous":receipt.finalView, "picks":[8], "accept":_accept}
	receipt["informationOK" if _accept else "information"] = _probe
	receipt.erase("finalView")
	if not session.probe_browser_click(front.main, "customizebutton", 8): return "Missing Customize hit on reopen"
	_ticket = front.ticket.duplicate()
	return ""

func _pending(reason: String) -> String:
	_polls += 1
	return "CX Information pending at " + _stage + " for " + reason if _polls > 900 else ""

func _click(session, dialog, tag: String, slot: int, next: String) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Information missed " + tag
	_probe.picks.append(slot)
	_stage = next
	_polls = 0
	return ""

func _replace(session, dialog, tag: String, slot: int, value: String) -> String:
	var issue := _click(session, dialog, tag, slot, _stage)
	if not issue.is_empty(): return issue
	Keyboard._key(session.root, KEY_A, 0, true)
	for i in value.length():
		if value[i] == "\n": Keyboard._key(session.root, KEY_ENTER)
		else: Keyboard._key(session.root, KEY_UNKNOWN, value.unicode_at(i))
	if dialog._read(slot) != value: return "CX editor did not retain input at slot %d" % slot
	return ""

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var tail = creator.tail
	if not is_instance_valid(tail) or not front.owns(_ticket) or not tail.current() or tail.ticket != _ticket \
			or creator.preview != null or front.surface.visible or front.main.visible:
		return "Lost Information draft ownership or restored the Godot form"
	if not tail.failure.is_empty(): return tail.failure
	if tail.stage == "preparing": return _pending("appearance")
	if _stage == "appearance":
		var preview = tail.appearance
		if tail.stage != "appearance" or preview is Control or not preview.is_visible_in_tree(): return _pending("viewer")
		var sample: Dictionary = session._alloy_renderer.stats()
		var batch: Variant = sample.preBrowser.appearance.preview
		if not batch is Dictionary or batch.issued <= 0 or batch.revision != preview.preview_revision:
			return _pending("CX viewer")
		if preview.view <= _probe.previous or not preview.available(): return "Stale preview on reopen"
		_probe.appearance = preview.view
		return _click(session, preview, "okbutton", 0, "open")
	var dialog = tail.information
	if tail.stage != "information" or dialog == null or dialog is Control or "edits" in dialog or "assets" in dialog \
			or front.alloy_dialog() != dialog or tail.appearance.visible or tail.appearance.modal_lease.active:
		return "Godot Information still active or Appearance OK lost the CX form"
	if not dialog.failure.is_empty(): return dialog.failure
	var popup = dialog.popup
	if _stage == "deity":
		if not popup.is_visible_in_tree(): return _pending("deity popup")
	elif not dialog.is_visible_in_tree(): return _pending("admission")
	var stats: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = stats.preBrowser
	if not panel is Dictionary or panel.role != 34 or panel.view != dialog.view or panel.view <= _probe.appearance \
			or not panel.information is Dictionary or panel.appearance != null or stats.inModule or stats.mainGate \
			or stats.preBrowserRetired != _probe.appearance:
		return "Character Information did not replace Appearance"
	if dialog.view != _probe.get("view",dialog.view) or panel.panel != _probe.get("panel",panel.panel):
		return "Information changed owner during editing"
	if _stage == "deity": return _deity(session, dialog, panel, stats)
	if stats.preNotice != null or not dialog.available() or not dialog.modal_lease.admits(): return "Lost CX Information input"
	if panel.presents <= 0 or panel.issued <= 0: return _pending("draws")
	var info: Dictionary = panel.information
	var list: Dictionary = info.voices
	var state = dialog.state
	if not state.ready or info.editors.size() != 4 or list.count != state.voices.size() or list.count < 2 \
			or list.rows.size() != list.count or list.list <= 0 or list.scene <= 0 or list.camera <= 0:
		return "Missing live editor, voice or scene"
	if not list.clipped or list.selected != state.by_id.get(state.selected, -1): return _pending("voice selection")
	var documents := []
	for item in info.editors:
		if item.slot != 3 + documents.size() or item.text <= 0 or documents.has(item.text): return "Missing distinct CX document"
		documents.append(item.text)
	if not _editors.is_empty() and _editors != documents: return "CX editor was replaced under a live dialog"
	if _stage != "open" and creator.rules.draft != _draft: return "Information changed the draft before OK"
	match _stage:
		"open":
			if not _stale(_probe.appearance) or not creator.rules.draft.has("sourceTailAppearance"):
				return "Appearance OK did not release its preview and commit the draft"
			if not dialog.random_ready or dialog.pending_random >= 0: return _pending("name generator")
			_draft = creator.rules.draft.duplicate(true)
			_editors = documents
			_probe.merge({"role":panel.role,"view":dialog.view,"panel":panel.panel,"issued":panel.issued,
				"scene":panel.scene,"camera":panel.camera,"documents":documents,"voices":list.count,
				"list":list.list,"original":list.selected,"serial":dialog.random_serial,"legacyIdle":true})
			return _click(session, dialog, "randombutton", 2, "names")
		"names":
			if dialog.pending_random >= 0: return _pending("generated names")
			if dialog.random_serial <= _probe.serial or state.fields.firstName.is_empty() \
					or dialog._read(3) != state.fields.firstName or dialog._read(4) != state.fields.lastName:
				return "Name worker did not update the active CX fields"
			_probe.generated = dialog.random_serial
			for row in list.rows:
				var index := int(row.index)
				if index == list.selected: continue
				var box: Rect2 = dialog.slot_bounds(1000 + index)
				if not box.has_area() or box.size.y < list.step * 0.5 or dialog.pick(box.get_center()) != 1000 + index: continue
				if row.nameVertices <= 0: return _pending("voice glyphs")
				_next = index
				_probe.merge({"chosen":index,"voice":state.voices[index].id,"button":row.button,"glyphs":row.nameVertices})
				return _click(session, dialog, "row:" + str(index), 1000 + index, "voice")
			return "No alternate CX voice hit"
		"voice":
			var selected: Dictionary = list.rows[_next]
			var sound: Dictionary = creator.voice.last
			if state.selected != _probe.voice or list.selected != _next or selected.button != _probe.button \
					or selected.clip != "checkedup" or sound.get("voice") != _probe.voice or sound.get("code") != 0:
				return "CX selection did not request the first physical voice sample"
			if creator.voice.request_id >= 0: return _pending("sample")
			if not sound.get("played", false): return "Selected soundset did not yield a playable sample"
			_probe.sample = true
			_stage = "edit"
			return ""
		"edit":
			var index: int = _probe.picks.size() - 4
			if index < 4: return _replace(session, dialog, TAGS[index], 3 + index, VALUES[index])
			if info.biography.lines < 2 or info.biography.vertices <= 0: return _pending("biography")
			_probe.merge({"lines":info.biography.lines,"vertices":info.biography.vertices})
			return _click(session, dialog, "deitybutton", 7, "deity")
		"restore":
			if dialog.popup.wanted or not _stale(_probe.popup) or stats.preNoticeRetired != _probe.popup \
					or state.fields.deity != "Oak": return "Deity popup did not release and apply its field"
			for i in 4:
				if dialog._read(i + 3) != VALUES[i]: return "Deity changed an unrelated document"
			var result: Dictionary = state.result()
			if not result.available or result.value.firstName != VALUES[0] or result.value.lastName != VALUES[1] \
					or result.value.age != 38 or result.value.description != VALUES[3] or result.value.soundset != _probe.voice:
				return "CX documents did not match the pending Information result"
			retired_view = dialog.view
			_probe.restored = true
			return _click(session, dialog, "okbutton" if _accept else "cancelbutton", 0 if _accept else 1, "closed")
	return "Unexpected Character Information transition"

func _deity(session, dialog, panel: Dictionary, stats: Dictionary) -> String:
	var edit = dialog.popup
	var popup: Variant = stats.preNotice
	if not popup is Dictionary or popup.role != 18 or popup.view != edit.view or popup.view <= dialog.view \
			or edit.title_ref != 8156 or edit.maximum != -1 or not edit.modal_lease.admits() \
			or panel.issued != 0 or dialog.presented or edit is Control: return "Deity lacks exclusive CX ownership"
	if popup.issued <= 0: return _pending("popup draw")
	var issue := _replace(session, edit, "editbox", 3, "Oak")
	if not issue.is_empty(): return issue
	_probe.popup = popup.view
	return _click(session, edit, "okbutton", 0, "restore")

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var tail = creator.tail
	var draft: Dictionary = creator.rules.draft
	if _stage != "closed" or retired_view <= 0 or not _stale(retired_view) or front.owns(_ticket) \
			or not tail.ticket.is_empty() or not tail.stage.is_empty() or tail.information.visible \
			or tail.information.modal_lease.active or tail.information.popup.visible or tail.information.view > 0 \
			or creator.voice.request_id >= 0 or creator.voice.selected >= 0 or not tail.name_jobs.is_empty() \
			or front.main.view <= _probe.popup or front.flow.enabled.play != _accept \
			or front.flow.completed.customize != _accept or panel.information != null:
		return "Closing Information retained an owner or published the wrong draft state"
	if _accept:
		if not draft.get("sourceTailChoices", false) or draft.firstName != VALUES[0] or draft.lastName != VALUES[1] \
				or draft.age != 38 or draft.biography != VALUES[3] or draft.soundset != _probe.voice or draft.deity != "Oak":
			return "Information OK did not publish the active fields"
	elif draft != _draft: return "Information Cancel changed the appearance draft"
	receipt.finalView = front.main.view
	_probe.merge({"returnedView":front.main.view,"stale":true,"released":true,"play":_accept})
	return ""
