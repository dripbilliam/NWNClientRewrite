extends RefCounted

## Run through the installed character's HUD. No spell, target, slot or
## profile is selected. The enclosing visit owns cancellation and deadlines.
const Keyboard = preload("res://tools/alloy/chat_check.gd")
const BOOK := 8
const QUICKCAST := 16
const RADIAL := 32
const KEYS := 2

static func _exclusive(desktop) -> bool:
	return desktop.book == null and desktop.book_frame == null and desktop.quickcast == null \
		and desktop.preparation == null and desktop.book_search_rows.is_empty() \
		and desktop.book_search_source.is_empty()

static func _current(run, world, visit: Dictionary, cx, view: int) -> bool:
	return not run.session.closing and run._same_visit(world, visit) and is_instance_valid(cx) \
		and is_instance_valid(run.session.gameplay_ui) and cx == run.session.gameplay_ui.desktop.alloy_spells and cx.installed \
		and cx.generation == visit.epoch and cx.view == view and cx._current()

static func _sample(run, world, visit: Dictionary, cx, label: String, flags: int, drawing := -1) -> String:
	var proof: Dictionary = visit.spellbook
	proof.waiting = label
	var renderer = run.session._alloy_renderer
	var before: int = renderer.stats().presents
	var previous: Array = proof.draws
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(run, world, visit, cx, int(proof.view)) or renderer != run.session._alloy_renderer:
			return "Changed spellbook owner during " + label
		if not _exclusive(cx.desktop): return "Legacy spellbook or Quickcast active during " + label
		var state: Dictionary = renderer.stats()
		var panel: Variant = state.get("spells")
		if state.generation != visit.epoch or state.faults != 0 or not panel is Dictionary \
				or panel.view != proof.view or panel.generation != visit.epoch or panel.player != world.controlled_id:
			return "Lost native spellbook session during %s: %s" % [label, panel]
		proof.last = panel
		if state.presents < before + 2 or not renderer.world_presented(world, visit.epoch): continue
		if label != "restored" and not cx.quickcast_enabled: return "Run-only Quickcast input was lost"
		if int(panel.flags) != flags or cx.keyboard != bool(flags & KEYS) or cx.opened != bool(flags & BOOK) \
				or panel.events != 0 or not cx.desktop.target.is_empty():
			return "Unexpected spellbook focus, action or window during %s: %s" % [label, panel]
		if not panel.draws is Array or panel.draws.size() != 4: return "Missing CX spell draw evidence"
		if drawing >= 0:
			var classes: Array = cx.desktop.actor().replicated.stats.classes
			if panel.classes <= 0 or panel.classes > classes.size() or panel.icons <= 0 or panel.ready <= 0 \
					or panel.spells != cx.ui.text.tables.spells.orderedRows.size():
				return "Incomplete installed spell snapshot during %s: %s" % [label, panel]
		if not previous.is_empty():
			for i in 4:
				if i != drawing and panel.draws[i] != previous[i]:
					return "Unexpected spell draw during %s: %s -> %s" % [label, previous, panel.draws]
			if drawing >= 0 and panel.draws[drawing] <= previous[drawing]: continue
		proof.draws = panel.draws.duplicate()
		proof.samples[label] = panel
		return ""
	return "No submitted CX spell draw or aligned presentation during " + label

static func _exercise(run, world, visit: Dictionary, cx) -> String:
	var root: Window = run.session.root
	cx.desktop.panel("spells")
	var issue := await _sample(run, world, visit, cx, "book", BOOK, 0)
	if not issue.is_empty(): return issue
	Keyboard._key(root, KEY_ESCAPE)
	issue = await _sample(run, world, visit, cx, "bookClosed", 0)
	if not issue.is_empty(): return issue
	cx.window(cx.QUICKCAST)
	issue = await _sample(run, world, visit, cx, "quickcast", QUICKCAST, 1)
	if not issue.is_empty(): return issue
	cx.window(cx.QUICKCAST)
	issue = await _sample(run, world, visit, cx, "quickcastClosed", 0)
	if not issue.is_empty(): return issue
	var center := (root.get_visible_rect().size * 0.5).floor()
	cx.window(cx.RADIAL, Vector2i(root.get_final_transform() * center))
	issue = await _sample(run, world, visit, cx, "wheel", RADIAL | KEYS, 2)
	if not issue.is_empty(): return issue
	if not cx.blocks_pointer(center): return "Open spell wheel missed the native pointer"
	Keyboard._key(root, KEY_ESCAPE)
	return await _sample(run, world, visit, cx, "wheelClosed", 0)

static func check(run, world, visit: Dictionary) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_SPELLBOOK_CHECK") != "1": return ""
	if not run.result.functional_only or run.result.endpoint != "127.0.0.1:5135" \
			or not run._character in [run.CHARACTER, run.CLERIC]:
		return "Spellbook check requires the isolated functional Wizard or Cleric visit"
	var ui = run.session.gameplay_ui
	var desktop = ui.desktop
	var cx = desktop.alloy_spells
	var proof := {"character":run._character, "samples":{}, "draws":[], "waiting":"admission"}
	visit.spellbook = proof
	for frame in 150:
		if run.session.closing or not run._same_visit(world, visit) or not is_instance_valid(cx) \
				or cx != run.session.gameplay_ui.desktop.alloy_spells or not _exclusive(desktop):
			return "Stale or duplicate spellbook before admission"
		if cx.installed and ui.panel_ready("spells") and ui.presentation_enabled: break
		await RenderingServer.frame_post_draw
	if not is_instance_valid(cx) or not _current(run, world, visit, cx, cx.view) or cx.view == 0 \
			or cx.window(0) != 0 or not desktop.target.is_empty() or desktop.radial_active():
		return "Missing or already occupied live spellbook"
	var saved: bool = cx.quickcast_enabled
	proof.view = str(cx.view)
	proof.quickcastEnabled = saved
	# Change the current input only. Wait for the ordinary HUD sync and
	# presentation before exercising the CX buttons, then restore it.
	cx.quickcast_enabled = true
	var issue := await _sample(run, world, visit, cx, "enabled", 0)
	if issue.is_empty(): issue = await _exercise(run, world, visit, cx)
	if not issue.is_empty() and _current(run, world, visit, cx, int(proof.view)):
		var flags: int = cx.window(0)
		if flags & RADIAL: cx.window(cx.RADIAL)
		if flags & QUICKCAST: cx.window(cx.QUICKCAST)
		if flags & BOOK: cx.toggle_book()
	if is_instance_valid(cx): cx.quickcast_enabled = saved
	if not issue.is_empty(): return issue
	issue = await _sample(run, world, visit, cx, "restored", 0)
	if not issue.is_empty(): return issue
	if cx.quickcast_enabled != saved: return "Spellbook check did not restore the active preference"
	proof.erase("waiting")
	proof.erase("last")
	proof.success = true
	print("ALLOY live • CX spellbook • ", proof.character, " • ", proof.draws)
	return ""
