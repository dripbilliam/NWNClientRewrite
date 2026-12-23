extends RefCounted
## Verify the game's completed review and the separately guarded Wizard rejoin.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Review = preload("res://systems/native_data/level_up_summary_model.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")

var _ticket: Array
var _familiar: Dictionary
var _choices: Dictionary
var _review: Dictionary

# The launcher and wire owner independently admit only the disposable Wizard.
# The in-game probe must also see its own completed Cancel and a fresh connection.
static func submit_visit(check, world, visit: Dictionary) -> bool:
	var path := str(check.session.args.report).get_file()
	var visits: Array = check.result.visits
	if OS.get_environment("NWNANALOG_ALLOY_LEVEL_SUBMIT") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") != "1" \
			or not path.begins_with("alloy-join-functional-gui39level-attributes-skills-summary-stock-submit-") \
			or not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
			or check._character != "installed:wizard.bic" or not check._same_visit(world, visit) \
			or visits.size() != 2 or not is_same(visit, visits[1]) or visit.retired != 2:
		return false
	var first: Dictionary = visits[0]
	var prior: Dictionary = first.get("levelClass", {})
	var review: Dictionary = prior.get("summary", {})
	# Each new session can begin at generation 1, including on rejoin.
	return first.connection < visit.connection and first.epoch == first.generation and visit.epoch == visit.generation \
			and prior.get("success", false) and prior.get("cancelled", false) and prior.staleRejected \
			and prior.actor == first.controlled.id and prior.token > 0 and not prior.has("submit") \
			and prior.sourceClass == 10 and prior.sourceLevel == 15 and prior.chosen == 10 \
			and review.get("success", false) and review.staleRejected and not review.submitted

static func _wizard_level(desktop) -> int:
	var classes: Variant = desktop.actor().get("replicated", {}).get("stats", {}).get("classes")
	if not classes is Array or classes.size() != 1 or classes[0].id != 10: return -1
	return int(classes[0].level)

static func submit_once(check, world, visit: Dictionary, owner, pane) -> String:
	var proof: Dictionary = visit.levelClass
	var runtime = owner.source_runtime
	var draft = runtime.source_owner
	var scope: Dictionary = owner.reply_context()
	if not submit_visit(check, world, visit) or proof.has("submit") or proof.step != "summary" \
			or proof.summary.step != "cancel" or not proof.summary.baselineProtected or proof.summary.submitted \
			or pane.view != proof.summary.view or not pane.available() or not pane.modal_lease.admits() \
			or not pane._is_button(0) or not runtime.owns() or not draft.current(pane.scope) \
			or owner.token != proof.token or owner.submitting or owner.reply_scope.pending_count() != 0 \
			or not owner.reply_scope.current(scope, owner.ui.request_serial) or scope.actorId != proof.actor \
			or owner.desktop.party.rows.is_empty() or owner.desktop.party.rows[0].id != proof.actor \
			or proof.actor != world.controlled_id or proof.sourceClass != 10 or proof.sourceLevel != 15 \
			or _wizard_level(owner.desktop) != 15:
		return "Summary OK requires a fresh, unsubmitted Wizard review after Cancel"
	var proposed: Dictionary = draft.proposal()
	var choice: Dictionary = proposed.get("proposal", {})
	if not proposed.ready or choice.classId != 10 or choice.ability != 3 or choice.hitDie != proof.summary.hitDie \
			or choice.fieldE34 != proof.summary.familiar or choice.fieldE48 != draft.associate_value.name \
			or choice.known[proof.spells.level] != proof.spells.added or choice.removed != draft.removed_delta:
		return "Wizard proposal no longer matches the reviewed choices"
	var evidence := {"classId":choice.classId, "before":_wizard_level(owner.desktop), "after":-1,
			"proposalReady":true, "clicked":false, "pending":false, "advanced":false,
			"replyRetired":false, "editorClosed":false}
	proof.submit = evidence
	proof.step = "submit"
	if not check.session.probe_browser_click(pane, "okbutton", 0): return "Summary OK missed, no retry"
	evidence.clicked = true
	proof.summary.submitted = pane.submitted
	if not pane.submitted or pane._is_button(0) or not draft.navigation.submitted or not owner.submitting \
			or owner.reply_scope.pending_count() != 1 or owner.reply_context() != scope:
		return "Summary OK did not issue one scoped pending request"
	evidence.pending = true
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		if check.session.closing or not check._same_visit(world, visit) or owner.reply_context() != scope:
			return "Wizard ownership changed while waiting for advancement"
		evidence.after = _wizard_level(owner.desktop)
		if evidence.after not in [15,16]: return "Unexpected server class while waiting for Wizard 16"
		if owner.ui.wanted:
			if draft.navigation.result_received: return "Server rejected the Summary proposal"
			if not owner.submitting or not runtime.owns() or owner.token != proof.token or not pane.submitted \
					or owner.reply_scope.pending_count() != 1:
				return "Summary submission refused or no longer pending"
			continue
		if owner.ui.source_active or owner.ui is CanvasItem or owner.ui is CanvasLayer or runtime.frontend.wanted or runtime.owns() \
				or owner.submitting or owner.token >= 0 or owner.reply_scope.is_open() \
				or owner.reply_scope.pending_count() != 0 or pane.modal_lease.active:
			return "Level request survived the server reply"
		evidence.replyRetired = true
		if evidence.after == 16:
			evidence.advanced = true
			return ""
	return "No replicated Wizard 16 after retirement" if evidence.replyRetired else "Summary reply timeout, no retry"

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
