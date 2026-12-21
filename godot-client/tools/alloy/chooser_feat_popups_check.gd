extends RefCounted
## Check the shared CG_SPELLINFO popup and the Feats-only group chooser.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const AVAILABLE := 100000
const INFO := 300000
const KNOWN := 400000
const ARROW := 100000
enum Step { HOVER, HOVERED, INFORMATION, CLOSED, FAMILY, GROUP, SELECTED, ADDED, REMOVE, REMOVED }
var _step := Step.HOVER
var _initial := {}
var _data := {}
var _parent := -1
var _role := 25
var _revision := -1
var _index := -1
var _scope := []
var _pixel := Vector2i.ZERO
var _scrolls := 0
var _blocked_before_present := false
var finished := false

func begin(dialog, receipt: Dictionary, initial: Dictionary, spells := false) -> String:
	var popup = dialog.popup
	if not is_instance_valid(popup) or popup is Control or "frame" in popup or "assets" in popup \
			or "description_label" in popup or "row_buttons" in popup or "scroll" in popup or "data_art" in popup \
			or popup.wanted or popup.modal_lease.active or not dialog.popup_identity.is_empty():
		return "Unexpected legacy or active feat popup"
	_parent = dialog.view
	_revision = dialog.revision
	_index = receipt.available.index
	_initial = initial
	if spells:
		_role = 28
		_data = receipt
		return ""
	_data = {"picks":[]}
	receipt.popups = _data
	for index in initial.available.size():
		var entry: Dictionary = initial.available[index]
		if not entry.enabled or entry.get("children", []).size() < 2: continue
		# Require an explicit selection, not the single-child default.
		var child: Dictionary = entry.children[1]
		if child.name.is_empty() or initial.known.any(func(row): return row.name == child.name): continue
		_data.merge({"family":index, "groupId":entry.id, "choice":1, "id":child.id})
		return ""
	return "No eligible multi-child feat group on the current draft"

func covered() -> bool:
	return _step in [Step.INFORMATION, Step.GROUP, Step.SELECTED]

func _click(session, owner, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(owner, tag, slot): return "Missing native feat popup hit %d" % slot
	_data.picks.append(slot)
	_step = next
	return ""

func _open(session, dialog, index: int, info: bool) -> String:
	var slot := (INFO if info else AVAILABLE + ARROW) + index
	var tag := "available:" + str(index) + (":info" if info else ":arrow")
	var at: Vector2 = dialog.bounds(tag).get_center()
	_pixel = session._alloy_renderer._pointer_pixel(at, session.root.get_final_transform(), session.root.size)
	var issue := _click(session, dialog, tag, slot, Step.INFORMATION if info else Step.GROUP)
	if not issue.is_empty(): return issue
	var popup = dialog.popup
	if not popup.wanted or not popup.is_current() or popup.information != info or popup.scope == _scope \
			or popup.scope != dialog.popup_identity or popup.entry != _initial.available[index]:
		return "Feat popup did not acquire the pressed row"
	_scope = popup.scope.duplicate()
	return ""

func modal(session, dialog) -> String:
	var popup = dialog.popup
	var info := _step == Step.INFORMATION
	var entry: Dictionary = _initial.available[_index if info else _data.family]
	if not popup.wanted or popup.information != info or popup.entry != entry or popup.scope != _scope \
			or dialog.popup_identity != _scope or dialog.view != _parent or dialog.revision != _revision \
			or dialog.model != _initial or not popup.modal_lease.admits() or dialog.available():
		return "Feat popup lost ownership or changed its covered parent"
	if not popup.presented or not popup.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var modal_state: Variant = state.preNotice
	var parent: Variant = state.preBrowser
	if not modal_state is Dictionary or modal_state.view != popup.view or modal_state.role != (26 if info else 27) \
			or modal_state.model.to_lower() != "pnl_cg_spinfo" or modal_state.scene <= 0 or modal_state.camera <= 0 \
			or modal_state.panel <= 0 or not modal_state.featPopup is Dictionary or modal_state.pending \
			or popup.view <= (_parent if info else _data.info.view) or not popup.available() or dialog.presented \
			or not parent is Dictionary or parent.view != _parent or parent.role != _role or parent.enabled != 0 \
			or state.inModule or state.mainGate:
		return "Feat information or group did not exclusively own the CX notice"
	if modal_state.presents <= 0 or modal_state.issued <= 0: return ""
	var blocked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", _parent, _pixel.x, _pixel.y)
	if not blocked is int or blocked != -1: return "CG_FEATS admitted a covered popup press"
	var controls := {}
	for control in modal_state.controls: controls[int(control.slot)] = control
	for slot in ([0,4,6] if info else [0,1,4,6]):
		if not controls.has(slot) or controls[slot].text <= 0: return "Missing feat popup control %d" % slot
		if not controls[slot].visible or not controls[slot].drawn: return ""
	var body: Dictionary = modal_state.featPopup
	if body.model.to_lower() != "ctl_cg_spinfo" or body.list != controls[6].button or body.text != controls[6].text or body.list <= 0 or body.text <= 0 \
			or body.step <= 0 or body.viewport <= 0 or not body.rail is Dictionary or body.rail.bar <= 0:
		return "Missing native feat popup text viewport or rail"
	if body.vertices <= 0 or body.lines <= 0: return ""
	var raw: String
	if info:
		raw = dialog.data_text.raw({"strRef":int(entry.description) & 0xffffffff})
		if body.final: return "CX could not load the selected information icon"
		if body.recipe < 0 or not body.resident or body.texture <= 0: return ""
		if popup.description() != raw or body.image <= 0 or body.imageParent != modal_state.panel \
				or str(body.imageModel).to_lower() != "gui_icon_0x0l" or body.icon.to_lower() != entry.icon.to_lower():
			return "Feat information lost its selected text or image"
	else:
		raw = "".join(entry.children.map(func(child): return child.name))
		var selected: int = -1 if _step == Step.GROUP else _data.choice
		if body.selectionColor != (-1 if selected < 0 else 1) or body.count != entry.children.size() or popup.selected != selected or body.selected != selected \
				or (controls[0].clip == "disabled") != (selected < 0):
			return "Group list selection disagreed with OK admission"
		if _step == Step.GROUP:
			var ok: Vector2 = popup.bounds("okbutton").get_center()
			var issue := _click(session, popup, "row:" + str(_data.choice), 1000 + _data.choice, Step.SELECTED)
			if not issue.is_empty(): return issue
			if popup.selected != _data.choice or popup.presented or popup.available() or popup.pick(ok) != -1 \
					or session.probe_browser_click(popup, "okbutton", 0):
				return "Group OK admitted a new choice before CX presentation"
			_blocked_before_present = true
			return ""
		if not _blocked_before_present: return "Missing Group presentation guard"
	var encoded := Encoding.encode(raw, 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty() or body.inputBytes != encoded.bytes.size():
		return "Native feat popup text differs from the current catalog input"
	var proof := {"view":popup.view, "role":modal_state.role, "model":modal_state.model.to_lower(),
			"scene":modal_state.scene, "camera":modal_state.camera, "panel":modal_state.panel,
			"presents":modal_state.presents, "issued":modal_state.issued, "list":body.list, "text":body.text,
			"inputBytes":body.inputBytes, "vertices":body.vertices, "lines":body.lines, "covered":true}
	if info:
		proof.merge({"image":body.image, "recipe":body.recipe, "texture":body.texture, "resident":body.resident})
		_data.info = proof
		return _click(session, popup, "closebutton", 0, Step.CLOSED)
	proof.merge({"count":body.count, "selected":body.selected, "blockedBeforePresent":_blocked_before_present})
	_data.group = proof
	return _click(session, popup, "okbutton", 0, Step.ADDED)

func _returned(session, dialog, proof: Dictionary) -> String:
	var state: Dictionary = session._alloy_renderer.stats()
	var popup = dialog.popup
	if state.preNotice != null or state.preNoticeRetired != proof.view or popup.view > 0 or popup.wanted \
			or popup.presented or popup.modal_lease.active or not dialog.popup_identity.is_empty() \
			or dialog.view != _parent or dialog.revision != _revision or not dialog.available():
		return "Feat popup retained input or changed its parent view"
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", proof.view, 0, 0)
	if not stale is String or not "Stale" in stale: return "Retired feat popup accepted input"
	proof.merge({"stale":true, "returnedView":dialog.view})
	return ""

func _reveal(session, dialog, native: Dictionary, known: bool, index: int) -> String:
	var slot := (KNOWN if known else AVAILABLE) + index
	var side := int(known)
	var box: Rect2 = dialog.slot_bounds(slot)
	var arrow: Rect2 = dialog.slot_bounds(slot + ARROW)
	if not box.has_area() or box.size.y < native.step * 0.6 or not arrow.has_area():
		var viewport: Rect2 = dialog.slot_bounds(28 + side)
		if not viewport.has_area(): return "Missing feat family list viewport"
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		var old: int = dialog._lists[side].top
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		_scrolls += 1
		if old == dialog._lists[side].top or _scrolls > native.count: return "Unable to reveal the requested feat family row"
		return ""
	var row: Dictionary = native.rows[index]
	if not native.clipped or row.nameVertices <= 0: return ""
	if not row.enabled or dialog.pick(arrow.get_center()) != slot + ARROW:
		return "Missing live add or remove arrow on the selected family"
	_scrolls = 0
	if known: return _click(session, dialog, "known:" + str(index) + ":arrow", slot + ARROW, Step.REMOVED)
	return _open(session, dialog, index, false)

func advance(session, dialog, native: Dictionary) -> String:
	var model: Dictionary = dialog.model
	if dialog.view != _parent or dialog.revision != _revision: return "Replaced the Feats owner during its popup"
	if _step != Step.ADDED and _step != Step.REMOVE and model != _initial:
		return "Feat popup changed choices outside an accepted selection"
	match _step:
		Step.HOVER:
			var row: Rect2 = dialog.slot_bounds(AVAILABLE + _index)
			if not row.has_area() or dialog.pick(row.get_center()) != AVAILABLE + _index:
				return "Missing parent row for feat information"
			var motion := InputEventMouseMotion.new()
			motion.position = row.get_center()
			motion.global_position = motion.position
			session.root.push_input(motion, true)
			_step = Step.HOVERED
		Step.HOVERED:
			if not native.available.rows[_index].infoVisible: return "Feat hover did not expose the information button"
			return _open(session, dialog, _index, true)
		Step.CLOSED:
			var issue := _returned(session, dialog, _data.info)
			if not issue.is_empty(): return issue
			_data.unchanged = true
			if _role == 28:
				finished = true
				return ""
			_step = Step.FAMILY
		Step.FAMILY:
			return _reveal(session, dialog, native.available, false, _data.family)
		Step.ADDED:
			var issue := _returned(session, dialog, _data.group)
			if not issue.is_empty(): return issue
			if model.selected != [_data.id] or model.remaining != _initial.remaining - 1 \
					or model.known.size() != _initial.known.size() + 1 or model.known.slice(0, _initial.known.size()) != _initial.known:
				return "Group OK did not add exactly the selected physical child"
			_data.removedIndex = model.known.size() - 1
			_data.afterAdd = model.remaining
			_step = Step.REMOVE
		Step.REMOVE:
			var added: Dictionary = model.known[_data.removedIndex]
			if added.id != _data.id or not added.enabled: return "Selected feat child missing from Known"
			return _reveal(session, dialog, native.known, true, _data.removedIndex)
		Step.REMOVED:
			_data.removed = true
			finished = true
	return ""
