extends RefCounted
## Exercise Level Up through the regular sheet hotkey and CX hits. Only the isolated
## second Wizard visit can request Summary OK. Every other route must Cancel.
const Summary = preload("res://tools/alloy/level_summary_check.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const PAGES := {"class":20, "attributes":22, "skills":24, "feats":25, "spells":28, "domains":29,
		"school":30, "associate":31, "summary":36}
const Sheet = preload("res://tools/alloy/sheet_check.gd")
const AttributeText = preload("res://systems/native_data/creation_attributes_text.gd")
const SkillText = preload("res://systems/native_data/creation_skill_text.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")

static func _record_key(desktop, window: Window) -> bool:
	var bindings = desktop.owner_ui.key_bindings
	if not is_instance_valid(bindings) or not bindings.bindings_ready: return false
	var chord: Dictionary = bindings.native_chord(int(bindings.active.normal.values.get(66, 0)))
	if not int(chord.get("key", 0)): return false
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = int(chord.key)
		event.physical_keycode = event.keycode
		event.pressed = down
		event.shift_pressed = (int(chord.modifiers) & 1) != 0
		event.ctrl_pressed = (int(chord.modifiers) & 2) != 0
		window.push_input(event, true)
	return true

static func _facts(desktop) -> Array:
	var actor: Dictionary = desktop.actor()
	var player: Dictionary = actor.get("playerState", {})
	return [desktop.actor_id, actor.get("replicated", {}).get("stats", {}).get("classes"),
			actor.get("clientAbilityCache", {}).get("base", player.get("abilities", {}).get("base")),
			player.get("levelUp", {}).get("skills"), player.get("feats"), player.get("spellbooks"),
			player.get("levelUp", {}).get("fieldE34"), player.get("levelUp", {}).get("fieldE48")].duplicate(true)

static func _select(session, pane, index: int) -> String:
	for attempt in 40:
		if session.closing or not pane.is_current(): return "Class closed before selection"
		if not pane.available():
			await RenderingServer.frame_post_draw
			continue
		var viewport: Rect2 = pane.slot_bounds(28)
		if not viewport.has_area(): return "Missing native Class viewport on row %d, attempt %d, view %d" % [index,attempt,pane.view]
		var box: Rect2 = pane.slot_bounds(1000 + index)
		if box.has_area() and viewport.has_point(box.get_center()):
			if not session.probe_browser_click(pane, "class:" + str(index), 1000 + index):
				return "Native Class row hit failed"
			if pane.state.selected != index: return "Class row did not receive the pick"
			return ""
		var before: int = pane._lists[0].top
		var shown: Dictionary = session._alloy_renderer.stats().levelPanel.classChoice
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * int(shown.step) < before else MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
		if before == pane._lists[0].top: return "Class would not scroll to the requested row"
		await RenderingServer.frame_post_draw
	return "Class row outside the installed list"

static func _stale(view: int) -> bool:
	var pick: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	var key: Variant = ClassDB.class_call_static(&"NwnAlloy", &"level_presented", view)
	return pick is String and "Stale" in pick and key is String and "Stale" in key

# Check every configured script without constructing pages that this class cannot reach.
static func _bindings(front) -> bool:
	if front.ALLOY_PAGES.size() != PAGES.size(): return false
	for stage in PAGES:
		var script: Script = front.ALLOY_PAGES.get(stage)
		var prefix := "cx_level_" if stage in ["class", "summary"] else "cx_creation_"
		if script == null or script.resource_path != "res://tools/alloy/" + prefix + stage + ".gd": return false
	return true

static func _no_editor(owner) -> bool:
	var ui = owner.ui
	var runtime = owner.source_runtime
	var front = runtime.frontend
	return runtime.get_parent() == ui and front.get_parent() == runtime and front.alloy_owner == owner \
			and not ui is CanvasItem and not ui is CanvasLayer and not ui.is_processing_input() \
			and not ui.is_in_group("native_client_windows") and not ui.has_signal("source_reopen") \
			and "body" not in ui and "status" not in ui and "controls" not in ui and "alloy" not in ui \
			and "surface" not in front and "painter" not in front and "source_title_binding" not in front \
			and "alloy" not in owner and "class_publication" not in owner and "snapshot" not in owner \
			and "draft" not in owner and "available" not in owner and "protocol_features" not in owner \
			and ui.find_children("*", "CanvasItem", true, false).is_empty() \
			and ui.find_children("*", "CanvasLayer", true, false).is_empty()

static func _bound(owner, stage: String, pane, panel: Dictionary, proof: Dictionary) -> bool:
	var front = owner.source_runtime.frontend
	return owner.ui.source_active and owner.ui.request_serial == proof.request and pane._level_entry == proof.request \
			and pane._level_identity == owner.source_identity() and front.owns(pane.scope) and front.stage == stage \
			and front.panes.get(stage) == pane and pane.get_parent() == front and pane.level_stage == stage \
			and pane.get_script() == front.ALLOY_PAGES[stage] and pane.role == PAGES[stage] and panel.role == pane.role \
			and pane.view > 0 and panel.view == pane.view and pane.presented and pane.admitted_revision == pane.revision \
			and ClassDB.class_call_static(&"NwnAlloy", &"level_presented", pane.view) == 1

static func _released(pane) -> bool:
	return is_instance_valid(pane) and pane.view == -1 and not pane.presented and not pane.wanted and not pane.is_processing() \
			and not pane.modal_lease.active and pane.scope.is_empty() and pane._held == -1 and pane._pressed == -1 \
			and pane._press_scope.is_empty() and pane.admitted_revision == -1

static func _retired(owner, proof: Dictionary, draw: Dictionary) -> String:
	var front = owner.source_runtime.frontend
	if not _no_editor(owner) or owner.ui.wanted or owner.ui.source_active or owner.ui.request_serial <= proof.request \
			or owner.reply_scope.is_open() or owner.reply_scope.pending_count() != 0 or owner.source_runtime.owns() \
			or owner.submitting or owner.token >= 0 or not owner.requesting_ticket.is_empty() \
			or front.wanted or not front.ticket.is_empty() or front.alloy_dialog() != null or front.alloy_notice() != null \
			or draw.levelShown or draw.get("levelNotice") != null:
		return "Level Up retained its request, editor or presentation"
	for pane in front.panes.values():
		if not _released(pane) or ("popup" in pane and not _released(pane.popup)):
			return "Level %s retained a CX pane or input lease" % pane.level_stage
	var last := 0
	for stage in PAGES:
		if stage != "class" and not proof.has(stage): continue
		var receipt: Dictionary = proof if stage == "class" else proof[stage]
		if receipt.view <= last or not _stale(receipt.view): return "Level %s did not reject its retired view" % stage
		last = receipt.view
		receipt.staleRejected = true
		if stage != "class": receipt.step = "retired"
	if draw.levelRetired != last: return "Expected retired Level Up view %s, got %s" % [last, draw.levelRetired]
	return ""

static func _title(runtime, pane, panel: Dictionary, controls: Dictionary, evidence: Dictionary, expected_ref: int) -> String:
	var front = runtime.frontend
	var ref: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_ref", pane.view, 4)
	if ref != expected_ref: return "Missing installed Level Up title"
	var base: String = pane.text_owner.raw({"strRef":ref})
	var payload: Dictionary = runtime.source_title_payload(front.ticket)
	var title := base
	if payload.ready:
		var composed := preload("res://systems/native_data/level_up_title_context.gd").compose(
				payload.parts, payload.classes, base, payload.tables, payload.text)
		if not composed.ready or composed.text == base: return "Could not compose disclosed Level Up title"
		title = composed.text
	elif runtime.source_title_context.captured_name != null or payload.reason != "Received name branch was not supplied.":
		return "Unexpected Level Up title context"
	var encoded := Encoding.encode(title, 0, true, true)
	evidence.title = {"context":payload.ready, "reason":payload.get("reason", ""),
			"base":base.length(), "prefixed":title != base, "expected":encoded.bytes.size() if encoded.ready else -1,
			"actual":panel.titleBytes, "text":controls[4].text}
	if base.is_empty() or title != front.level_caption(front.ticket, base) or not encoded.ready or controls[4].text <= 0 \
			or panel.titleBytes != encoded.bytes.size():
		return "Level Up did not publish the current contextual title"
	return ""

static func _attributes(check, world, visit: Dictionary, owner, before: Array) -> String:
	var session = check.session
	var runtime = owner.source_runtime
	var front = runtime.frontend
	var draft = runtime.source_owner
	var proof: Dictionary = visit.levelClass
	var evidence := {"success":false, "step":"opening", "recommended":-1}
	proof.attributes = evidence
	var ability := 0
	var initial: Array = []
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or owner.token != proof.token \
				or not runtime.owns() or not owner.ui.wanted or owner.ui.request_serial != proof.request \
				or owner.submitting or before != _facts(owner.desktop):
			return "Level Up lost the original request or changed the actor before Cancel"
		if draft.class_preparing: continue
		if front.stage != "attributes" or draft.class_id != proof.chosen:
			return "Chosen Class did not advance to Attributes"
		var pane = front.alloy_dialog()
		if pane == null or not pane.available() or pane.recommendation_busy or draft.recommendation_pending: continue
		var draw: Dictionary = session._alloy_renderer.stats()
		var panel: Variant = draw.get("levelPanel")
		if not panel is Dictionary or panel.view != pane.view or panel.presents <= 0: continue
		if not _bound(owner, "attributes", pane, panel, proof) or pane.modal_lease.active or front.modal_order.has_live_top() \
				or not draw.levelShown or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 \
				or panel.issued <= 0 or draw.get("preBrowser") != null or not draft.current(front.ticket) \
				or not pane.bounds("cg_levup_attrib").has_area() or pane.bounds("costedit").has_area():
			return "Attributes did not own its nonmodal level-up panel"
		var model: Dictionary = pane.model
		var native: Variant = panel.get("attributes")
		if not model.get("ready", false) or not native is Dictionary or native.cost != null \
				or native.points != str(int(model.points)) or native.values.size() != 6 \
				or draft.attributes.selected != model.selectedAbility or draft.attributes.points() != model.points \
				or pane._is_button(0) != (model.points == 0) or bool(int(panel.enabled) & 1) != (model.points == 0):
			return "Level Attributes points, selection or OK diverged from the draft"
		for i in 6:
			if native.values[i] != AttributeText.score(model, i):
				return "CX ability %d differs from the live draft" % i
		if evidence.has("view") and pane.view != evidence.view: return "Attributes replaced its active view"
		evidence.presents = panel.presents
		match evidence.step:
			"opening":
				if model.selectedAbility != -1 or model.points != 1 or proof.view == pane.view or not _stale(proof.view):
					return "Class did not retire into a fresh single-point Attributes draft"
				evidence.classStale = true
				evidence.view = pane.view
				evidence.ability = ability
				initial = model.scores.duplicate()
				evidence.before = initial[ability]
				evidence.canRecommend = pane.can_recommend
				if not session.probe_browser_click(pane, "strlabel", 9): return "Attributes help missed"
				evidence.step = "help"
			"help":
				if pane.help_index != ability or pane.help_refs != AttributeText.HELP[ability] \
						or pane.help_prefix != AttributeText.prefix(model, ability, pane.data_text) \
						or native.help.text <= 0 or native.help.inputBytes <= 0 or native.help.vertices <= 0:
					return "CX did not publish the selected ability help"
				evidence.help = true
				evidence.helpBytes = native.help.inputBytes
				if not session.probe_browser_click(pane, "strupbutton", 21): return "Attributes increment missed"
				evidence.step = "allocated"
			"allocated":
				if model.selectedAbility != ability or model.points != 0 or model.scores[ability] != evidence.before + 1:
					return "The first point did not raise the chosen ability"
				evidence.allocated = model.scores[ability]
				if not session.probe_browser_click(pane, "dexupbutton", 22): return "Duplicate allocation hit missed"
				evidence.step = "duplicate"
			"duplicate", "wrong refund":
				if model.points != 0 or model.selectedAbility != ability or model.scores[ability] != evidence.allocated \
						or model.scores[1] != initial[1] or pane.help_index != ability:
					return "Level Up spent a second point or refunded a different ability"
				if evidence.step == "duplicate":
					evidence.duplicateBlocked = true
					if not session.probe_browser_click(pane, "dexdownbutton", 16): return "Unrelated refund hit missed"
					evidence.step = "wrong refund"
				else:
					evidence.wrongRefundBlocked = true
					if not session.probe_browser_click(pane, "strdownbutton", 15): return "Attributes refund missed"
					evidence.step = "refunded"
			"refunded":
				if model.points != 1 or model.selectedAbility != -1 or model.scores != initial:
					return "Refund did not restore every ability and the unspent point"
				evidence.refunded = model.scores[ability]
				if not pane.can_recommend: return ""
				if not session.probe_browser_click(pane, "recommendbutton", 2): return "Attributes Recommend missed"
				evidence.step = "recommend"
			"recommend":
				var selected: int = model.selectedAbility
				if model.points != 0 or selected < 0 or selected >= 6 or model.scores[selected] != initial[selected] + 1:
					return "The active class recommendation did not spend its one point"
				evidence.recommended = selected
				return ""
	return "Level Attributes interrupted"

static func _skill_index(model: Dictionary) -> int:
	# Prefer a rank already owned by this character to exercise the refund floor.
	var first := -1
	for index in model.entries.size():
		var entry: Dictionary = model.entries[index]
		var detail: Dictionary = model.details[entry.id]
		if not entry.enabled or detail.cost <= 0 or detail.cost > model.points \
				or detail.rank < 0 or detail.rank >= detail.maximum: continue
		if detail.rank > 0: return index
		if first < 0: first = index
	return first

static func _skill_rows(model: Dictionary, native: Dictionary) -> bool:
	if native.count != model.entries.size() or native.rows.size() != native.count or native.list <= 0 \
			or native.scene <= 0 or native.camera <= 0 or native.step <= 0 or native.viewport <= 0:
		return false
	for index in model.entries.size():
		var entry: Dictionary = model.entries[index]
		var row: Dictionary = native.rows[index]
		if row.index != index or row.enabled != entry.enabled or row.button <= 0 or row.nameText <= 0 \
				or row.parent != (native.list if index == 0 else native.rows[index - 1].button) \
				or row.icon.to_lower() != entry.icon or row.rankText <= 0 or row.up <= 0 or row.down <= 0 \
				or row.upParent != row.button or row.downParent != row.button or row.rankParent != row.button \
				or row.rank != str(int(model.details[entry.id].rank)):
			return false
	return true

static func _skills(check, world, visit: Dictionary, owner, before: Array) -> String:
	var session = check.session
	var runtime = owner.source_runtime
	var draft = runtime.source_owner
	var front = runtime.frontend
	var proof: Dictionary = visit.levelClass
	var evidence := {"success":false, "step":"opening"}
	proof.skills = evidence
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or owner.token != proof.token \
				or not runtime.owns() or not owner.ui.wanted or owner.ui.request_serial != proof.request \
				or owner.submitting or before != _facts(owner.desktop):
			return "Level Skills lost the original request or changed the actor"
		if front.stage != "skills" or draft.class_id != proof.chosen \
				or draft.attributes.selected != proof.attributes.recommended or not draft.current(front.ticket):
			return "Level Skills lost the accepted class, ability or ticket"
		var pane = front.alloy_dialog()
		if pane == null or not pane.available() or pane.busy or draft.recommendation_pending: continue
		var draw: Dictionary = session._alloy_renderer.stats()
		var panel: Variant = draw.get("levelPanel")
		if not panel is Dictionary or panel.view != pane.view or panel.presents <= 0: continue
		# A window redraw need not present another CX view. Arrow presses
		# synchronously change the draft and retain capture for key repeat.
		if panel.presents == evidence.get("presents", -1) and pane._values_dirty:
			evidence.awaitingEdit = int(evidence.get("awaitingEdit", 0)) + 1
			continue
		if not _bound(owner, "skills", pane, panel, proof) or "icons" in pane or "ranks" in pane \
				or not pane.modal_lease.admits() or not draw.levelShown or draw.get("preBrowser") != null \
				or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.issued <= 0 \
				or not panel.get("skills") is Dictionary or (evidence.has("view") and pane.view != evidence.view):
			return "Level Skills did not retain the active CX modal"
		var native: Dictionary = panel.skills
		var model: Dictionary = pane.model
		if not model.get("ready", false) or model != draft.skills.compose(draft.tables, draft.text) \
				or native.points != str(int(model.points)) or native.cost != pane.cost or native.selected != pane.selected \
				or not _skill_rows(model, native):
			evidence.mismatch = {"current":panel.presents, "dirty":pane._values_dirty,
					"ready":model.get("ready",false), "matches":model == draft.skills.compose(draft.tables, draft.text),
					"points":[native.points, model.get("points")], "cost":[native.cost,pane.cost],
					"selection":[native.selected,pane.selected]}
			return "Level Skills rows, selection, cost or points differ from the live draft"
		var controls := {}
		for control in panel.controls: controls[int(control.slot)] = control
		if not native.clipped or not controls[4].drawn or not controls[9].drawn: continue
		evidence.presents = panel.presents
		if evidence.step == "opening":
			if pane.view == proof.attributes.view or not _stale(proof.attributes.view) or pane.selected != -1 \
					or native.cost != "" or draft.skills.ranks != draft.skills.baseline or model.points != draft.skills.initial_points:
				return "Attributes did not retire into a fresh Skills draft"
			var issue := _title(runtime, pane, panel, controls, evidence, 396)
			if not issue.is_empty(): return issue
			var choice := _skill_index(model)
			if choice < 0: return "No affordable skill below maximum rank"
			var id: int = model.entries[choice].id
			var detail: Dictionary = model.details[id]
			evidence.merge({"view":pane.view, "attributesStale":true, "titleBytes":panel.titleBytes,
					"rows":native.count, "index":choice, "id":id, "baseRank":detail.rank, "maximum":detail.maximum,
					"cost":detail.cost, "beforePoints":model.points, "canRecommend":pane.can_recommend})
			evidence.step = "select"
		var index: int = evidence.index
		var skill: int = evidence.id
		var rank: int = model.details[skill].rank
		if evidence.step == "select":
			var row: Rect2 = pane.bounds("row:" + str(index))
			if not row.has_area() or not pane.bounds("up:" + str(skill)).has_area() or not pane.bounds("down:" + str(skill)).has_area():
				var top: int = pane._lists[0].top
				for down in [true, false]: Pointer._button(session.root, pane.slot_bounds(28).get_center(), down, MOUSE_BUTTON_WHEEL_DOWN)
				if pane._lists[0].top == top: return "Could not scroll to the chosen Level Skills row"
				continue
			if not session.probe_browser_click(pane, "row:" + str(index), 1000 + index): return "Level Skills row missed"
			evidence.step = "help"
			continue
		if evidence.step == "recommend":
			if not draft.recommendation_diagnostics.has("skills") or pane._status_help:
				return "Level Skills recommendation did not return current choices"
			var spent := 0
			for entry in model.entries:
				var detail: Dictionary = model.details[entry.id]
				var gained: int = draft.skills.ranks[entry.id] - draft.skills.baseline[entry.id]
				if gained < 0 or (gained > 0 and (not entry.enabled or detail.rank > detail.maximum)):
					return "Recommendation changed a protected or unavailable skill"
				spent += gained * int(detail.cost)
			if model.points < 0 or model.points + spent != evidence.beforePoints:
				return "Recommendation does not balance against the current skill budget"
			evidence.recommendedPoints = model.points
			evidence.recommendedSpent = spent
			return ""
		var entry: Dictionary = model.entries[index]
		var prefix := SkillText.prefix(model.details[skill], pane.data_text)
		var body := Encoding.encode(prefix + pane.data_text.raw({"strRef":entry.description}), 0, true, true)
		var live: Dictionary = native.rows[index]
		if pane.selected != index or entry.id != skill or native.cost != str(evidence.cost) \
				or pane.help_refs != [entry.title, entry.description] or pane.help_prefix != prefix \
				or not body.ready or native.help.text <= 0 or native.help.inputBytes != body.bytes.size() \
				or pane.repeat_slot != -1 or pane.repeat_clock.active:
			return "Level Skills selection, cost, help or arrow capture did not follow the selected rank"
		if not controls[10].drawn or live.rankVertices <= 0 or live.nameVertices <= 0 \
				or not native.help.clipped or native.help.vertices <= 0: continue
		match evidence.step:
			"help":
				if draft.skills.ranks != draft.skills.baseline or model.points != evidence.beforePoints:
					return "Viewing Skills help spent points"
				evidence.helpBytes = native.help.inputBytes
				if not session.probe_browser_click(pane, "up:" + str(skill), 3000 + index): return "Level Skills increment missed"
				evidence.step = "spent"
			"spent":
				if rank != evidence.baseRank + 1 or model.points != evidence.beforePoints - evidence.cost:
					return "Level Skills charged the wrong rank or points"
				evidence.spentRank = rank
				evidence.spentPoints = model.points
				if not session.probe_browser_click(pane, "down:" + str(skill), 2000 + index): return "Level Skills refund missed"
				evidence.step = "refunded"
			"refunded", "protected":
				if draft.skills.ranks != draft.skills.baseline or model.points != evidence.beforePoints:
					return "Level Skills refund failed to restore or protect the original ranks"
				if evidence.step == "refunded":
					evidence.refundedRank = rank
					evidence.refundedPoints = model.points
					if not session.probe_browser_click(pane, "down:" + str(skill), 2000 + index):
						return "Level Skills second refund missed"
					evidence.step = "protected"
				else:
					evidence.baselineProtected = true
					if not pane.can_recommend: return ""
					if not session.probe_browser_click(pane, "recommendbutton", 2): return "Level Skills Recommend missed"
					evidence.step = "recommend"
	return "Level Skills interrupted"

static func _after_skills(check, world, visit: Dictionary, owner, before: Array, skills, stage: String) -> String:
	var session = check.session
	var runtime = owner.source_runtime
	var draft = runtime.source_owner
	var front = runtime.frontend
	var proof: Dictionary = visit.levelClass
	var captured: Dictionary = draft.snapshot()
	if not captured.get("ready", false) or not skills._is_button(0):
		return "The current Skills draft is incomplete"
	var through_associate := stage == "summary"
	var through_spells := stage == "associate" or through_associate
	if through_spells: stage = "spells"
	var previous = skills
	var previous_stage := "skills"
	var title_ref: int = {"spells":368, "domains":5982, "feats":397, "school":381}[stage]
	var ranks: Array = draft.skills.ranks.duplicate()
	if stage == "school":
		if proof.chosen != 10 or proof.recommended != 4 or proof.attributes.recommended != 3 \
				or draft.navigation.class_level != 1 or draft.navigation.total_level != 16 \
				or captured.source.normal != 0 or captured.source.bonus != 0:
			return "School needs the Fighter's first Wizard level, Intelligence and zero feat slots"
	elif stage == "domains":
		if proof.chosen != 2 or proof.attributes.recommended != 4 or captured.source.normal != 0 or captured.source.bonus != 0:
			return "Cleric Domains needs the accepted Wisdom increase and zero feat slots"
	elif stage == "spells":
		if proof.chosen != proof.recommended or proof.chosen != 10 or proof.attributes.recommended != 3 \
				or captured.source.normal != 0 or captured.source.bonus != 0:
			return "Wizard Spells needs the accepted Intelligence increase and zero feat slots"
	elif captured.source.bonus < 1:
		return "The current Fighter draft has no usable bonus feat"
	var evidence := {"success":false, "step":"opening", "normal":captured.source.normal, "bonus":captured.source.bonus}
	proof[stage] = evidence
	proof.skills.step = "accepted"
	proof.step = stage
	if not session.probe_browser_click(skills, "okbutton", 0): return "Level Skills OK missed"
	var probe
	match stage:
		"school": probe = preload("res://tools/alloy/level_school_check.gd").new()
		"domains": probe = preload("res://tools/alloy/level_domains_check.gd").new()
		"spells":
			probe = preload("res://tools/alloy/level_spells_check.gd").new()
			probe.spend = through_spells
		"feats": probe = preload("res://tools/alloy/level_feats_check.gd").new()
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing or owner.token != proof.token \
				or not runtime.owns() or not owner.ui.wanted or owner.ui.request_serial != proof.request \
				or owner.submitting or before != _facts(owner.desktop):
			return "Level %s lost the original request or changed the actor" % stage
		if front.stage != stage or not draft.current(front.ticket) or draft.class_id != proof.chosen \
				or draft.attributes.selected != proof.attributes.recommended or ranks != draft.skills.ranks \
				or (stage == "feats" and draft.feats.private_ranks != ranks):
			return "Level %s lost the accepted Class, Attributes, Skills or ticket" % stage
		var pane = front.alloy_dialog()
		if pane == null or (stage not in ["associate", "summary"] and pane.busy) or draft.recommendation_pending: continue
		var draw: Dictionary = session._alloy_renderer.stats()
		var panel: Variant = draw.get("levelPanel")
		if not panel is Dictionary or panel.view != pane.view or panel.presents <= 0: continue
		if pane is Control or pane.level_stage != stage or "assets" in pane or "icons" in pane \
				or panel.role != PAGES[stage] or panel.scene <= 0 or panel.panel <= 0 or panel.camera <= 0 \
				or not panel.get(stage) is Dictionary or draw.get("preBrowser") != null \
				or (evidence.has("view") and pane.view != evidence.view):
			return "Level %s lost its CX panel" % stage
		if stage == "summary":
			if not probe.matches(draft, pane): return "Summary lost the accepted draft or changed submission state"
		elif stage == "associate":
			if not draft.associate_value.is_empty() or not probe.matches(draft):
				return "Level Associate changed the accepted spellbook or familiar"
		elif stage == "school":
			if draft.selected_school != -1: return "Level School committed the choice before acceptance"
		elif stage == "domains":
			if not draft.selected_domains.is_empty() or not draft.domain_grants.is_empty():
				return "Level Domains committed choices before acceptance"
		elif stage == "spells":
			if not pane.model.get("ready", false) or pane.model != draft.spells.model(draft.tables):
				return "Level Spells eligibility diverged from the accepted draft"
		elif not pane.model.get("ready", false) or pane.model != draft.feats.model(draft.tables, draft.text) \
				or pane.model.selected != draft.feats.selected:
			return "Level Feats eligibility or selection diverged from the accepted draft"
		if front.alloy_notice() != null:
			if stage in ["domains", "school", "summary"]: return "Unexpected Level %s notice" % stage
			var issue: String = probe.modal(session, pane, draw, evidence)
			if not issue.is_empty(): return issue
			continue
		if not pane.available() or panel.issued <= 0: continue
		if not _bound(owner, stage, pane, panel, proof): return "Level %s lost the active CX binding" % stage
		if stage not in ["feats", "summary"]:
			if pane.modal_lease.active or front.modal_order.has_live_top(): return "Level %s unexpectedly claimed a modal" % stage
		elif not pane.modal_lease.admits(): return "Level %s lost its modal" % stage
		if not draw.levelShown or draw.levelNotice != null \
				or panel.pending or previous.view > 0 or previous.presented or previous.modal_lease.active:
			return "A previous Level Up view retained %s input" % stage
		var controls := {}
		for control in panel.controls: controls[int(control.slot)] = control
		if not controls[4].drawn or (stage not in ["domains", "school", "summary"] and not controls[5].drawn): continue
		if evidence.step == "opening":
			if pane.view == proof[previous_stage].view or not _stale(proof[previous_stage].view):
				return "%s did not retire under %s" % [previous_stage, stage]
			if stage != "summary":
				var title_issue := _title(runtime, pane, panel, controls, evidence, title_ref)
				if not title_issue.is_empty(): return title_issue
			evidence.merge({"view":pane.view, "titleBytes":panel.titleBytes})
			evidence[previous_stage + "Stale"] = true
		evidence.presents = panel.presents
		var problem: String = probe.advance(session, pane, draw, controls, evidence)
		if not problem.is_empty(): return problem
		if evidence.step == "accept" or (evidence.step == "cancel" and stage == "associate" and through_associate):
			previous = pane
			previous_stage = stage
			if stage == "spells" and through_spells:
				stage = "associate"
				title_ref = 5607
				probe = preload("res://tools/alloy/level_associate_check.gd").new()
			elif stage == "associate" and through_associate:
				stage = "summary"
				probe = Summary.new()
			else:
				return "Unexpected attempt to advance beyond the tested page"
			var issue: String = probe.begin(session, pane, draft, evidence)
			if not issue.is_empty(): return issue
			print("ALLOY live • Level Up • ", stage.capitalize())
			evidence = {"success":false, "step":"opening"}
			proof[stage] = evidence
			proof.step = stage
		elif evidence.step == "cancel":
			return ""
	return "Level %s interrupted" % stage

static func run(check, world, visit: Dictionary, submit := false) -> String:
	if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
			or OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") != "1" or not check._same_visit(world, visit):
		return "Level Up requires the private DensePerf trial"
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var owner = desktop.level_owner
	var ui = desktop.level_up
	if submit and (visit.has("levelClass") or not Summary.submit_visit(check, world, visit)):
		return "Summary OK is restricted to a fresh isolated Wizard rejoin after Cancel"
	var proof := {"success":false, "actor":world.controlled_id, "step":"sheet", "pending":false, "cancelled":false}
	visit.levelClass = proof
	print("ALLOY live • Level Up • sheet")
	if not owner.source_configured or not _no_editor(owner) or not _bindings(owner.source_runtime.frontend) \
			or ui.wanted or ui.source_active or desktop.sheet.wanted:
		return "Unexpected Level Up owner, editor or record binding"
	var player: Dictionary = desktop.party.rows[0]
	var level: BaseButton = desktop.party.cards[player.entryId].get_node("Box/Level")
	var portrait: BaseButton = desktop.party.cards[player.entryId].get_node("Box/Portrait")
	proof.hits = {}
	for y in [0.05, 0.25, 0.5, 0.75, 0.95]:
		for x in [0.05, 0.25, 0.5, 0.75, 0.95]:
			var point := portrait.get_global_transform_with_canvas() * (portrait.size * Vector2(x,y))
			var name: String = desktop.party.alloy_party_pick.call(player.id, point)
			proof.hits[name] = proof.hits.get(name, 0) + 1
	proof.centerPortrait = portrait.call(&"_has_point", portrait.size * 0.5)
	proof.centerLevel = level.is_visible_in_tree() and level.call(&"_has_point", level.size * 0.5)
	if not proof.centerLevel: return "Level Up unavailable on the active player's CX party control"
	if not _record_key(desktop, window): return "Missing record hotkey"
	var front = owner.source_runtime.frontend
	var sheet = desktop.sheet
	while check.is_processing() and not session.closing:
		await RenderingServer.frame_post_draw
		if not check._same_visit(world, visit) or session.closing: return "Lost the player during Level Up"
		var draw: Dictionary = renderer.stats()
		var panel: Variant = draw.get("levelPanel")
		match proof.step:
			"sheet":
				var record: Variant = draw.get("characterSheet")
				if not record is Dictionary or record.presents <= 0 or not sheet.level_button.is_visible_in_tree() \
						or not desktop.sheet_frame.alloy_header.current_record(sheet.view_id): continue
				if record.owner != world.controlled_id or record.subject != record.owner or record.page != 0 \
						or record.statistics.level == null or not sheet.state.canLevelUp or panel != null \
						or sheet.level_button.get_class() != "BaseButton" or sheet.level_button.get_child_count(true) != 0:
					return "CX Level Up button does not belong to this player"
				var at: Variant = Sheet._point(window, desktop, visit.epoch, 8)
				if at is String: return at
				proof.sheetView = record.view
				var serial: int = ui.request_serial
				for down in [true, false]: Pointer._button(window, at, down)
				if not ui.wanted or not ui.source_active or not front.wanted or ui.request_serial != serial + 1:
					return "Level Up did not start exactly one request"
				proof.request = ui.request_serial
				proof.step = "choices"
				print("ALLOY live • Level Up • waiting for classes")
			"choices":
				if not ui.wanted or ui.request_serial != proof.request or front.stage != "class":
					return "Unexpected Level Up window during begin"
				var pane = front.alloy_dialog()
				if pane == null or not pane.available() or not panel is Dictionary or panel.presents <= 0: continue
				if not draw.levelShown or pane is Control or "assets" in pane or "row_buttons" in pane or not pane.modal_lease.admits() \
						or not _bound(owner, "class", pane, panel, proof) or panel.scene <= 0 or panel.camera <= 0 \
						or panel.panel <= 0 or panel.issued <= 0 or draw.get("preBrowser") != null:
					proof.failedOwner = {"shown":draw.levelShown, "legacy":pane is Control or "assets" in pane or "row_buttons" in pane,
							"modal":pane.modal_lease.admits(), "presented":pane.presented, "view":panel.view, "expected":pane.view,
							"role":panel.role, "scene":panel.scene, "camera":panel.camera, "panel":panel.panel,
							"issued":panel.issued, "pregame":draw.get("preBrowser") != null}
					return "Level Up has a duplicate owner or no active CX panel"
				if not pane.state.resources_ready:
					if pane._is_button(0) or pane._is_button(2) or not pane._is_button(1):
						return "Pending Class allowed non-cancel commands"
					proof.pending = true
					continue
				if owner.token < 0 or not owner.source_runtime.owns() or not owner.source_runtime.source_owner.current(front.ticket):
					return "Level Up failed to bind the active server token"
				if not _no_editor(owner): return "Alloy started the legacy Level Up editor"
				var rows: Array = pane.state.entries
				var native: Dictionary = panel.classChoice
				if rows.is_empty() or native.count != rows.size() or native.rows.size() != rows.size() \
						or native.list <= 0 or native.selected != pane.state.selected or not native.clipped:
					return "Missing Class list or selection"
				var eligible := -1
				var refused := -1
				for index in rows.size():
					var row: Dictionary = rows[index]
					var live: Dictionary = native.rows[index]
					if live.enabled != row.enabled or live.index != index or live.button <= 0 or live.nameText <= 0 \
							or live.icon.to_lower() != row.icon.to_lower() or row.id >= owner.source_runtime.result.available.size() \
							or row.enabled != owner.source_runtime.result.available[row.id]:
						return "Class does not match the live catalog and server bitmap at " + str(index)
					if row.enabled and eligible < 0 and index != pane.state.selected: eligible = index
					if not row.enabled and refused < 0: refused = index
				if eligible < 0 or refused < 0: return "Need both allowed and denied choices"
				print("ALLOY live • Level Up • classes • ",rows.size())
				proof.token = owner.token
				proof.view = pane.view
				proof.presents = panel.presents
				proof.rows = rows.size()
				proof.eligible = rows[eligible].id
				proof.refused = rows[refused].id
				proof.recommended = pane.state.selected_class()
				var before := _facts(desktop)
				var route := str(session.args.report).get_file()
				# Verify the Wizard's overlay before its menus. Only the
				# later Fighter visit continues through School.
				if "-attributes-skills-school-" in route and not check.result.has("school_visit"):
					route = ""
				# The player record first gains spellbooks on a spell update. A pure
				# Fighter may have none. Keep the absent fact in the equality check.
				if before.slice(0, 6).has(null) and not ("-attributes-skills-school-" in route and not before.slice(0, 5).has(null) \
						and before[5] == null and owner.source_runtime.result.snapshot.get("spellbooks") == {}):
					return "Incomplete server facts at Class begin"
				proof.step = "eligible"
				var issue := await _select(session, pane, eligible)
				if not issue.is_empty(): return issue
				if not pane.state.can_accept() or pane.state.selected_class() != proof.eligible: return "Valid Class refused"
				await RenderingServer.frame_post_draw
				proof.step = "refused"
				issue = await _select(session, pane, refused)
				if not issue.is_empty(): return issue
				await RenderingServer.frame_post_draw
				while check.is_processing() and not session.closing and pane.is_current() and not pane.available():
					await RenderingServer.frame_post_draw
				if pane.state.can_accept() or pane._is_button(0) or not pane.available(): return "Invalid Class accepted"
				var selected: Dictionary = renderer.stats().levelPanel
				# A new BeginChooserRows resets the per-list presentation counter.
				if selected.view != proof.view or selected.classChoice.selected != refused \
						or selected.presents <= 0 or selected.issued <= 0: return "CX lost Class inspection"
				if not session.probe_browser_click(pane, "recommendbutton", 2) \
						or pane.state.selected_class() != proof.recommended: return "Class recommendation failed"
				await RenderingServer.frame_post_draw
				while check.is_processing() and not session.closing and pane.is_current() and not pane.available():
					await RenderingServer.frame_post_draw
				if not pane.available(): return "Class did not present the recommended choice"
				proof.chosen = pane.state.selected_class()
				if "-attributes-" in route:
					var stage := ""
					for child in ["feats", "spells", "domains", "school", "associate", "summary"]:
						if ("-attributes-skills-" + child + "-") in route: stage = child
					var classes: Array = owner.source_runtime.result.snapshot.classes
					var source_class := 4 if stage == "school" else 10
					if classes.size() != 1 or classes[0].level != 15 or classes[0].id != source_class \
							or proof.recommended != source_class or not pane.state.can_accept() or pane.view != proof.view:
						return "The Class recommendation does not match the installed character"
					proof.sourceClass = classes[0].id
					proof.sourceLevel = classes[0].level
					if stage in ["feats", "domains", "school"]:
						var wanted_class: int = {"feats":4, "domains":2, "school":10}[stage]
						var choice := -1
						for index in rows.size():
							if rows[index].id == wanted_class and rows[index].enabled: choice = index
						if choice < 0: return "No server-approved class for " + stage
						issue = await _select(session, pane, choice)
						if not issue.is_empty(): return issue
						await RenderingServer.frame_post_draw
						while check.is_processing() and not session.closing and pane.is_current() and not pane.available():
							await RenderingServer.frame_post_draw
						if not pane.available() or pane.view != proof.view or not pane.state.can_accept() \
								or pane.state.selected_class() != wanted_class or renderer.stats().levelPanel.classChoice.selected != choice:
							return "CX did not select the approved class for " + stage
						proof.chosen = pane.state.selected_class()
					proof.step = "attributes"
					if not session.probe_browser_click(pane, "okbutton", 0): return "Level Class OK missed"
					issue = await _attributes(check, world, visit, owner, before)
					if not issue.is_empty(): return issue
					pane = front.alloy_dialog()
					if pane == null or not pane.available() or pane.view != proof.attributes.view:
						return "Attributes did not retain its current view"
					if "-skills-" in route:
						if proof.attributes.recommended < 0 or not pane._is_button(0):
							return "Skills requires a spent Attributes recommendation"
						proof.attributes.step = "accepted"
						proof.step = "skills"
						if not session.probe_browser_click(pane, "okbutton", 0): return "Level Attributes OK missed"
						issue = await _skills(check, world, visit, owner, before)
						if not issue.is_empty(): return issue
						pane = front.alloy_dialog()
						if pane == null or not pane.available() or pane.view != proof.skills.view:
							return "Skills did not retain its current view"
						if not stage.is_empty():
							issue = await _after_skills(check, world, visit, owner, before, pane, stage)
							if not issue.is_empty(): return issue
							pane = front.alloy_dialog()
							if pane == null or not pane.available() or pane.view != proof[proof.step].view:
								return "Level %s did not retain its current view" % proof.step
						else:
							proof.skills.step = "cancel"
					else:
						proof.attributes.step = "cancel"
				if submit:
					if before != _facts(desktop): return "The actor changed before Summary OK"
					issue = await Summary.submit_once(check, world, visit, owner, pane)
					if not issue.is_empty(): return issue
					proof.step = "retired"
					continue
				if not session.probe_browser_click(pane, "cancelbutton", 1): return "Level Up Cancel missed"
				if pane.is_current() or front.wanted or ui.wanted or ui.source_active or owner.submitting or owner.token >= 0 \
						or before != _facts(desktop) or pane.modal_lease.active:
					return "Cancel failed to clear the Level Up ticket or changed the actor"
				proof.cancelled = true
				proof.step = "retired"
			"retired":
				if panel != null: continue
				var issue := _retired(owner, proof, draw)
				if not issue.is_empty(): return issue
				if sheet.wanted and not _record_key(desktop, window): return "Character sheet lost key binding"
				proof.step = "closed"
			"closed":
				if sheet.wanted or draw.get("characterSheet") != null: continue
				if submit:
					if ui.wanted or ui.source_active or front.wanted or panel != null or draw.levelNotice != null \
							or owner.reply_scope.is_open() or owner.submitting or owner.token >= 0:
						return "The submitted Wizard retained Level Up after sheet closure"
					proof.submit.editorClosed = true
				for page in PAGES:
					if proof.has(page): proof[page].success = true
				proof.success = true
				return ""
	return "Level Up interrupted"
