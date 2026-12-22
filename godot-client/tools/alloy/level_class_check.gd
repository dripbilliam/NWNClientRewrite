extends RefCounted
## Opt-in, first visit only. Use the regular sheet hotkey, CX hits and
## server begin/cancel. Never submit changes to the uploaded character.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const Sheet = preload("res://tools/alloy/sheet_check.gd")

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
			player.get("levelUp", {}).get("skills"), player.get("feats"), player.get("spellbooks")].duplicate(true)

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
		for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, MOUSE_BUTTON_WHEEL_DOWN)
		if before == pane._lists[0].top: return "Class would not scroll to the requested row"
		await RenderingServer.frame_post_draw
	return "Class row outside the installed list"

static func run(check, world, visit: Dictionary) -> String:
	if not check.result.functional_only or check.result.endpoint != "127.0.0.1:5135" \
			or OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") != "1" or not check._same_visit(world, visit):
		return "Level Up requires the private DensePerf trial"
	var session = check.session
	var desktop = session.gameplay_ui.desktop
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var owner = desktop.level_owner
	var ui = desktop.level_up
	var proof := {"success":false, "actor":world.controlled_id, "step":"sheet", "pending":false}
	visit.levelClass = proof
	if not owner.source_configured or not ui.alloy or ui.wanted or ui.body != null or ui.status != null \
			or ui.visible or ui.is_processing_input() or ui.is_in_group("native_client_windows") \
			or desktop.sheet.wanted:
		return "Unexpected Level Up owner, editor or record binding"
	var player: Dictionary = desktop.party.rows[0]
	var level: Button = desktop.party.cards[player.entryId].get_node("Box/Level")
	var portrait: Button = desktop.party.cards[player.entryId].get_node("Box/Portrait")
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
						or not sheet.level_button.text.is_empty() or sheet.level_button.icon != null:
					return "CX Level Up button does not belong to this player"
				var at: Variant = Sheet._point(window, desktop, visit.epoch, 8)
				if at is String: return at
				proof.sheetView = record.view
				for down in [true, false]: Pointer._button(window, at, down)
				if not ui.wanted or not ui.source_active or not front.wanted: return "Level Up did not start a real request"
				proof.step = "choices"
			"choices":
				if not ui.wanted or ui.visible or ui.body != null or front.stage != "class":
					return "Unexpected Level Up window during begin"
				var pane = front.alloy_dialog()
				if pane == null or not pane.available() or not panel is Dictionary or panel.presents <= 0: continue
				if not draw.levelShown or pane is Control or "assets" in pane or "row_buttons" in pane or not pane.modal_lease.admits() \
						or panel.view != pane.view or panel.role != 20 or panel.scene <= 0 or panel.camera <= 0 \
						or panel.panel <= 0 or panel.issued <= 0 or draw.get("preBrowser") != null:
					return "Level Up has a duplicate owner or no active CX panel"
				if not pane.state.resources_ready:
					if pane._is_button(0) or pane._is_button(2) or not pane._is_button(1):
						return "Pending Class allowed non-cancel commands"
					proof.pending = true
					continue
				if owner.token < 0 or not owner.source_runtime.owns() or not owner.source_runtime.source_owner.current(front.ticket):
					return "Level Up failed to bind the active server token"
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
							or live.icon.to_lower() != row.icon.to_lower() or row.id >= owner.available.size() \
							or row.enabled != owner.available[row.id]:
						return "Class does not match the live catalog and server bitmap at " + str(index)
					if row.enabled and eligible < 0 and index != pane.state.selected: eligible = index
					if not row.enabled and refused < 0: refused = index
				if eligible < 0 or refused < 0: return "Need both allowed and denied choices"
				proof.token = owner.token
				proof.view = pane.view
				proof.presents = panel.presents
				proof.rows = rows.size()
				proof.eligible = rows[eligible].id
				proof.refused = rows[refused].id
				proof.recommended = pane.state.selected_class()
				var before := _facts(desktop)
				if before.has(null): return "Incomplete server facts at Class begin"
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
				if not session.probe_browser_click(pane, "cancelbutton", 1): return "Class Cancel missed"
				if pane.is_current() or front.wanted or ui.wanted or ui.visible or owner.submitting or owner.token >= 0 \
						or before != _facts(desktop) or pane.modal_lease.active:
					return "Cancel failed to clear the Level Up ticket or changed the actor"
				proof.step = "retired"
			"retired":
				if panel != null: continue
				var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", proof.view, 0, 0)
				var stale_key: Variant = ClassDB.class_call_static(&"NwnAlloy", &"level_presented", proof.view)
				if draw.levelRetired != proof.view or draw.levelShown or not stale is String or "Stale" not in stale \
						or not stale_key is String or "Stale" not in stale_key:
					return "Expected retired Level Up view %s, got %s, pick %s" % [proof.view,draw.levelRetired,str(stale).left(100)]
				proof.staleRejected = true
				if sheet.wanted and not _record_key(desktop, window): return "Character sheet lost key binding"
				proof.step = "closed"
			"closed":
				if sheet.wanted or draw.get("characterSheet") != null: continue
				proof.success = true
				return ""
	return "Level Up interrupted"
