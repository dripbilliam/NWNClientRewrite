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
	# Actors own a fading color channel, and the render queue can still
	# present a previous frame. Require three consecutive cleared frames.
	var settled := 0
	var deadline := Time.get_ticks_msec() + 3000
	while settled < 3:
		await session.process_frame
		if session.closing: return ""
		if not check._same_visit(world, visit):
			return "Lost world before releasing hover"
		registry.mark([], -1, false)
		await RenderingServer.frame_post_draw
		if session.closing: return ""
		if not check._same_visit(world, visit):
			return "World changed while releasing hover"
		var parts: int = renderer.counts.glow_parts if check.custom else int(selection.bounds.batch.visible)
		if selection.hovered != id and not selection.bounds.selected.has(id) and parts == 0:
			settled += 1
		else:
			settled = 0
		if Time.get_ticks_msec() >= deadline:
			return "Stale glow after release, hover %d, selected %s, parts %d" % [selection.hovered, selection.bounds.selected, parts]
	evidence.cleared = true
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
