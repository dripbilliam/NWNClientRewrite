extends RefCounted
## Only the isolated chooser's current draft is admitted here. Keep resource
## names private. Receipts contain numeric ownership and attachment evidence.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Resources = preload("res://systems/native_data/portrait_resources.gd")
const State = preload("res://systems/native_data/portrait_chooser_state.gd")
const ROW := 1000
enum Stage { OPEN, HELD, SCROLLED, RELEASED, RESTORED, CHOSEN, MAIN }
var _stage := Stage.OPEN
var _draft := {}
var _ticket := []
var _data := {}
var _previous := -1
var _view := -1
var _at := Vector2.ZERO
var _selected := ""
var _slot := -1
var retired_view := -1

func _stale(view: int) -> bool:
	var result: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return result is String and "Stale" in result

func begin(session, creator, receipt: Dictionary) -> String:
	_draft = creator.rules.draft.duplicate(true)
	var front = creator.source_frontend
	if front.main.view != receipt.choiceView or not receipt.race.accepted or _draft.raceId != receipt.race.id \
			or not _draft.portrait.is_empty() or not front.flow.completed.race or not front.flow.enabled.portrait:
		return "Portrait requires the accepted Race draft"
	_data = {"picks":[], "visits":[], "count":creator.rules.portraits().size()}
	receipt.portrait = _data
	return _open(session, front)

func _open(session, front) -> String:
	var dialog = front.portrait
	if dialog is Control or "assets" in dialog or "cells" in dialog or "frame" in dialog or "scroll" in dialog \
			or dialog.visible or front.flow.completed.portrait or front.flow.enabled["class"] or not front.current_portrait.is_empty():
		return "Unexpected prior Portrait or Class progress"
	_previous = front.main.view
	_view = -1
	_stage = Stage.OPEN
	if not session.probe_browser_click(front.main, "portraitbutton", 6):
		return "Missing native Portrait button"
	if front.child != "portraitbutton" or front.ticket == _ticket or not front.owns(front.ticket) \
			or front.main.visible or not dialog.visible:
		return "Portrait did not acquire a fresh child ticket"
	_ticket = front.ticket.duplicate()
	_data.picks.append(6)
	return ""

func _wheel(window: Window, direction: MouseButton, held: bool) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = direction
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
		event.pressed = down
		event.position = _at
		event.global_position = _at
		window.push_input(event, true)

func _matches(dialog, item: Dictionary, base: String, size: int) -> bool:
	var lookup: Callable = dialog.portrait_catalog.has_resource
	var resref := Resources.sized(base, size, lookup)
	return not base.is_empty() and Resources.exists(resref, lookup) and item.resource.to_lower() == resref \
			and item.texture > 0 and item.part >= 0 and item.recipe >= 0

func _scroll(window: Window, dialog, native: Dictionary, slots: Array) -> String:
	var row: Dictionary = native.rows[0]
	var cell: Dictionary = slots[0]
	if dialog.state.can_accept() or not dialog.state.selected.is_empty() or native.selected != -1:
		return "A released or stale Portrait press changed selection"
	match _stage:
		Stage.OPEN:
			if dialog.state.position != 0 or cell.index != 0:
				return "Portrait opened on an unexpected row"
			if not _matches(dialog, row, cell.base, 3): return ""
			_at = dialog.slot_bounds(ROW).get_center()
			if dialog.pick(_at) != ROW: return "Missing initial CX portrait hit"
			_data.scroll = {"slot":0, "step":native.step, "button":row.button, "before":cell.index}
			Pointer._button(window, _at, true)
			_stage = Stage.HELD
		Stage.HELD:
			if dialog._held != ROW or dialog._pressed != ROW: return "Portrait did not capture a cell press"
			if row.clip != "uncheckeddown": return ""
			if native.range > 1:
				_wheel(window, MOUSE_BUTTON_WHEEL_DOWN, true)
				_stage = Stage.SCROLLED
			else:
				var outside := Vector2(2, 2)
				if dialog.pick(outside) != -1: return "No passive release point outside the portrait grid"
				_data.scroll.merge({"top":0, "after":cell.index})
				Pointer._button(window, outside, false)
				_stage = Stage.RELEASED
		Stage.SCROLLED:
			if native.top <= 0: return ""
			if row.button != _data.scroll.button or cell.index <= _data.scroll.before:
				return "CX scrolling did not rebind the same portrait cell"
			if not cell.base.is_empty():
				if not _matches(dialog, row, cell.base, 3): return ""
				if dialog.pick(_at) != ROW: return "The scrolled portrait lost its CX hit"
			elif dialog.pick(_at) != 28:
				return "Vacated portrait cell remained selectable"
			_data.scroll.merge({"top":native.top, "after":cell.index})
			Pointer._button(window, _at, false)
			_stage = Stage.RELEASED
		Stage.RELEASED:
			if dialog._held >= 0 or dialog._pressed >= 0: return "Portrait retained the obsolete cell press"
			_data.stalePress = true
			if native.top > 0: _wheel(window, MOUSE_BUTTON_WHEEL_UP, false)
			_stage = Stage.RESTORED
	return ""

func _choose(session, dialog, native: Dictionary, slots: Array) -> String:
	if native.top != 0 or dialog.state.position != 0: return ""
	if native.selected != -1 or not dialog.state.selected.is_empty() \
			or (_data.visits.is_empty() and native.rows[0].button != _data.scroll.button):
		return "Portrait did not reset its active selection or restore the original grid"
	if _data.visits.is_empty(): _data.scroll.restored = true
	else: _data.reopened = true
	for i in slots.size():
		var cell: Dictionary = slots[i]
		var row: Dictionary = native.rows[i]
		if cell.base.is_empty() or not row.enabled or cell.base == _selected: continue
		var rect: Rect2 = dialog.slot_bounds(ROW + i)
		if not rect.has_area() or rect.size.y < native.step * 0.5: continue
		if not _matches(dialog, row, cell.base, 3): return ""
		if not session.probe_browser_click(dialog, "portrait:" + str(i), ROW + i):
			return "Missing CX portrait cell pick"
		_selected = cell.base
		_slot = i
		_data.picks.append(ROW + i)
		_stage = Stage.CHOSEN
		return ""
	return "No fresh visible portrait in the active catalog"

func _dismiss(session, front, panel: Dictionary, native: Dictionary, slots: Array) -> String:
	var dialog = front.portrait
	var cell: Dictionary = slots[_slot]
	var row: Dictionary = native.rows[_slot]
	var preview: Dictionary = native.preview
	if not dialog.state.can_accept() or dialog.state.selected != _selected or cell.base != _selected or not cell.selected:
		return "Portrait click did not select the expected catalog entry"
	if native.selected != _slot or row.clip != "checkedup": return ""
	if not _matches(dialog, row, _selected, 3) or not _matches(dialog, preview, _selected, 5): return ""
	if row.index != _slot or row.model.to_lower() != "ctl_cg_mportrait" or row.button <= 0 \
			or preview.button != panel.controls[3].button or preview.parent != panel.panel \
			or preview.model.to_lower() != "ctl_cg_bigportrt":
		return "Portrait grid or preview lost the CX controls"
	var cancel: bool = _data.visits.is_empty()
	var slot := 1 if cancel else 0
	retired_view = _view
	if not session.probe_browser_click(dialog, "cancelbutton" if cancel else "okbutton", slot):
		return "Missing CX portrait dismissal hit"
	if front.owns(_ticket) or not front.child.is_empty() or dialog.visible or not front.main.visible:
		return "Portrait did not return to CG_MAIN"
	_data.picks.append(slot)
	_data.visits.append({"role":panel.role, "view":_view, "scene":panel.scene, "camera":panel.camera, "panel":panel.panel,
			"presents":panel.presents, "issued":panel.issued, "list":native.list, "gridScene":native.scene,
			"gridCamera":native.camera, "rail":native.rail.bar, "pool":native.count, "slot":_slot, "index":cell.index,
			"button":row.button, "part":row.part, "recipe":row.recipe, "texture":row.texture,
			"preview":preview.button, "previewPart":preview.part, "previewRecipe":preview.recipe,
			"previewTexture":preview.texture})
	_stage = Stage.MAIN
	return ""

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.portrait
	if _stage == Stage.MAIN or front.child != "portraitbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.wanted or front.main.visible or front.surface.visible or creator.rules.draft != _draft \
			or front.scope != creator.summary_identity() or dialog.portrait_catalog != creator.ui.catalog:
		return "Portrait lost its owner or changed the draft before OK"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 19 or panel.view != dialog.view or dialog.view <= _previous \
			or panel.model.to_lower() != "pnl_chr_portrait" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or state.preBrowserRetired != _previous or not panel.portrait is Dictionary or state.preNotice != null \
			or state.inModule or state.mainGate or panel.creation != null or front.main.presented or front.main.view > 0 \
			or not dialog.modal_lease.active or not dialog.available():
		return "CG_PORTRAIT did not exclusively replace CG_MAIN"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	if _view < 0:
		if not _stale(_previous): return "CG_MAIN admitted input under Portrait"
		_view = dialog.view
	if _view != dialog.view: return "Portrait input replaced the active grid"
	var native: Dictionary = panel.portrait
	var slots: Array = dialog.state.slots()
	if dialog.state.choices != creator.rules.portraits() or native.choices != _data.count or _data.count <= 0 \
			or native.count != mini(State.POOL, _data.count) or native.rows.size() != slots.size() or native.count != slots.size() \
			or native.model.to_lower() != "ctl_cg_portraits" or native.scene <= 0 or native.camera <= 0 or native.list <= 0 \
			or native.step != State.ROW_UNITS or native.range != State.scroll_range(_data.count) \
			or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Invalid native portrait grid or active catalog choices"
	if not native.clipped or native.top != dialog.state.position: return ""
	if not panel.controls[0].drawn or not panel.controls[1].drawn: return ""
	if _stage == Stage.CHOSEN: return _dismiss(session, front, panel, native, slots)
	if _data.visits.is_empty() and _stage != Stage.RESTORED:
		return _scroll(session.root, dialog, native, slots)
	return _choose(session, dialog, native, slots)

func finish(session, creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.portrait
	if _stage != Stage.MAIN or front.main.view <= retired_view or not _stale(retired_view) \
			or dialog.visible or dialog.presented or dialog.view > 0 or dialog.modal_lease.active:
		return "Portrait retained an expired child view"
	var visit: Dictionary = _data.visits.back()
	visit.returnedView = front.main.view
	var parts: Array = panel.creation.record.portrait
	if _data.visits.size() == 1:
		if creator.rules.draft != _draft or not parts.is_empty() or not front.current_portrait.is_empty():
			return "Portrait Cancel changed the local draft or its summary"
		_data.cancelled = true
		return _open(session, front)
	var expected := _draft.duplicate(true)
	expected.portrait = _selected
	var lookup: Callable = creator.ui.catalog.has_resource
	var resource := Resources.sized(_selected, 4, lookup)
	if creator.rules.draft != expected or front.current_portrait != _selected or not Resources.exists(resource, lookup) \
			or front.summary_model.portrait != resource or not front.flow.completed.portrait \
			or not front.flow.enabled["class"] or (int(panel.enabled) & (1 << 3)) == 0:
		return "Portrait OK did not apply the selected portrait and enable Class"
	# BeginRecord checks each changed CX part against this exact resource.
	if parts.is_empty(): return "The accepted portrait was absent from the CX draft summary"
	var summary := []
	for part in parts:
		if part.part < 0: return "Invalid portrait part in CG_MAIN"
		if part.recipe < 0: return ""
		summary.append({"part":part.part, "recipe":part.recipe})
	_data.merge({"accepted":true, "stale":true, "classEnabled":true, "legacyIdle":true, "summary":summary})
	receipt.finalView = front.main.view
	return ""
