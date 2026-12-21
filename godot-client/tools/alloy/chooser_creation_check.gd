extends RefCounted
## Isolated PRE_PLAYMOD trial. Only New and Cancel are input targets.
## Never change a draft field, submit the draft or export a character.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
var _ticket := []
var _source := {}
var _generation := -1
var _cancelled := false
var _scrolls := 0

func begin(session, lobby, chooser, proof: Dictionary) -> String:
	var creator = session.gameplay_ui.creator
	if creator.phase != "closed" or creator.view != null or not session.pending_creator.is_empty() \
			or not lobby.state.get("canCreate", false) or not session.creation_entry_current(proof.connection):
		return "New Character is unavailable for the current selection"
	_ticket = lobby.native_preview.accepted.duplicate()
	_source = lobby.selected_local_row().nativeFile.duplicate()
	proof.creation = {"draft":creator.draft_scope + 1, "picks":[0]}
	if not session.probe_browser_click(chooser, "newcharbutton", 0):
		return "CX New Character did not own the click"
	if chooser.visible or creator.phase == "closed" or creator.draft_scope != proof.creation.draft:
		return "New Character did not start exactly one draft"
	return ""

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _return_to_chooser(session, lobby, chooser, creator, proof: Dictionary) -> String:
	var receipt: Dictionary = proof.creation
	var front = creator.source_frontend
	if creator.phase != "closed" or creator.draft_scope <= receipt.draft or not creator.source_entered.is_empty() \
			or front.wanted or front.main.visible:
		return "Cancel retained the creation draft"
	if lobby.state.get("creating", true) or not lobby.can_select() or not chooser.is_visible_in_tree(): return ""
	if not chooser.is_current() or chooser.view <= receipt.view or not chooser.automatic_selection.is_empty() \
			or not chooser.show_pregenerated or chooser.row_keys.find(_ticket[1]) != proof.index \
			or front.main.view > 0 or front.main.presented:
		return "Cancel did not restore the original character selection"
	var reader = lobby.native_preview
	if not reader.error.is_empty() or reader.wanted != _ticket: return "Cancel changed the preview request"
	if reader.accepted.is_empty(): return ""
	if reader.accepted != _ticket or reader.value.is_empty(): return "Cancel changed the installed BIC preview"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.view != chooser.view or panel.role != 13 or panel.issued <= 0 \
			or state.preBrowserRetired != receipt.view or not _stale(receipt.view) or panel.creation != null:
		return "CG_MAIN was not retired on return to PRE_PLAYMOD"
	var native: Dictionary = panel.chooser
	if native.page != 0 or native.selected != proof.index or native.rows.size() != proof.count:
		return "Restored PRE_PLAYMOD selected a different row"
	# A new chooser need not retain the retired list's scroll position.
	var row: Rect2 = chooser.slot_bounds(proof.slot)
	if not row.has_area() or row.size.y < minf(10.0, native.step):
		var box: Rect2 = chooser.slot_bounds(28)
		if not box.has_area() or _scrolls >= proof.count: return "Restored chooser lost the selected row"
		var wheel := MOUSE_BUTTON_WHEEL_UP if proof.index * native.step < native.top else MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]: Pointer._button(session.root, box.get_center(), down, wheel)
		_scrolls += 1
		return ""
	var selected: Dictionary = native.rows[proof.index]
	if selected.clip != "checkedup" or selected.button <= 0 or chooser.pick(row.get_center()) != proof.slot:
		return "Restored chooser lost the selected native hit"
	if selected.nameVertices <= 0 or selected.captionVertices <= 0 or selected.recipe < 0: return ""
	var work = chooser.projection_work
	var scope := [lobby.connection, chooser.data_epoch, _ticket[1], chooser.interaction_epoch, _ticket]
	if work.wanted.size() != 3 or work.wanted[0] != scope or work.wanted[1] != chooser.text_owner.revision \
			or work.task >= 0 or not work.pending.is_empty() or not chooser.record_projection.get("ready", false) \
			or not native.record is Dictionary or native.record.page != 0 or native.record.details.vertices <= 0: return ""
	receipt.merge({"returnedView":chooser.view, "stale":true, "restored":true, "unchanged":true})
	return ""

func _release_outside(window: Window, main, box: Rect2) -> String:
	# Release over a passive hit only, never over Play or a draft control.
	var area := window.get_visible_rect().grow(-4.0)
	for point: Vector2 in [area.position, area.end, Vector2(area.end.x, area.position.y), Vector2(area.position.x, area.end.y)]:
		if box.has_point(point) or main.pick(point) not in [-1, 11, 12, 13, 65]: continue
		var event := InputEventMouseMotion.new()
		event.position = point
		event.global_position = point
		event.relative = point - box.get_center()
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
		window.push_input(event, true)
		Pointer._button(window, point, false)
		if main._held != -1 or main._pressed != -1 or not main.visible:
			return "Releasing outside Cancel retained a press or closed the draft"
		return ""
	return "No passive release point outside Cancel"

func poll(session, lobby, chooser, proof: Dictionary) -> String:
	var creator = session.gameplay_ui.creator
	var receipt: Dictionary = proof.creation
	var ack: Variant = lobby.state.get("selectionAck")
	if is_instance_valid(session.world) or creator.view != null or not ack is Dictionary \
			or ack.connection != proof.connection or ack.key != _ticket[1] or ack.requestId != proof.requestId \
			or lobby.native_serial != proof.requestId or not lobby.native_selection.is_empty() \
			or lobby.selected_local_row().get("nativeFile") != _source or not lobby.delete_lease.is_empty():
		return "New Character changed the pregame admission or existing local file"
	if _cancelled: return _return_to_chooser(session, lobby, chooser, creator, proof)
	if creator.connection != proof.connection or creator.draft_scope != receipt.draft or chooser.visible \
			or creator.phase not in ["loading", "editing"] or creator.build_task >= 0:
		return "Unexpected creation draft transition before Cancel"
	if not lobby.state.get("creating", false) or creator.phase != "editing": return ""
	var front = creator.source_frontend
	if not is_instance_valid(front) or not front.wanted or not front.main.is_visible_in_tree(): return ""
	var main = front.main
	if main is Control or main.summary_view != null or not front.child.is_empty() or creator.source_fallback \
			or creator.source_entered != creator.summary_identity() or front.scope != creator.source_entered \
			or main.scope != front.scope or main.summary_index != 0:
		return "CG_MAIN did not own the active creation draft"
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 15 or panel.view != main.view or main.view <= proof.confirm.view \
			or panel.model.to_lower() != "pnl_chr_genm" or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
			or not panel.creation is Dictionary or state.preNotice != null or state.preBrowserRetired != proof.view \
			or chooser.view > 0 or chooser.presented or state.inModule or state.mainGate:
		receipt.ownership = {"main":main.view, "presented":main.presented, "current":main.is_current(),
			"retired":state.preBrowserRetired, "notice":state.preNotice != null, "module":state.inModule,
			"gate":state.mainGate, "chooser":chooser.view, "chooserPresented":chooser.presented}
		if panel is Dictionary:
			for field in ["role", "view", "model", "scene", "camera", "panel", "issued", "presents"]:
				receipt.ownership[field] = panel.get(field)
		return "CG_MAIN did not replace the retired chooser"
	if panel.issued <= 0 or panel.presents <= 0 or not panel.creation.record is Dictionary: return ""
	var record: Dictionary = panel.creation.record
	if record.page != 0 or record.panel <= 0 or record.body <= 0 or record.title <= 0 or record.parent != panel.panel \
			or record.icons.size() != 6 or record.fields.size() != 25 or record.tabs.size() != 4:
		return "CG_MAIN did not attach its creation summary"
	if (int(panel.enabled) & (1 << 2)) == 0 or (int(panel.enabled) & (1 << 4)) != 0:
		return "Expected enabled Cancel and disabled Play for an untouched draft"
	var cancel: Dictionary = panel.controls[2]
	var play: Dictionary = panel.controls[4]
	for control in [cancel, play]:
		if control.button <= 0 or control.model.to_lower() != "ctl_btn_pre_118" or control.parent != panel.panel:
			return "Missing CG_MAIN Cancel or Play control"
		if not control.drawn or not control.visible: return ""
	if cancel.slot != 2 or play.slot != 4 or play.clip != "disabled": return "Unexpected CG_MAIN control state"
	var box: Rect2 = main.slot_bounds(2)
	if not box.has_area() or main.pick(box.get_center()) != 2: return "Missing native Cancel hit"
	if not receipt.has("view"):
		if not _stale(proof.view): return "Retired chooser accepted input during creation"
		_generation = front.generation
		receipt.merge({"view":main.view, "role":panel.role, "model":panel.model.to_lower(), "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "presents":panel.presents, "issued":panel.issued,
				"legacyIdle":true, "staleChooser":true, "playDisabled":true,
				"record":{"panel":record.panel, "body":record.body, "title":record.title,
					"icons":record.icons.size(), "fields":record.fields.size()}})
		Pointer._button(session.root, box.get_center(), true)
		receipt.picks.append(2)
		return ""
	if main.view != receipt.view or front.generation != _generation or panel.panel != receipt.panel:
		return "Cancel press changed creation ownership"
	if not receipt.get("outside", false):
		if main._held != 2 or main._pressed != 2:
			receipt.capture = [main._held, main._pressed, main.presented, main._blocked(), main._covered(), main.record.revision]
			return "Cancel did not capture the real press"
		if cancel.clip != "down": return ""
		var issue := _release_outside(session.root, main, box)
		if issue.is_empty(): receipt.outside = true
		return issue
	if main._held >= 0 or main._pressed >= 0 or cancel.clip == "down": return ""
	if not session.probe_browser_click(main, "cancelbutton", 2): return "CX Cancel did not own the click"
	receipt.picks.append(2)
	_cancelled = true
	return ""
