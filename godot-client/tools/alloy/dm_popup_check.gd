extends RefCounted
## Private one-player DensePerf. Ask the server for the real grant, take
## both named entries from its live palette and never click the world.
const Visit = preload("res://tools/alloy/party_member_check.gd")
const Pointer = preload("res://tools/alloy/map_note_check.gd")
const Keys = preload("res://tools/alloy/chat_check.gd")
const Identity = preload("res://systems/native_data/player_identity.gd")
const Prompt = preload("res://tools/alloy/cx_dm_popup.gd")
var placements := 0
var area_requests := 0

func _observe(message: Dictionary) -> void:
	if message.kind == "native-dm-creator-placement": placements += 1
	if message.kind == "native-dm-chooser-areas": area_requests += 1

func _grant(session, wanted: bool) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while not session.closing and Time.get_ticks_msec() < deadline:
		var role := Identity.permission(session.stock_debug_dm_scope().get("gameMasterPermission"))
		if role.source == Identity.RECEIVED_PERMISSION and role.permission == wanted: return true
		await session.process_frame
	return false

func _present(pilot, visit: Dictionary, panel, key := "dmCreator") -> Dictionary:
	var session = pilot.session
	var before: int = session._alloy_renderer.stats().presents
	for frame in 180:
		await RenderingServer.frame_post_draw
		if session.closing or not session.root.has_focus() or not Visit._scope(pilot, session, session.world, visit) \
				or not panel.same_owner() or not panel.visible or panel.waiting or placements: return {}
		var stats: Dictionary = session._alloy_renderer.stats()
		if stats.generation != visit.epoch or stats.faults: return {}
		var native: Variant = stats.get(key)
		if stats.presents < before + 2 or not native is Dictionary or native.presents < 2: continue
		if native.owner != panel.scope[2] or native.view != panel.alloy.view or native.view <= 0 \
				or native.recipe < 0 or native.lines <= 0 or native.vertices <= 0: return {}
		return native
	return {}

func _point(panel, slot: int) -> Vector2:
	if not panel.same_owner() or panel.waiting or not panel.visible or panel.alloy.view <= 0: return Vector2.INF
	var rect: Variant = panel.alloy._bounds(slot)
	if not rect is Rect2 or not rect.has_area(): return Vector2.INF
	var point: Vector2 = panel.get_global_transform_with_canvas() * rect.get_center()
	return point if panel.alloy.pick(point) == slot else Vector2.INF

func _click(window: Window, panel, slot: int) -> bool:
	var point := _point(panel, slot)
	if not point.is_finite() or not window.has_focus(): return false
	Pointer._move(window, point)
	Pointer._edge(window, point, true)
	Pointer._edge(window, point, false)
	return true

func _wheel(window: Window, point: Vector2, down: bool) -> void:
	Pointer._move(window, point)
	var wheel := InputEventMouseButton.new()
	wheel.position = point
	wheel.global_position = point
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	window.push_input(wheel, true)
	var release := wheel.duplicate() as InputEventMouseButton
	release.pressed = false
	window.push_input(release, true)

func _drag_bar(pilot, visit: Dictionary, panel, start: Vector2, end: Vector2) -> Dictionary:
	var window: Window = pilot.session.root
	if not start.is_finite() or not end.is_finite() or not window.has_focus() or panel.alloy.pick(start) != 4: return {}
	Pointer._move(window, start)
	Pointer._edge(window, start, true)
	Pointer._move(window, end, end - start)
	var held := await _present(pilot, visit, panel)
	if is_instance_valid(window): Pointer._edge(window, end, false)
	if held.is_empty() or held.view != visit.dmPrompt.creator.view or held.resizeRecipe < 0: return {}
	var released := await _present(pilot, visit, panel)
	if released.is_empty() or released.view != held.view or released.resizeRecipe < 0 \
			or released.height != held.height or released.viewportHeight != held.viewportHeight \
			or panel.alloy.pick(start) == 4 or not _point(panel, 4).is_finite(): return {}
	return released

func _resize(pilot, visit: Dictionary, panel, first: Dictionary) -> String:
	var start := _point(panel, 4)
	if not start.is_finite() or first.resizeRecipe < 0 or first.viewportHeight <= 0: return "Missing CX Creator resize bar"
	var proof := {"success":false, "recipe":first.resizeRecipe, "height":first.height, "viewportHeight":first.viewportHeight}
	visit.dmPrompt.creator.resize = proof
	var smaller := await _drag_bar(pilot, visit, panel, start, start + Vector2.UP * 60.0)
	if smaller.is_empty() or smaller.height >= first.height or smaller.viewportHeight <= 0 \
			or smaller.viewportHeight >= first.viewportHeight: return "Creator resize did not shorten the panel and its viewport"
	proof.smallerHeight = smaller.height
	proof.smallerViewportHeight = smaller.viewportHeight
	var bar := _point(panel, 4)
	var restored := await _drag_bar(pilot, visit, panel, bar, start)
	if restored.is_empty() or restored.height != first.height or restored.viewportHeight != first.viewportHeight \
			or restored.top != first.top or panel.alloy.pick(start) != 4: return "Creator resize did not restore the original bounds"
	proof.restoredHeight = restored.height
	proof.restoredViewportHeight = restored.viewportHeight
	proof.staleRejected = true
	proof.success = true
	return ""

func _tree(pilot, visit: Dictionary, panel) -> String:
	var window: Window = pilot.session.root
	var first := await _present(pilot, visit, panel)
	if first.is_empty() or first.top != 0: return "No live Creator tree and caption"
	var roots: Array = panel.alloy.entries.duplicate()
	var proof := {"success":false, "view":first.view, "owner":first.owner, "presents":first.presents,
		"recipe":first.recipe, "lines":first.lines, "vertices":first.vertices, "roots":roots.size(),
		"clicks":0, "retained":0, "scrollable":false, "scrollTop":0, "restoredTop":0}
	visit.dmPrompt.creator = proof
	var resize_issue := await _resize(pilot, visit, panel, first)
	if not resize_issue.is_empty(): return resize_issue
	# Follow an actual folder and its largest branch (normally Standard).
	# Collapse in reverse so every click still addresses its original row.
	var opened: Array[int] = []
	var start := 0
	var count := roots.size()
	for depth in 4:
		var best := -1
		var width := 0
		var rows: Array = panel.alloy.entries
		for i in range(start, start + count):
			if rows[i].kind == "folder" and rows[i].children.size() > width and _point(panel, 32 + i).is_finite():
				best = i
				width = rows[i].children.size()
		if best < 0: break
		var children: Array = rows[best].children
		var size := rows.size()
		if not _click(window, panel, 32 + best): return "Missing CX folder hit"
		var expanded := await _present(pilot, visit, panel)
		if expanded.is_empty() or expanded.view != first.view or panel.alloy.entries.size() != size + width \
				or panel.alloy.entries.slice(best + 1, best + 1 + width) != children: return "Creator tree expansion"
		opened.push_front(best)
		proof.expandedRows = panel.alloy.entries.size()
		var at := _point(panel, 32 + best)
		if not at.is_finite(): return "Creator folder moved offscreen"
		_wheel(window, at, true)
		var scrolled := await _present(pilot, visit, panel)
		if scrolled.is_empty() or scrolled.view != first.view: return "Creator lost the scrolled tree"
		if scrolled.top > 0:
			proof.scrollable = true
			proof.scrollTop = scrolled.top
			_wheel(window, at, false)
			var restored := await _present(pilot, visit, panel)
			if restored.is_empty() or restored.view != first.view or restored.top != first.top: return "Creator scroll restoration"
			proof.restoredTop = restored.top
			break
		start = best + 1
		count = width
	if opened.is_empty(): return "No populated Creator palette to expand"
	for index in opened:
		if not _click(window, panel, 32 + index): return "Missing CX collapse hit"
		var collapsed := await _present(pilot, visit, panel)
		if collapsed.is_empty() or collapsed.view != first.view: return "Lost Creator while collapsing"
	if panel.alloy.entries != roots: return "Creator collapse changed the admitted palette"
	proof.collapsed = true
	return ""

func _named(panel, object_type: int) -> int:
	for index in panel.alloy.entries.size():
		var row: Dictionary = panel.alloy.entries[index]
		if row.kind == "entry" and row.type == object_type and row.resref.is_empty() and not row.label.is_empty():
			return index
	return -1

func _stale(epoch: int, view: int) -> bool:
	var pick: Variant = ClassDB.class_call_static(&"NwnAlloy", &"dm_tree_pick", epoch, view, 0, 0)
	return pick is String and not pick.is_empty()

func _open_chooser(pilot, visit: Dictionary, desk) -> Dictionary:
	var session = pilot.session
	if not Visit._scope(pilot, session, session.world, visit) or not desk.dm_creator.same_owner() \
			or not session.root.has_focus() or not desk.toggle_dm_chooser(): return {}
	var panel = desk.dm_chooser
	var deadline := Time.get_ticks_msec() + 15000
	while panel.waiting and not session.closing and Time.get_ticks_msec() < deadline:
		await session.process_frame
	if not panel.same_owner() or panel.scope != desk.dm_creator.scope or panel.waiting \
			or panel.tree != null or panel.content != null or panel._status != null or panel.alloy == null or panel.alloy.entries.is_empty(): return {}
	var native := await _present(pilot, visit, panel, "dmChooser")
	if native.is_empty() or native.titleRef != 6580 or native.lines != panel.alloy.entries.size() \
			or native.view == desk.dm_creator.alloy.view or native.order != panel.get_index() \
			or native.order <= desk.dm_creator.get_index(): return {}
	return native

func _chooser(pilot, visit: Dictionary, desk) -> String:
	var session = pilot.session
	var creator = desk.dm_creator
	var prior := await _present(pilot, visit, creator)
	if prior.is_empty() or prior.selected < 0 or not prior.highlight: return "Missing Creator selection before Chooser"
	var first := await _open_chooser(pilot, visit, desk)
	if first.is_empty() or first.selected != -1 or first.highlight: return "No fresh CX Chooser area list"
	var panel = desk.dm_chooser
	var proof := {"success":false, "view":first.view, "order":first.order, "titleRef":first.titleRef,
		"owner":first.owner, "presents":first.presents, "recipe":first.recipe, "lines":first.lines,
		"vertices":first.vertices, "creatorView":prior.view, "creatorSelected":prior.selected}
	visit.dmPrompt.chooser = proof
	var index := 1 if prior.selected == 0 and panel.alloy.entries.size() > 1 else 0
	var area: Dictionary = panel.alloy.entries[index]
	if not area.has_all(["id","name","tag"]) or area.name.is_empty() or not _click(session.root, panel, 32 + index):
		return "Missing disclosed Chooser row or CX hit"
	var selected := await _present(pilot, visit, panel, "dmChooser")
	if selected.is_empty() or selected.view != first.view or selected.selected != index or not selected.highlight \
			or panel.alloy.selected != index or panel.alloy.entries[index] != area: return "CX Chooser area selection"
	proof.row = selected.selected
	proof.highlight = selected.highlight
	var under: Variant = session._alloy_renderer.stats().get("dmCreator")
	if not under is Dictionary or under.owner != selected.owner or under.view != prior.view or under.lines != prior.lines \
			or under.selected != prior.selected or not under.highlight or under.order != creator.get_index() \
			or under.order >= selected.order or creator.alloy.selected != prior.selected: return "Chooser changed Creator"
	proof.creatorUnchanged = true
	if not _click(session.root, panel, 0): return "Missing CX Chooser Close hit"
	var restored := await _present(pilot, visit, creator)
	if restored.is_empty() or restored.view != prior.view or restored.selected != prior.selected or not restored.highlight \
			or panel.visible or panel.same_owner() or panel.alloy.view > 0 or session._alloy_renderer.stats().get("dmChooser") != null \
			or not _stale(visit.epoch, first.view): return "CX Chooser Close did not retire its own view"
	proof.closed = true
	proof.staleRejected = true
	return ""

func _reopen_chooser(pilot, visit: Dictionary, desk, kind: int) -> String:
	var proof: Dictionary = visit.dmPrompt.chooser
	var fresh := await _open_chooser(pilot, visit, desk)
	if fresh.is_empty() or fresh.view == proof.view or fresh.selected != -1 or fresh.highlight \
			or not _stale(visit.epoch, proof.view): return "Chooser reused a retired view or selection"
	proof.reopenedView = fresh.view
	var creator = desk.dm_creator
	var index := _named(creator, kind)
	if index < 0: return "No final Creator entry"
	var panel = desk.dm_chooser
	# The two DM trees share their default origin. Expose only the two
	# required Creator hits and keep Chooser admitted for permission loss.
	var row := _point(creator, 32 + index)
	var create := _point(creator, 2)
	if not row.is_finite() or not create.is_finite(): return "Missing underlying Creator hits"
	if panel.blocks_pointer(row) or panel.blocks_pointer(create):
		var title := _point(panel, 1)
		if not title.is_finite(): return "No CX Chooser title hit"
		var window: Window = pilot.session.root
		var dx: float = panel.get_viewport_rect().size.x - panel.get_global_rect().end.x
		var delta := Vector2(dx, 0)
		Pointer._move(window, title)
		Pointer._edge(window, title, true)
		Pointer._move(window, title + delta, delta)
		Pointer._edge(window, title + delta, false)
		var moved := await _present(pilot, visit, panel, "dmChooser")
		if moved.is_empty() or moved.view != fresh.view or panel.dragging: return "Chooser title drag lost its view"
	if panel.blocks_pointer(row) or panel.blocks_pointer(create): return "Chooser covers final Creator hits"
	return ""

func _trial(pilot, visit: Dictionary, desk, kind: int, name: String, key: Key) -> String:
	var session = pilot.session
	var panel = desk.dm_creator
	var proof: Dictionary = visit.dmPrompt.creator
	if not Visit._scope(pilot, session, session.world, visit): return "Missing Creator scope"
	var index := _named(panel, kind)
	if index < 0 or not _click(session.root, panel, 32 + index): return "Missing named DM palette entry"
	var selection := await _present(pilot, visit, panel)
	if selection.is_empty() or selection.selected != index or not selection.highlight \
			or panel.alloy.selected != index or _named(panel, kind) != index: return "Creator row selection"
	if not _click(session.root, panel, 2): return "Missing CX Create button"
	proof.clicks += 1
	var popup = desk.dm_creator_text_prompt
	if not is_instance_valid(popup) or popup.get_script() != Prompt or panel.visible: return "Expected only the CX naming prompt"
	var deadline := Time.get_ticks_msec() + 10000
	while not session.closing and Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		if not Visit._scope(pilot, session, session.world, visit): return "Lost DM prompt owner"
		var stats: Dictionary = session._alloy_renderer.stats()
		var native: Variant = stats.get("editPopup")
		if not native is Dictionary or native.presents < 2 or not native.focused: continue
		if stats.get("dmCreator") != null or panel.alloy.view > 0 \
				or not _stale(visit.epoch, selection.view): return "Covered Creator still accepted input"
		if native.view != popup.view or native.serial != popup.serial or native.owner != desk.actor_id \
				or native.dmType != kind or native.slot != null or native.item != null or native.recipe < 0 \
				or native.labels[2].caption != desk.owner_ui.text.raw({"strRef":Prompt.PROMPTS[kind]}) \
				or native.labels[2].vertices <= 0 or not popup.allows_pointer_capture() or not popup.edit.has_focus() \
				or not popup._read().is_empty() or not desk.blocks_pointer(Vector2.ZERO): return "Invalid CX naming document"
		var view: int = popup.view
		for letter in name:
			Keys._key(session.root, letter.to_upper().unicode_at(0) as Key, letter.unicode_at(0))
		if popup._read() != name: return "CX name entry"
		if key == KEY_ESCAPE and visit.has("windowMap") and visit.has("windowChanges") \
				and pilot.result.functional_only and pilot.result.endpoint == "127.0.0.1:5135":
			Pointer._key(session.root, KEY_LEFT, 0, true)
			var issue := await Pointer.restore_editor(pilot, session.world, visit, popup, session._alloy_renderer.stats(),
					"editPopup", visit.dmPrompt, name, name.right(1))
			if session.closing or not pilot.is_processing() or not issue.is_empty(): return issue
			if not popup._current() or popup.view != view or panel.visible or not desk.target.is_empty():
				return "Naming prompt changed scope while minimized"
		if key == KEY_NONE:
			if not desk.dm_chooser.same_owner() or not desk.dm_chooser.visible: return "Lost Chooser before DM withdrawal"
			# Keep a live document across a real permission withdrawal.
			desk.command({"kind":"native-player-dm-logout"})
			if not await _grant(session, false): return "DM logout not received"
		else:
			Keys._key(session.root, key)
		var arm := key in [KEY_ENTER, KEY_KP_ENTER] and (kind == 12 or not name.is_empty())
		if popup.wanted or popup.active() or desk.owner_ui.modal_order.has_live_top() or \
				(panel.visible != (key != KEY_NONE)) or (not arm and not desk.target.is_empty()):
			return "DM modal retirement or target decision"
		if arm:
			if desk.target.get("requestId") != panel.serial or desk.target.get("name") != name or desk.target.get("objectType") != kind:
				return "DM placement did not preserve identity and name"
			desk.cancel_dm_placement()
		for frame in 120:
			await RenderingServer.frame_post_draw
			if popup.view < 0 and session._alloy_renderer.stats().get("editPopup") == null: break
		if popup.view >= 0 or session._alloy_renderer.stats().get("editPopup") != null: return "CX retained the name editor"
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"edit_popup_pick", visit.epoch, view, 0, 0)
		if not stale is String or stale.is_empty(): return "Retired DM prompt accepted a pick"
		if key == KEY_NONE:
			if session._alloy_renderer.stats().get("dmCreator") != null or panel.alloy.view > 0 \
					or not _stale(visit.epoch, selection.view): return "DM Creator retained authority after logout"
			var chooser = desk.dm_chooser
			var evidence: Dictionary = visit.dmPrompt.chooser
			if chooser.visible or chooser.same_owner() or chooser.alloy.view > 0 or area_requests != 2 \
					or session._alloy_renderer.stats().get("dmChooser") != null or not _stale(visit.epoch, evidence.reopenedView):
				return "DM Chooser retained authority or repeated its request"
			evidence.areaRequests = area_requests
			evidence.retired = true
			evidence.success = true
			proof.staleRejected = true
			proof.retired = true
		else:
			var restored := await _present(pilot, visit, panel)
			if restored.is_empty() or restored.view == selection.view or restored.selected != index or not restored.highlight \
					or panel.alloy.selected != index or _named(panel, kind) != index or not _stale(visit.epoch, selection.view):
				return "Creator selection or lifetime after naming prompt"
			proof.retained += 1
		visit.dmPrompt.edits.append({"objectType":kind,"view":view,"recipe":native.recipe,
			"creatorView":selection.view,"row":index,"highlight":selection.highlight,
			"vertices":native.labels[2].vertices,"armed":arm,"revoked":key == KEY_NONE,"staleRejected":true})
		return ""
	return "DM prompt did not present"

# After the private server has revoked DM permission, use the real backpack
# item as an invalid primary panel owner. NWNAnalog refuses the request
# locally before it can send a page selection. Nothing is transferred.
func command_notice(pilot, world, visit: Dictionary) -> String:
	var session = pilot.session
	var ui = session.gameplay_ui
	if OS.get_environment("NWNANALOG_ALLOY_DM_CHECK") != "1" or not visit.dmPrompt.creator.retired \
			or not pilot._same_visit(world, visit) or pilot.result.endpoint != "127.0.0.1:5135" \
			or not pilot.result.functional_only or not ui.chat.active() or session.label != null:
		return "Missing private notice scope"
	var owner := int(visit.hudTooltips.item.examined)
	if owner <= 0 or owner == world.controlled_id or ui.inventory._action_cell(owner).get("ownerId") != world.controlled_id:
		return "Missing observed backpack item"
	var rejected: int = ui.inventory.stats.rejected_results
	var before: Dictionary = session._alloy_renderer.stats().chat
	var proof := {"success":false, "view":before.view, "label":session.label != null}
	visit.dmPrompt.notice = proof
	ui.inventory.send_command({"kind":"inventory-page","page":0,"ownerId":owner})
	for frame in 180:
		await RenderingServer.frame_post_draw
		if not pilot._same_visit(world, visit) or session.closing or ui != session.gameplay_ui or session.label != null:
			return "Changed session during local notice"
		var after: Dictionary = session._alloy_renderer.stats().chat
		if not after.active or after.view != before.view: return "Lost native notice owner"
		proof.rejected = ui.inventory.stats.rejected_results - rejected
		proof.delivered = after.delivered - before.delivered
		proof.lines = after.lines - before.lines
		if proof.rejected == 0: continue
		if proof.rejected != 1 or ui.inventory.notice_text != "Native inventory panel owner is unavailable":
			return "Unexpected primary panel result"
		if proof.delivered < 1 or proof.lines < 1 or after.pending != 0: continue
		proof.success = true
		return ""
	return "CX did not receive the local panel rejection"

func run(pilot, visit: Dictionary) -> String:
	var session = pilot.session
	var desk = session.gameplay_ui.desktop
	if not Visit._scope(pilot, session, session.world, visit) or not desk.dm_creator_scope().is_empty() \
			or not session.root.has_focus() or not desk.dm_creator_input_allowed(): return "Private DM admission"
	desk.toggle_dm_creator()
	if is_instance_valid(desk.dm_creator): return "Creator admitted without DM permission"
	if desk.toggle_dm_chooser() or is_instance_valid(desk.dm_chooser): return "Chooser admitted without DM permission"
	var login := OS.get_environment("NWNANALOG_ALLOY_DM_TRIAL")
	OS.unset_environment("NWNANALOG_ALLOY_DM_TRIAL")
	if login.length() != 24: return "Missing disposable server login"
	visit.dmPrompt = {"edits":[], "beforeGrant":false}
	desk.request.connect(_observe)
	desk.command({"kind":"native-player-dm-login","password":login})
	login = ""
	if not await _grant(session,true): return "DM grant not received"
	if not Visit._scope(pilot, session, session.world, visit): return "Changed area during DM login"
	desk.toggle_dm_creator()
	var panel = desk.dm_creator
	if not is_instance_valid(panel): return "Missing Creator after grant"
	var deadline := Time.get_ticks_msec() + 30000
	while panel.waiting and Time.get_ticks_msec() < deadline: await session.process_frame
	if not panel.same_owner() or panel.waiting or panel.alloy == null or panel.tree != null \
			or panel.create_button != null or panel.status != null or panel.content != null: return "No native Creator palette"
	var tree_issue := await _tree(pilot, visit, panel)
	if not tree_issue.is_empty(): return tree_issue
	var chooser_issue := await _chooser(pilot, visit, desk)
	if not chooser_issue.is_empty(): return chooser_issue
	for test in [[12,"cancel",KEY_ESCAPE],[15,"",KEY_ENTER],[12,"",KEY_ENTER],[15,"gate",KEY_KP_ENTER],[12,"stale",KEY_NONE]]:
		if test[2] == KEY_NONE:
			chooser_issue = await _reopen_chooser(pilot, visit, desk, test[0])
			if not chooser_issue.is_empty(): return chooser_issue
		var issue := await _trial(pilot, visit, desk, test[0], test[1], test[2])
		if not issue.is_empty(): return issue
	desk.request.disconnect(_observe)
	visit.dmPrompt.placements = placements
	if placements or not desk.dm_creator_scope().is_empty() or panel.active(): return "Stale DM authority or unexpected placement"
	visit.dmPrompt.creator.success = true
	return ""
