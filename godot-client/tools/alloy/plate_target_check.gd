extends RefCounted

# Observe the ordinary feedback publisher. The input and its area walker
# remain live throughout. No OS cursor movement, clicks or forced highlights.
const Source = preload("res://tools/alloy/cx_plate_objects.gd")
const Project = preload("res://systems/native_data/gui_projection.gd")

var _hover := -1
var _held := false
var _sweeps := 0
var _targets: Array
var _events := 0

func _observe(ids: Array, hover: int, held: bool, sweep: bool) -> void:
	_events += 1
	_hover = hover
	_held = held
	_targets = ids
	if sweep: _sweeps += 1

static func _subject(session, world) -> Dictionary:
	var camera: Camera3D = session.camera
	var rect: Rect2 = session.root.get_visible_rect()
	for id: int in session.registry.eligible_ids():
		if id == world.controlled_id or not session._alloy_renderer.has_actor(id): continue
		var actor: Node3D = world.instances.get(id)
		if not is_instance_valid(actor) or session.registry.native_owners.get(id) != actor: continue
		var facts := Source.object_facts(session.gameplay_ui, world, id)
		if not facts.get("visible", false) or facts.get("name", "").is_empty(): continue
		for height in [1.1, 0.6, 0.3]:
			var point := Project.world_point(camera, actor.global_position + Vector3.UP * float(height), true)
			if not point.is_finite() or not rect.has_point(point) or session.world_input._pointer_surface_blocked(point): continue
			if session.registry.pick(camera, point).get("id") == id:
				return {"id":id, "point":point, "native":facts.nativeLifetime, "known":facts.knownLifetime}
	return {}

static func _tab(window: Window, pressed: bool) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = KEY_TAB
	key.keycode = KEY_TAB
	key.pressed = pressed
	window.push_input(key, true)

func run(check, world, visit: Dictionary) -> String:
	var session = check.session
	var input = session.world_input
	var window: Window = session.root
	if not is_instance_valid(input) or not session.registry.alloy_pointer_bound or not is_instance_valid(input.key_bindings) \
			or input.tab or input.pending_button != 0:
		return "Expected live world input, CX picking and no held Tab or click"
	var subject := _subject(session, world)
	if subject.is_empty(): return "No exposed creature under a real CX world pick"
	var party = session.gameplay_ui.desktop.party
	var portrait: Button = party.cards[party.rows[0].entryId].get_node("Box/Portrait")
	var covered := portrait.get_global_transform_with_canvas() * (portrait.size * 0.5)
	if not input._pointer_surface_blocked(covered): return "Expected player portrait to block world feedback"
	var proof := {"target":subject, "covered":covered}
	visit.plateInputs.feedback = proof
	input.feedback_targets.connect(_observe)
	var issue := await _exercise(check, world, visit, input, subject, covered, proof)
	if is_instance_valid(input):
		input.feedback_targets.disconnect(_observe)
		if input.tab and is_instance_valid(window): _tab(window, false)
	return issue

func _exercise(check, world, visit: Dictionary, input, subject: Dictionary, covered: Vector2, proof: Dictionary) -> String:
	var session = check.session
	var window: Window = session.root
	var target: int = subject.id
	# A Window polls the physical cursor even after push_input(motion).
	# Supply the client point at that boundary. Keep the real CX cast,
	# gameplay suppression, area walker and key event dispatch.
	input._pointer_at(0.05, subject.point)
	if _hover != target: return "World hover missed %s, published %s, last hit %s" % [target, _hover, input.last_hit]
	if _held or _sweeps != 0 or _targets != [target] or input.last_hit.get("id") != target or input.presented_hover != target:
		return "Feedback publisher changed the ordinary CX pick"
	proof.hover = _hover
	_tab(window, true)
	if not input.tab or input.key_bindings.highlight_key != KEY_TAB: return "Viewport Tab press did not reach action 97"
	input._pointer_at(0.05, subject.point)
	if not _held or _hover != target or _sweeps != 1 or not _targets.has(target):
		return "First Tab sweep lost the real pointer target"
	input._pointer_at(0.0, covered)
	if _hover != -1 or input.presented_hover != -1 or not _held or not _targets.has(target) or _sweeps != 1:
		return "HUD did not independently clear pointer between Tab sweeps"
	proof.coveredHover = _hover
	var renderer = session._alloy_renderer
	var held_frames := 0
	while _sweeps < 2 or not proof.has("tabGlow"):
		await session.process_frame
		if not check._same_visit(world, visit): return "Visit changed during Tab hold"
		held_frames += 1
		if _events > 90 or held_frames > 90 or not input.tab: return "Held Tab did not refresh the world list and CX glow"
		var state: Dictionary = renderer.stats()
		var issue: String = check.glow_owner_error(state, int(visit.worldScene))
		if not issue.is_empty(): return issue
		var glow: Dictionary = state.glow
		var selection = session.registry.native_highlight
		if glow.resident and glow.texture == "fxpa_dot02" and glow.roots >= 2 and glow.quads > 0 \
				and renderer.matches_tab(selection.tab_members, int(glow.roots)) and renderer.owns_glow(target):
			proof.tabGlow = glow
	if not _held or not _targets.has(target) or _targets != session.registry.tab_eligible_ids():
		return "Tab feedback did not carry the live area sweep including %s" % target
	var facts := Source.object_facts(session.gameplay_ui, world, target)
	if facts.get("nativeLifetime") != subject.native or facts.get("knownLifetime") != subject.known \
			or not facts.get("visible", false) or facts.get("name", "").is_empty():
		return "Tab speech identity no longer matches hovered creature"
	proof.tabCount = _targets.size()
	proof.sweeps = _sweeps
	proof.refreshed = input.key_bindings.highlight_policy.refresh > 0
	if not proof.refreshed: return "Held key did not reach refresh"
	_tab(window, false)
	input._pointer_at(0.0, covered)
	if _held or input.tab or _hover != -1 or not _targets.is_empty() or input.key_bindings.highlight_key != 0:
		return "Released Tab retained a target under the HUD"
	proof.released = true
	return ""
