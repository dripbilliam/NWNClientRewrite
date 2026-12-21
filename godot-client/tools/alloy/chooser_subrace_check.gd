extends RefCounted
## Rejoin only. Exercise the real editor after the independent Race OK proof.
## Subrace OK returns directly to the same disposable draft, never to Play.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const FULL := "abcdefghijklmnopqrst"
const REFILLED := "abcdefghijklmnopqrsz"
var _draft := {}
var _ticket := []
var _scope := []
var _data := {}
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_draft = creator.rules.draft.duplicate(true)
	if front.main.view != receipt.raceView or not receipt.race.accepted or not receipt.race.subrace.stale \
			or _draft.raceId != receipt.race.id or _draft.subrace != "" or front.flow.completed.portrait:
		return "Subrace OK requires the unchanged Race result"
	if not session.probe_browser_click(front.main, "racebutton", 7) or front.child != "racebutton":
		return "Missing re-entry to Race after OK"
	_ticket = front.ticket.duplicate()
	_data = {"picks":[7], "id":receipt.race.id, "index":receipt.race.index}
	receipt.subraceOK = _data
	return ""

func _type(session, edit) -> String:
	if edit.maximum != 20 or edit.title_ref != 8185 or edit._read(3) != "" \
			or not session.probe_browser_click(edit, "editbox", 3):
		return "Missing fresh Subrace input"
	_data.limit = edit.maximum
	_data.picks.append(3)
	for i in FULL.length():
		if not edit.is_visible_in_tree() or not edit.modal_lease.admits() or edit.scope != _scope:
			return "Subrace editor lost ownership while typing"
		Keyboard._key(session.root, KEY_UNKNOWN, FULL.unicode_at(i))
	var value: String = edit._read(3)
	_data.full = value.length()
	if value != FULL: return "Subrace did not accept twenty characters"
	Keyboard._key(session.root, KEY_UNKNOWN, "u".unicode_at(0))
	value = edit._read(3)
	_data.blocked = value.length()
	if value != FULL: return "Subrace accepted a character past the limit"
	Keyboard._key(session.root, KEY_BACKSPACE)
	value = edit._read(3)
	_data.backspace = value.length()
	if value != FULL.left(19): return "Subrace did not allow Backspace at the limit"
	Keyboard._key(session.root, KEY_UNKNOWN, REFILLED.unicode_at(19))
	value = edit._read(3)
	_data.refilled = value.length()
	if value != REFILLED: return "Subrace did not accept a replacement character"
	return ""

func poll(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var race = front.race
	var edit = race.subrace
	if front.child != "racebutton" or not front.owns(_ticket) or race.scope != _ticket \
			or front.main.visible or front.surface.visible or not race.wanted or creator.rules.draft != _draft \
			or race.state.selected != _data.index or race.state.selected_race() != _data.id:
		return "Reopened Race lost its draft, ticket or selection"
	var editing := not _scope.is_empty()
	var owner = edit if editing else race
	if not owner.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	var previous: int = _data.raceView if editing else receipt.raceView
	if not panel is Dictionary or panel.view != owner.view or owner.view <= previous or state.preBrowserRetired != previous \
			or panel.role != (18 if editing else 17) or panel.panel <= 0 or panel.scene <= 0 or panel.camera <= 0 \
			or not owner.modal_lease.active or not owner.modal_lease.admits() or state.inModule or state.mainGate \
			or state.preNotice != null or front.main.view > 0 or front.main.presented:
		return "Subrace re-entry lost native ownership"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	if not editing:
		if not _stale(previous) or not panel.race is Dictionary or panel.race.selected != _data.index \
				or panel.race.rows[_data.index].clip != "checkedup" or not race.available():
			return "Subrace re-entry lost the checked native row"
		_data.merge({"raceView":race.view, "raceRole":panel.role})
		if not session.probe_browser_click(race, "subracebutton", 3) or not edit.visible or edit.scope.is_empty():
			return "Missing Subrace editor on re-entry"
		_data.picks.append(3)
		_scope = edit.scope.duplicate()
		return ""
	if edit.scope != _scope or race.subrace_scope != _scope or race.view > 0 or race.presented or race.available() \
			or panel.model.to_lower() != "pnl_util_ok" or panel.controls.size() != 4:
		return "Subrace editor did not exclusively own input"
	if not _data.has("view"):
		if not _stale(previous): return "Covered Race still accepted picks"
		_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":edit.view})
		return _type(session, edit)
	if edit.view != _data.view or edit._read(3) != REFILLED or panel.focus != 3:
		return "Typed Subrace changed before OK"
	if not panel.controls[0].drawn or not panel.controls[2].drawn or not panel.controls[3].drawn: return ""
	_data.merge({"panel":panel.panel, "scene":panel.scene, "camera":panel.camera, "issued":panel.issued,
			"presents":panel.presents, "edit":panel.controls[3].text, "message":panel.controls[2].text, "unchanged":true})
	retired_view = edit.view
	if not session.probe_browser_click(edit, "okbutton", 0) or front.owns(_ticket) \
			or not front.child.is_empty() or not front.main.visible or edit.visible or race.visible:
		return "Subrace OK did not return directly to the draft"
	_data.picks.append(0)
	return ""

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var race = front.race
	var old: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_text", retired_view, 3)
	if retired_view <= 0 or front.main.view <= retired_view or not _stale(retired_view) \
			or not old is String or "Stale" not in old or race.modal_lease.active or race.subrace.modal_lease.active \
			or race.view > 0 or race.subrace.view > 0 or not race.subrace_scope.is_empty():
		return "Subrace OK retained an expired child"
	var expected := _draft.duplicate(true)
	expected.subrace = REFILLED
	if creator.rules.draft != expected or front.current_subrace != REFILLED or front.current_race != _data.id \
			or not front.flow.completed.race or front.flow.completed.portrait or (int(panel.enabled) & (1 << 6)) == 0:
		return "Subrace OK did not update only the local draft field"
	receipt.finalView = front.main.view
	_data.merge({"accepted":true, "stale":true, "returnedView":front.main.view})
	return ""
