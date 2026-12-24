extends RefCounted
## Private DensePerf only. Drive the real Options and Inspector views through
## the client viewport. Keep names and record contents out of the test report.
const InputCheck = preload("res://tools/alloy/config_check.gd")

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	var panel = session.entity_inspector
	var options = session.stock_options
	if options.visible or panel.visible or not check._same_visit(world, visit):
		return "Expected an unobstructed world before Entity Inspector"
	var proof := {"owner":world.controlled_id, "records":[], "closed":false}
	visit.inspector = proof
	session.open_render_settings()
	var id := "client/entity_inspector"
	var issue := await InputCheck.find(session, options, id, "inspector")
	if not issue.is_empty(): return issue
	proof.settings = options.view
	issue = await InputCheck.click(session, options, id)
	if not issue.is_empty(): return issue
	if options.visible or options.view != 0 or not panel.visible or panel.view <= proof.settings:
		return "Game Options did not hand off to a new Entity Inspector"
	proof.view = panel.view
	var model = panel.inspection
	if model.ids.is_empty() or not model.ids.has(world.controlled_id): return "Inspector omitted the controlled actor"
	for filtered in [false, true]:
		if filtered:
			issue = await InputCheck.click(session, panel, "@filter")
			if not issue.is_empty(): return issue
			var query := str(world.controlled_id)
			for digit in query:
				var code: int = digit.unicode_at(0)
				InputCheck._key(session.root, code as Key, true, code)
				InputCheck._key(session.root, code as Key, false)
			for tick in 4:
				issue = await InputCheck._after_input(session, panel, proof.view)
				if not issue.is_empty(): return issue
			if panel._filter != query or model.ids.size() != 1 or model.ids[0] != world.controlled_id:
				return "CX filter did not isolate the current player"
		var row := 1 if not filtered and model.ids[0] == world.controlled_id else 0
		if model.ids.size() <= row: return "No second character for the Inspector handoff"
		var target: int = model.ids[row]
		var before: int = panel._revision
		issue = await InputCheck.click(session, panel, "@select/%d" % row)
		if not issue.is_empty(): return issue
		if panel._revision <= before or model.selected_id != target or not model.can_export:
			return "Inspector row failed to select the current record"
		var data: Variant = JSON.parse_string(model.detail)
		var source: Dictionary = session.gameplay_ui.text.objects.get(target, {})
		var lifetime: Variant = source.get("clientKnownLifetime")
		if not data is Dictionary or data.get("id") != target or data.get("received_source", {}).get("id") != target \
				or source.get("objectType") != 5 or lifetime == null or data.received_source.get("clientKnownLifetime") != lifetime:
			return "Inspector returned another disclosure"
		if filtered and (not data.get("rendered", false) or data.get("model_names", []).is_empty() \
				or data.get("animation_sources", []).is_empty()):
			return "Controlled actor lacks rendered model or animation data"
		var record := {"id":target, "lifetime":lifetime, "bytes":model.detail.to_utf8_buffer().size(), "pages":panel._details.size(),
				"escapedBytes":JSON.stringify(model.detail).to_utf8_buffer().size(),
				"models":data.get("model_names", []).size(), "sources":data.get("animation_sources", []).size(), "maxPayload":0}
		var playback: Dictionary = data.get("cx_playback", {})
		var plan: Array = world.alloy_creature_models.get(target, [])
		if not playback.get("available", false) or playback.get("pieces", []).size() != plan.size() or plan.is_empty():
			return "Inspector lacks the live actor queues " + str(playback.get("reason"))
		record.pieces = plan.size()
		record.runs = 0
		for index in plan.size():
			var piece: Dictionary = playback.pieces[index]
			if piece.index != index or piece.resource != plan[index].model:
				return "Inspector associated a CX queue with the wrong model"
			record.runs += piece.runs.size()
		if record.runs == 0: return "DensePerf Inspector actor has no live animation"
		proof.records.append(record)
		var assembled := ""
		for page in record.pages:
			if page:
				issue = await InputCheck.click(session, panel, "@detailNext")
				if not issue.is_empty(): return issue
			var payload: String = panel._data()
			var shown: Dictionary = JSON.parse_string(payload).inspector
			record.maxPayload = maxi(record.maxPayload, payload.to_utf8_buffer().size())
			var state: Dictionary = session._alloy_renderer.stats()
			var local: Variant = state.localWindow
			if not check._same_visit(world, visit) or panel.view != proof.view or not session.playing_options_blocks_gameplay() \
					or state.faults != 0 or not state.surfaceAligned or not local is Dictionary or local.view != proof.view \
					or not local.bound or local.commands <= 0 or not panel.bounds("@detail").has_area() \
					or record.maxPayload > 131072 or shown.detailPage != page or shown.selected != row:
				return "Missing current CX Inspector page, commands or bounded payload"
			assembled += shown.detail
			record.commands = local.commands
		if assembled != model.detail: return "Inspector lost text across detail pages"
		if record.pages > 1:
			issue = await InputCheck.click(session, panel, "@detailPrev")
			if not issue.is_empty(): return issue
			if panel._detail_page != record.pages - 2: return "Inspector did not return to the previous page"
	var revision: int = panel._revision
	issue = await InputCheck.click(session, panel, "@refresh")
	if not issue.is_empty(): return issue
	if panel._revision <= revision or panel._detail_page != 0 or model.selected_id != world.controlled_id:
		return "Inspector refresh lost the current player"
	issue = await InputCheck.click(session, panel, "@cancel")
	if not issue.is_empty(): return issue
	await RenderingServer.frame_post_draw
	if not check._same_visit(world, visit) or panel.visible or panel.view != 0 or session.playing_options_blocks_gameplay() \
			or session._alloy_renderer.stats().localWindow != null:
		return "Inspector did not release the live window"
	proof.closed = true
	return ""
