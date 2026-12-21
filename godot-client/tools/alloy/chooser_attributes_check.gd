extends RefCounted
## CG_ATTRIBUTES edits the current local draft on press. Cancel keeps these
## edits but must not complete the step. Only the zero-point OK advances it.
const Ability = preload("res://systems/native_data/creation_ability_rules.gd")
const Labels = preload("res://systems/native_data/creation_attributes_text.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
enum Step { OPEN, DENIED, LABEL, HELD, REPAY, RAISED, REFUNDED, GENERAL, NUMBER, RECOMMENDED, MAIN }
var _step := Step.OPEN
var _ticket := []
var _data := {}
var _initial := {}
var _draft := {}
var _expected := {}
var _index := -1
var _tag := ""
var _previous := -1
var _view := -1
var _at := Vector2.ZERO
var _prefix := ""
var _cost := ""
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing native Abilities hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	_draft = creator.rules.draft.duplicate(true)
	_initial = creator.attribute_source_model(creator.summary_identity())
	if front.main.view != receipt.alignmentView or not receipt.alignment.accepted or not front.flow.completed.align \
			or not front.flow.enabled.abilities or not _initial.ready or _initial.classId != _draft.classId:
		return "Abilities requires the current aligned draft and its point pool"
	for i in Ability.KEYS.size():
		if i != _initial.primary and _initial.raw[i] < _initial.limits.BASE_ABILITY_MAX \
				and _initial.points > _initial.costs[i] + Ability.cost(creator.rules.tables, _initial.raw[i] + 1) \
				and _initial.raw[i] >= _initial.limits.BASE_ABILITY_MIN and _initial.raw[i] + 2 <= _initial.limits.BASE_ABILITY_MAX:
			_index = i
			break
	if _index < 0: return "No eligible ability for a reversible edit"
	_tag = Ability.KEYS[_index].to_lower()
	_expected = _draft.duplicate(true)
	_data = {"classId":_draft.classId, "index":_index, "raw":_initial.raw[_index], "points":_initial.points,
			"cost":_initial.costs[_index], "picks":[], "visits":[]}
	receipt.attributes = _data
	return _open(session, front)

func _open(session, front) -> String:
	var dialog = front.attributes
	if dialog is Control or "assets" in dialog or "buttons" in dialog or "frame" in dialog or "help" in dialog \
			or dialog.visible or front.flow.completed.abilities or front.flow.enabled.packages:
		return "Unexpected Abilities owner or prior progress"
	_previous = front.main.view
	_view = -1
	var issue := _click(session, front.main, "abilitiesbutton", 1, Step.OPEN)
	if not issue.is_empty(): return issue
	if front.child != "abilitiesbutton" or not front.owns(front.ticket) or front.ticket == _ticket \
			or not dialog.visible or front.main.visible:
		return "Abilities did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	return ""

func _held(session, creator, dialog) -> String:
	var key: String = Ability.KEYS[_index]
	var raw: int = creator.rules.draft.abilities[key]
	var count: int = raw - _data.raw
	var spent: int = _data.points - creator.rules.point_balance()
	var total := 0
	for score in range(_data.raw, raw): total += Ability.cost(creator.rules.tables, score)
	_expected.abilities[key] = raw
	if dialog.view != _view or not dialog.repeat_clock.active or dialog.repeat_slot != 21 + _index \
			or creator.rules.draft != _expected or count < 1 or spent != total:
		return "Held ability arrow lost ownership or spent the wrong price"
	if count == 1: return ""
	Pointer._button(session.root, _at, false)
	if dialog.repeat_clock.active or dialog.repeat_slot >= 0 or dialog._held >= 0 or dialog._pressed >= 0 \
			or creator.rules.draft != _expected or creator.rules.point_balance() != _data.points - spent:
		return "Releasing the repeated ability arrow did not stop it cleanly"
	_data.repeat = {"count":count, "spent":spent, "refunds":[], "released":true}
	_step = Step.REPAY
	return ""

func _arrow(session, creator, dialog, up: bool, hold := false) -> String:
	var slot := (21 if up else 15) + _index
	var box: Rect2 = dialog.bounds(_tag + ("upbutton" if up else "downbutton"))
	if not box.has_area() or dialog.pick(box.get_center()) != slot: return "Missing CX ability arrow"
	var key: String = Ability.KEYS[_index]
	var old: int = _expected.abilities[key]
	var price := Ability.cost(creator.rules.tables, old if up else old - 1)
	var before: int = creator.rules.point_balance()
	_at = box.get_center()
	Pointer._button(session.root, _at, true)
	_expected.abilities[key] = old + (1 if up else -1)
	var pool: int = creator.rules.point_balance()
	if not dialog.repeat_clock.active or dialog.repeat_slot != slot or creator.rules.draft != _expected \
			or pool != before + (-price if up else price):
		return "The ability arrow failed to apply one press at the current point cost"
	_data.picks.append(slot)
	if hold:
		_step = Step.HELD
		return ""
	Pointer._button(session.root, _at, false)
	if dialog.repeat_clock.active or dialog._held >= 0 or dialog._pressed >= 0 \
			or creator.rules.draft != _expected or creator.rules.point_balance() != pool:
		return "Ability arrow release retained input or changed the score"
	if _step == Step.REPAY and not up:
		_data.repeat.refunds.append(pool - before)
	else:
		_step = Step.RAISED if up else Step.REFUNDED
	return ""

func _dismiss(session, front, cancel: bool) -> String:
	retired_view = _view
	var issue := _click(session, front.attributes, "cancelbutton" if cancel else "okbutton", 1 if cancel else 0, Step.MAIN)
	if not issue.is_empty(): return issue
	if not front.child.is_empty() or front.owns(_ticket) or front.attributes.visible or not front.main.visible:
		return "Abilities did not return directly to CG_MAIN"
	return ""

func _verify_rows(panel: Dictionary, controls: Dictionary, model: Dictionary) -> String:
	var native: Dictionary = panel.attributes
	var backing: Dictionary = controls[3]
	if backing.button <= 0 or backing.parent != panel.panel or backing.model.to_lower() != "ctl_cg_lstbxat" \
			or native.points != str(model.points) or native["values"].size() != 6 \
			or (int(panel.enabled) & 7) != (7 if model.points == 0 else 6) \
			or (controls[0].clip == "disabled") != (model.points != 0):
		return "Abilities lost its backing, point pool or OK gate"
	for slot in [7, 27]:
		if controls[slot].button <= 0 or controls[slot].model.to_lower() != "ctl_cg_numbox3" \
				or controls[slot].parent != backing.button:
			return "Missing ability point or cost model"
	for i in 6:
		var row: Dictionary = controls[9 + i]
		var number: Dictionary = controls[32 + i]
		var down: Dictionary = controls[15 + i]
		var up: Dictionary = controls[21 + i]
		if row.button <= 0 or row.model.to_lower() != "ctl_cg_btn_att" or row.parent != panel.panel \
				or number.parent != row.button or native["values"][i] != Labels.score(model, i) \
				or down.model.to_lower() != "ctl_cg_btn_skdn" or up.model.to_lower() != "ctl_cg_btn_skup" \
				or down.parent != row.button or up.parent != row.button:
			return "Missing CX ability row, arrows or effective score"
	return ""

func _advance(session, creator, panel: Dictionary, controls: Dictionary, model: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.attributes
	var native: Dictionary = panel.attributes
	var help: Dictionary = native.help
	var general := _step in [Step.OPEN, Step.DENIED, Step.GENERAL]
	var index := 6 if general else _index
	var refs: Array = Labels.HELP[index]
	if _step != Step.RECOMMENDED:
		_prefix = "" if general else Labels.prefix(model, index, creator.ui.text)
		_cost = ("0" if _step == Step.GENERAL else "") if general else str(model.costs[index])
	var body: String = _prefix + creator.ui.text.raw({"strRef":refs[1]})
	var encoded := Encoding.encode(body, 0, true, true)
	if dialog.help_refs != refs or dialog.help_prefix != _prefix or native.cost != _cost or not encoded.ready \
			or body.is_empty() or help.inputBytes != encoded.bytes.size() or help.model.to_lower() != "ctl_cg_help" \
			or help.list <= 0 or help.text <= 0 or help.scene <= 0 or help.camera <= 0 or not help.rail is Dictionary \
			or help.rail.bar <= 0 or help.list != controls[6].button or help.text != controls[6].text or controls[5].parent != help.list:
		return "Ability help and cost did not follow the selected source score"
	if not help.clipped or help.lines <= 0 or help.vertices <= 0: return ""
	match _step:
		Step.OPEN:
			if _data.visits.is_empty():
				if model != _initial or model.points <= 0: return "Unexpected initial ability allocation"
				return _click(session, dialog, "okbutton", 0, Step.DENIED)
			if model.points != _data.remaining or model.raw[_index] != _data.raised:
				return "Reopening Abilities lost the live allocation"
			_data.reopened = true
			return _arrow(session, creator, dialog, false)
		Step.DENIED:
			if model != _initial or dialog._held >= 0: return "Disabled OK changed the allocation or retained input"
			_data.disabledDenied = true
			return _click(session, dialog, _tag + "label", 9 + _index, Step.LABEL)
		Step.LABEL:
			return _arrow(session, creator, dialog, true, true)
		Step.REPAY:
			if _data.repeat.refunds.size() < _data.repeat.count:
				return _arrow(session, creator, dialog, false)
			if model != _initial: return "Refunds after held input did not restore the ability allocation"
			_data.repeat.restored = true
			return _arrow(session, creator, dialog, true)
		Step.RAISED:
			_data.merge({"raised":model.raw[_index], "remaining":model.points, "edited":true})
		Step.REFUNDED:
			if model != _initial: return "Refund did not restore the initial ability allocation"
			_data.merge({"refunded":model.points, "restored":model.raw[_index]})
			return _click(session, dialog, "title", 4, Step.GENERAL)
		Step.GENERAL:
			_data.generalBytes = help.inputBytes
			return _click(session, dialog, _tag + "edit", 32 + _index, Step.NUMBER)
		Step.NUMBER:
			_expected.abilities = _initial.recommended.duplicate()
			return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)
		Step.RECOMMENDED:
			if model.points != 0 or creator.rules.draft.abilities != _initial.recommended:
				return "Recommend did not spend the pool on the active class's ability values"
			_data.merge({"recommended":true, "helpRetained":true})
	_data.visits.append({"view":_view, "role":panel.role, "scene":panel.scene, "camera":panel.camera,
			"panel":panel.panel, "presents":panel.presents, "issued":panel.issued, "enabled":panel.enabled,
			"button":controls[9 + _index].button, "pointsText":controls[7].text, "costText":controls[27].text,
			"valueText":controls[32 + _index].text, "helpTitle":refs[0], "helpDescription":refs[1],
			"helpScene":help.scene, "helpCamera":help.camera, "helpList":help.list, "text":help.text,
			"vertices":help.vertices, "inputBytes":help.inputBytes})
	return _dismiss(session, front, _step == Step.RAISED)

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.attributes
	if _step == Step.MAIN or front.child != "abilitiesbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.wanted or front.main.visible or front.surface.visible or not dialog.modal_lease.active \
			or front.scope != creator.summary_identity():
		return "Abilities lost its owner or changed an unexpected draft field"
	if _step == Step.HELD: return _held(session, creator, dialog)
	if creator.rules.draft != _expected: return "Unexpected draft change during Abilities"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 22 or panel.view != dialog.view or dialog.view <= _previous \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or state.preBrowserRetired != _previous or not panel.attributes is Dictionary or state.preNotice != null \
			or state.inModule or state.mainGate or panel.creation != null or front.main.presented or front.main.view > 0 \
			or not dialog.available() or not dialog.modal_lease.admits():
		return "CG_ATTRIBUTES did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	if _view < 0:
		if not _stale(_previous): return "Retired CG_MAIN still accepts input under Abilities"
		_view = dialog.view
	elif dialog.view != _view: return "Ability edit replaced its active owner"
	var model: Dictionary = creator.attribute_source_model(creator.summary_identity())
	if not model.ready or model != dialog.model or dialog.repeat_clock.active:
		return "Abilities retained a repeat or lost the current allocation"
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	for slot in [0,1,2,3,4,5,6,7,27,28,30] + range(9,27) + range(32,38):
		if not controls.has(slot): return "Missing CG_ATTRIBUTES control %d" % slot
		var control: Dictionary = controls[slot]
		if slot == 3 or (slot >= 15 and slot <= 26): continue
		if control.text <= 0: return "Missing CG_ATTRIBUTES text %d" % slot
		if slot == 27 and _step in [Step.OPEN, Step.DENIED]: continue
		if not control.drawn or not control.visible: return ""
	var issue := _verify_rows(panel, controls, model)
	if not issue.is_empty(): return issue
	return _advance(session, creator, panel, controls, model)

func finish(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.attributes
	if _step != Step.MAIN or front.main.view <= retired_view or not _stale(retired_view) or dialog.repeat_clock.active \
			or dialog.visible or dialog.presented or dialog.view > 0 or dialog.modal_lease.active or creator.rules.draft != _expected:
		return "Abilities retained an expired child view or changed its allocation on dismissal"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	if _data.visits.size() == 1:
		if creator.rules.point_balance() != _data.remaining or (int(panel.enabled) & (1 << 5)) != 0:
			return "Cancel lost the point balance or unlocked Packages"
		_data.merge({"cancelled":true, "retained":true})
		return _open(session, front)
	if creator.rules.point_balance() != 0 or not front.flow.completed.abilities or not front.flow.enabled.packages \
			or (int(panel.enabled) & (1 << 5)) == 0 or (int(panel.creation.encouraged) & (1 << 5)) == 0:
		return "Abilities OK did not complete the allocation and enable Packages"
	var scores: Dictionary = creator.rules.abilities()
	for key in Ability.KEYS:
		var stat: String = key.to_lower() + "stat"
		if front.summary_model.labels[stat].text != str(scores[key]):
			return "CG_MAIN does not contain the accepted ability scores"
	_data.merge({"accepted":true, "stale":true, "legacyIdle":true, "packages":true})
	receipt.finalView = front.main.view
	return ""
