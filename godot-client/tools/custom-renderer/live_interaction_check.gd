extends RefCounted
const Highlight = preload("res://tools/custom-renderer/admitted_highlight.gd")
## Only the loopback DensePerf check calls this. Pick through the normal
## physics registry and publish the same hover as WorldInput. The test does
## not warp the system pointer or send a use action to the selected object.

static func _pick(session, world) -> int:
	var registry = session.registry
	var camera: Camera3D = session.camera
	var rect: Rect2 = session.root.get_visible_rect()
	var closest := INF
	var target := -1
	for id: int in registry.eligible_ids():
		var entry: Dictionary = registry.entities.get(id, {})
		if int(entry.get("type", -1)) != 9 or not registry.bounds.has(id) or not world.instances.has(id):
			continue
		if not registry.target_reveal_admitted(id, world.instances[id]):
			continue
		var center: Vector3 = registry.bounds[id].get_center()
		if camera.is_position_behind(center):
			continue
		var point := camera.unproject_position(center)
		var distance := point.distance_squared_to(rect.get_center())
		if not rect.has_point(point) or distance >= closest or session.hud.blocks_pointer(point):
			continue
		var hit: Dictionary = registry.pick(camera, point)
		if hit.get("id", -1) == id:
			closest = distance
			target = id
	return target

static func _save(session, suffix: String) -> bool:
	var image: Image = session.root.get_texture().get_image()
	var path := str(session.args.report).trim_suffix(".json") + suffix
	return image != null and not image.is_empty() and image.save_png(path) == OK

# A stale identity inside the Tab list must leave every other owner's
# absolute atlas rows intact. Probe a copy of admission, never the world.
static func _tab_spans(session, world, owners: Dictionary) -> bool:
	var renderer = session._custom_renderer
	var registry = session.registry
	var rows: Array = registry.native_highlight.bounds.members
	var id: int = owners.keys()[owners.size() / 2]
	var admitted: Dictionary = renderer._source.admitted.duplicate()
	admitted[world.instances[id].get_instance_id()] = -1
	var filtered := {}
	var parts := Highlight.collect(registry, world, session.camera, admitted, filtered)
	if parts != rows.size() - owners[id] or not filtered.has("highlight") or filtered.highlight.owners.has(id):
		return false
	var expected := PackedInt32Array()
	var actual := PackedInt32Array()
	for i in rows.size():
		if rows[i].entity != id:
			expected.append(i)
	for span: Vector2i in filtered.highlight.spans:
		for i in range(span.x, span.x + span.y):
			actual.append(i)
	return actual == expected

static func _hold_tab(check, world, visit: Dictionary, tab: Dictionary) -> String:
	var session = check.session
	var registry = session.registry
	var selection = registry.native_highlight
	var renderer = session._custom_renderer
	var visible := 0
	for i in 60:
		await session.process_frame
		if session.closing: return ""
		if not check._same_visit(world, visit) or session.registry != registry or not is_instance_valid(selection):
			return "Lost selection registry during Tab check"
		# Let the ordinary physics pointer step publish its held list,
		# including Tab-only targets and the registry's reveal policy.
		var input = session.world_input
		if not is_instance_valid(input) or not input.tab:
			return "World input lost the held highlight action"
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or session.registry != registry or not is_instance_valid(selection):
			return "World changed during Tab capture"
		var bounds = selection.bounds
		var ids: Array = input._held_tab_targets
		tab.eligible = ids.size()
		tab.marked = selection.tab_members.size()
		tab.parts = renderer.counts.glow_parts if check.custom else bounds.members.size()
		if selection.hovered != -1 or tab.marked < 2 or bounds.dirty or not bounds.batch.is_visible_in_tree() \
				or tab.parts < 2 or tab.parts != bounds.members.size():
			visible = 0
			continue
		visible += 1
		if check.custom and visible == 3 and not tab.has("rgb_pixels"):
			renderer.tab_probe = check._changed_pixels.bind(tab)
		if visible < 6 or input.key_bindings.highlight_policy.refresh == 0 or (check.custom and not tab.has("rgb_pixels")):
			continue
		for candidate: int in ids:
			if selection._owner(candidate) != null and not selection.tab_members.has(candidate):
				return "Tab skipped a registered eligible owner"
		for id: int in selection.tab_members:
			if not ids.has(id) or not selection.entries.get(id, {}).get("tab", false):
				return "Tab marked a missing or ineligible owner"
		var owners := {}
		for member: Dictionary in bounds.members:
			var id: int = member.entity
			if not is_same(member.entry, bounds.entries.get(id)) or not selection.tab_members.has(id):
				return "Tab emitted unselected geometry"
			if not owners.has(id):
				var owner: Node3D = world.instances.get(id)
				if not is_instance_valid(owner) or registry.native_owners.get(id) != owner or selection._owner(id) != owner \
						or not registry.target_reveal_admitted(id, owner):
					return "Tab included a stale or hidden owner"
			owners[id] = int(owners.get(id, 0)) + 1
		tab.owners = owners.size()
		if tab.owners < 2 or (check.custom and tab.rgb_pixels <= 0):
			return "Tab did not visibly highlight a group %s" % tab
		if check.custom:
			if not _tab_spans(session, world, owners):
				return "Filtering a stale Tab owner corrupted the retained spans"
			tab.rejected_stale = true
		return "" if _save(session, ".tab.png") else "Tab capture failed"
	return "Timed out waiting for a visible Tab group %s" % tab

# The model color can fade after release. Require three cleared frames.
static func _release(check, world, visit: Dictionary, synthetic_hover := true) -> String:
	var session = check.session
	var registry = session.registry
	var selection = registry.native_highlight
	var settled := 0
	var deadline := Time.get_ticks_msec() + 3000
	while settled < 3:
		await session.process_frame
		if session.closing: return ""
		if not check._same_visit(world, visit) or session.registry != registry or not is_instance_valid(selection):
			return "Lost world before releasing highlight"
		if synthetic_hover:
			registry.mark([], -1, false)
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(selection):
			return "World changed while releasing highlight"
		var parts: int = session._custom_renderer.counts.glow_parts if check.custom else int(selection.bounds.batch.visible)
		if selection.hovered == -1 and selection.tab_members.is_empty() and selection.bounds.selected.is_empty() and parts == 0:
			settled += 1
		else:
			settled = 0
		if Time.get_ticks_msec() >= deadline:
			return "Stale glow after release, hover %d, selected %s, parts %d" % [selection.hovered, selection.bounds.selected, parts]
	return ""

static func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	var registry = session.registry
	var selection = registry.native_highlight
	if not is_instance_valid(selection) or not registry.hilite_enabled or not selection.glow_enabled or selection.style != "glow":
		return "DensePerf glow check requires enabled native glow"
	var id := _pick(session, world)
	if id < 0:
		return "No eligible placeable under a visible physics hit"
	var owner: Node3D = world.instances[id]
	var evidence := {"picked": id, "hovered": -1, "cleared": false, "examined": -1, "parts": 0}
	visit.interaction = evidence
	var renderer = session._custom_renderer
	if check.custom:
		renderer.highlight_target = id
		renderer.highlight_probe = check._changed_pixels.bind(evidence)
	# Wait for the viewport to present the selection on both paths. The
	# registry can publish the first rows ahead of the rendered image.
	var visible_frames := 0
	for i in 60:
		await session.process_frame
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(owner) or world.instances.get(id) != owner:
			return "Selection owner changed before the glow check"
		registry.mark([id], id, false)
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(selection):
			return "World changed during glow capture"
		var bounds = selection.bounds
		if selection.hovered != id or not bounds.selected.has(id) or not bounds.batch.is_visible_in_tree():
			visible_frames = 0
			continue
		evidence.hovered = id
		evidence.parts = renderer.counts.glow_parts if check.custom else bounds.members.size()
		visible_frames = visible_frames + 1 if evidence.parts > 0 else 0
		if visible_frames >= 6 and (not check.custom or evidence.get("rgb_pixels", 0) > 0):
			break
	if visible_frames < 6 or evidence.hovered != id or (check.custom and evidence.get("rgb_pixels", 0) <= 0):
		return "Placeable hover did not produce a visible glow %s" % evidence
	if check.custom:
		# The native registry still has this exact selection. Without
		# this frame's independent replicated admission it must draw nothing.
		var missing := {}
		var wrong := {owner.get_instance_id(): id + 1}
		if Highlight.collect(registry, world, session.camera, {}, missing) != 0 \
				or Highlight.collect(registry, world, session.camera, wrong, missing) != 0 or missing.has("highlight"):
			return "A stale replicated identity authorized the glow"
		evidence.rejected_stale = true
	if not _save(session, ".highlight.png"):
		return "Glow capture failed"
	var issue := await _release(check, world, visit)
	if session.closing or not issue.is_empty(): return issue
	evidence.cleared = true
	var tab := {"success": false, "cleared": false}
	evidence.tab = tab
	var input = session.world_input
	if not is_instance_valid(input) or not is_instance_valid(input.key_bindings):
		return "No live world highlight bindings"
	# Exercise the same press, timed refreshes and release as the client.
	# Prevent a real desktop pointer from adding an unrelated hover.
	var keys = input.key_bindings
	if input.tab or keys.highlighted or keys.highlight_policy.held != 0:
		return "Highlight already held before Tab check"
	var previous_block: Callable = input.extra_pointer_block
	input.extra_pointer_block = func(_point): return true
	keys.apply_highlight(keys.highlight_policy.key(true, Time.get_ticks_msec(), keys.TooltipPreferences.doubletap_ms))
	issue = await _hold_tab(check, world, visit, tab)
	if is_instance_valid(keys):
		keys.apply_highlight(keys.highlight_policy.key(false, Time.get_ticks_msec(), keys.TooltipPreferences.doubletap_ms))
	if check.custom and is_instance_valid(renderer):
		renderer.tab_probe = Callable()
	if not session.closing and issue.is_empty():
		issue = await _release(check, world, visit, false)
	if is_instance_valid(keys):
		keys.clear_highlight()
	if is_instance_valid(input):
		input.extra_pointer_block = previous_block
	if session.closing or not issue.is_empty(): return issue
	tab.cleared = true
	tab.success = true
	if not is_instance_valid(owner) or world.instances.get(id) != owner:
		return "Selection owner changed before examination"
	var ui = session.gameplay_ui
	var before := int(ui.stats.examines)
	session.hud.inspect_entity(id)
	while not session.closing:
		await session.process_frame
		if session.closing: return ""
		if not check._same_visit(world, visit) or not is_instance_valid(owner) or world.instances.get(id) != owner:
			return "Selection owner changed before examination"
		if int(ui.stats.examines) <= before or not ui.examine.is_visible_in_tree():
			continue
		evidence.examined = int(ui.examine.state.get("targetId", -1))
		if evidence.examined != id:
			return "Server returned an examine panel for another object"
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not _save(session, ".examine.png"):
			return "Examine panel capture failed"
		ui.examine.hide()
		evidence.success = true
		print("DENSE_RENDER • interaction • ", evidence)
		return ""
	return ""
