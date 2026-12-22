extends RefCounted
## Verify the game's completed review without creating or sending a proposal.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Review = preload("res://systems/native_data/level_up_summary_model.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")

var _ticket: Array
var _familiar: Dictionary
var _choices: Dictionary
var _review: Dictionary

func begin(session, associate, draft, evidence: Dictionary) -> String:
	_familiar = associate.state.commit()
	_choices = draft.private_draft()
	if not evidence.nameEdited or not _familiar.ready or _familiar.field != "familiar" or _familiar.id != evidence.id \
			or _familiar.name != associate._read(3) or not associate._is_button(0):
		return "Familiar edit is not ready for private review"
	_choices.receivedFields.fieldE34 = _familiar.id
	_choices.receivedFields.fieldE48 = _familiar.name
	if not session.probe_browser_click(associate, "okbutton", 0): return "Level Associate OK missed"
	if draft.navigation.stage != "summary" or draft.associate_value != _familiar or draft.private_draft() != _choices \
			or not draft.associate_jobs.scope.is_empty() or associate.is_current():
		return "Associate did not retire into the chosen Wizard review"
	_ticket = draft.frontend.ticket.duplicate()
	evidence.accepted = true
	evidence.step = "accepted"
	return ""

func matches(draft, pane) -> bool:
	return pane.scope == _ticket and draft.current(_ticket) and draft.associate_value == _familiar \
			and draft.private_draft() == _choices and not draft.navigation.submitted and not pane.submitted

func _check_review(pane) -> bool:
	var runtime = pane._creator.source_runtime
	var draft = runtime.source_owner
	var ticket: Array = draft.navigation.ticket
	var source: Dictionary = draft.finalization_snapshot(ticket)
	var application: Dictionary = runtime.read_module_context()
	var finalized: Dictionary = draft.finalization
	# Check the existing die and its module context. Never roll a second time.
	if not finalized.get("ready", false) or finalized.serverAcknowledged or finalized.hitDie <= 0 or not source.ready \
			or not runtime.hit_die_owner.current(ticket, source, runtime.tables, application) \
			or not draft.spells.current(runtime.tables): return false
	_review = Review.compose(draft.received, source, draft.skills.ranks, runtime.primary_feats(),
			draft.spells.state.known, finalized.hitDie, application.hideHitPointGain, runtime.tables, runtime.text)
	return _review == finalized and finalized.summary == pane.summary

func advance(session, pane, draw: Dictionary, controls: Dictionary, evidence: Dictionary) -> String:
	var panel: Dictionary = draw.levelPanel
	var body: Dictionary = panel.summary
	if "scroll" in pane or "body" in pane or "buttons" in pane or not controls.has_all([0, 1, 4, 6]) \
			or not pane.modal_lease.active or not pane.modal_lease.admits() or not pane.bounds("cg_lvlup_summary").has_area() \
			or panel.enabled != (3 if pane.content_ready else 2):
		return "Missing native Level Summary controls or exclusive modal"
	var order = session.gameplay_ui.modal_order
	if order != pane._front.modal_order or not order.has_live_top() or not order.admits(pane.modal_lease.ticket):
		return "Level Summary did not own the gameplay input gate"
	if not pane.content_ready: return ""
	var box: Rect2 = pane.bounds("editbox")
	if not box.has_area() or body.scene <= 0 or body.camera <= 0 or body.list <= 0 or body.text <= 0 \
			or body.list != controls[6].button or body.text != controls[6].text or body.rail.bar <= 0 \
			or controls[4].text <= 0 or controls[0].button <= 0 or controls[1].button <= 0:
		return "Detached Level Summary document, scrollbar or action"
	if not controls[0].drawn or not controls[1].drawn or not controls[6].drawn \
			or not body.clipped or body.lines <= 0 or body.vertices <= 0: return ""
	var point := box.get_center()
	if evidence.step == "opening":
		if not _check_review(pane): return "Summary differs from the accepted finalization"
		var ref: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", pane.view, 4)
		if ref != 6373 or panel.model.to_lower() != "pnl_lvlup_sum" or body.model.to_lower() != "ctl_lvlup_sum" \
				or pane.pick(point) != 28: return "Missing the installed Level Summary panel or body hit"
		for slot in [0,1]:
			if controls[slot].model.to_lower() != "ctl_btn_pre_176" or pane.pick(pane.slot_bounds(slot).get_center()) != slot \
					or ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", pane.view, slot) != 66 + slot:
				return "Missing installed Level Summary action"
		var title := Encoding.encode(pane.text_owner.raw({"strRef":ref}), 0, true, true)
		var content := Encoding.encode(_review.summary, 0, true, true)
		if not title.ready or title.bytes.is_empty() or title.bytes.size() != panel.titleBytes \
				or not content.ready or content.bytes.is_empty() or content.bytes.size() != body.inputBytes \
				or body.top != 0 or body.viewport <= 0 or body.step <= 0:
			return "Level Summary title, body bytes or initial position changed"
		evidence.merge({"role":panel.role, "modal":true, "covered":true, "titleRef":ref, "familiar":_familiar.id,
				"hitDie":_review.hitDie, "serverAcknowledged":_review.serverAcknowledged, "submitted":pane.submitted,
				"inputBytes":body.inputBytes, "lines":body.lines, "vertices":body.vertices, "total":body.total,
				"viewport":body.viewport, "scrollable":body.total > body.viewport, "text":body.text, "list":body.list})
	if body.text != evidence.text or body.list != evidence.list or body.inputBytes != evidence.inputBytes \
			or pane.summary != _review.summary or body.total != evidence.total or body.viewport != evidence.viewport:
		return "Level Summary replaced the active read-only document"
	match evidence.step:
		"opening":
			evidence.step = "down"
			for down in [true,false]: Pointer._button(session.root, point, down, MOUSE_BUTTON_WHEEL_DOWN)
		"down":
			if body.top != pane._lists[0].top: return ""
			if (body.top > 0) != evidence.scrollable: return "Level Summary wheel did not respect the native viewport"
			evidence.top = body.top
			evidence.step = "up"
			for down in [true,false]: Pointer._button(session.root, point, down, MOUSE_BUTTON_WHEEL_UP)
		"up":
			if body.top != 0 or pane._lists[0].top != 0: return ""
			evidence.returnedTop = body.top
			evidence.baselineProtected = true
			evidence.step = "cancel"
		_: return "Unexpected Level Summary step"
	return ""
