extends RefCounted

const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const CombatAnimation = preload("res://systems/combat_animation.gd")
const NATIVE_MOTION := &"advance_world_motion"
const NATIVE_MOTION_VALUES := &"advance_world_motion_values"

# Immediate, detached logical-position batches for an explicitly bound owner.
# Consumers must call position_change_is_current() inside the signal callback;
# deferred connections and retained rows are intentionally not admissible.
signal positions_changed(rows: Array)

# Native frame owner for the established client movement rules. All simulation
# vectors below use NWN coordinates; only pose() changes to Godot's axes.
var objects: Dictionary = {}
var next_lifetime := 1
var remainder_ms := 0.0
var last_delta_ms := 0 # Current nominal object-clock quantum; read-only consumers.
var last_delta_frame := -1
var height_query: Callable
# Optional client Scene::HitCheck support projection. This is presentation only;
# canonical received positions remain in their existing session/world owners.
var support_query: Callable
var support_stats:={"queries":0,"available":0,"unavailable":0,"malformed":0,"last_reason":""}
var facing_target_query: Callable
var trace_world: WeakRef

func _trace_life(id: int) -> int:
	var world: Variant = trace_world.get_ref() if trace_world != null else null
	return Lifetime.native_life(world.desired.get(id, {}).get("object", {})) if is_instance_valid(world) else -1

var _position_scope:=1
var _position_update:=0
var _position_next_token:=1
var _position_emitting:=false
var _position_emission_states: Dictionary={}
# Gameplay does not consume these per-row counts. The normal world disables
# collection when its detailed frame profiler is off; direct diagnostics retain
# the historical default and the motion result is identical either way.
var collect_diagnostics:=true
var use_native_batch:=false
# Optional stock animation publication uses these facts without changing the path owner.
var stock_gait_presentation := false
var _native_motion_method: StringName
var native_batch_counts:=Vector2i.ZERO
# Displayed XY drives collision. Displayed XYZ and bearing drive scene transforms.
# Neither stream replaces the logical-position visibility signal above.
var track_display_changes := false
var _display_xy_changes := PackedInt64Array()
var _display_pose_changes: Dictionary = {}
var has_complete_display_changes := true

func take_display_xy_changes() -> PackedInt64Array:
	var changes := _display_xy_changes
	_display_xy_changes = PackedInt64Array()
	return changes

func take_display_pose_changes() -> Dictionary:
	var changes := _display_pose_changes
	_display_pose_changes = {}
	return changes

func take_display_pose_change(id: int) -> bool:
	return _display_pose_changes.erase(id)

func note_display_pose_changed(id: int) -> void:
	if track_display_changes:
		_display_pose_changes[id] = true

static func display_bearing_changed(before: Vector3, after: Vector3) -> bool:
	if before.x != after.x or before.y != after.y:
		return true
	# A signed zero on south-facing X can cross atan2's branch cut.
	return before.x == 0.0 and before.y < 0.0 and atan2(before.x, before.y) != atan2(after.x, after.y)

func _record_display_changes(id: int, state: Dictionary, previous_render: Vector3, previous_facing: Vector3) -> void:
	var render: Vector3 = state.render
	if render.x != previous_render.x or render.y != previous_render.y:
		_display_xy_changes.append(id)
	if render != previous_render or display_bearing_changed(previous_facing, state.orientation):
		note_display_pose_changed(id)
var evaluation_stats:={"updates":0,"rows":0,"stationary_settled":0,"stationary_cardinal":0,"stationary_deadband":0,"facing_steps":0,"last_rows":0,"last_stationary_settled":0,"last_facing_steps":0,"last_active":0,"last_correcting":0,"last_targeted":0}
func evaluation_snapshot() -> Dictionary:return evaluation_stats.duplicate()

static func f(value: float) -> float:
	return Vector3(value, 0, 0).x

static func vector(value) -> Vector3:
	if value is Vector3:
		return value
	return Vector3(float(value[0]), float(value[1]), float(value[2]) if value.size() > 2 else 0.0)

static func length32(value: Vector3) -> float:
	# The component products already have the same precision as f().
	# Keep both additions and the square root separately rounded.
	var square := value * value
	return f(sqrt(f(f(square.x + square.y) + square.z)))

static func normalized32(value: Vector3) -> Vector3:
	var size := length32(value)
	return value / size if size > 0 else Vector3.ZERO

static func path_animation(animation: int) -> bool:
	const PATH_ANIMATIONS := [2, 3, 4, 78, 79, 84, 85, 86, 87]
	return (animation & 65535) in PATH_ANIMATIONS

static func facing(value) -> Vector3:
	if value is Dictionary:
		if value.has("vector"):
			return vector(value.vector)
		var angle := float(value.get("yaw", 0)) * PI / 180.0
		return Vector3(-sin(angle), cos(angle), 0)
	return vector(value)

func ensure(id: int, state: Dictionary) -> Dictionary:
	if objects.has(id):
		return objects[id]
	if not state.has("position"):
		return {}
	var direction := facing(state.get("orientation", [1, 0, 0]))
	var animation := int(state.get("animation", 0))
	var entry := {"lifetime": next_lifetime, "position": vector(state.position), "render": vector(state.position), "orientation": direction, "targetOrientation": direction, "animation": animation, "restingBase": animation if CombatAnimation.category(5, animation) == 1 else 0, "walkRate": state.get("walkRate", 0), "runRate": state.get("runRate", 0), "path": [], "cursor": 0, "acceleration": 0.0, "correction": 0, "script": 0, "factor": 1.0, "newPath": 1, "active": false, "modelType": state.get("modelType", 1), "walkDistance": state.get("walkDistance", 0), "runDistance": state.get("runDistance", 0)}
	entry.facingTarget=int(state.get("facingTarget",0x7f000000))
	if stock_gait_presentation:
		_admit_stock_gait(entry)
	entry._position_notification_lifetime=_position_next_token
	_position_next_token+=1
	next_lifetime += 1
	objects[id] = entry
	return entry

func configure(rows: Array) -> void:
	_position_scope+=1
	objects.clear()
	remainder_ms = 0.0
	for row in rows:
		var state: Dictionary = row.state
		var entry := ensure(int(row.id), state)
		var notification_lifetime: int=entry._position_notification_lifetime
		for key in state:
			entry[key] = state[key]
		entry.erase("_shadow_support_normal")
		# This identity belongs to this physical local state, never to a saved
		# row or incoming packet which may carry a reused ordinary lifetime.
		entry._position_notification_lifetime=notification_lifetime
		for key in ["position", "render", "orientation", "targetOrientation", "previewFacing", "movementDirection"]:
			if entry.has(key):
				entry[key] = vector(entry[key])
		entry.path = entry.get("path", []).map(vector)
		if stock_gait_presentation:
			_admit_stock_gait(entry)
		next_lifetime = maxi(next_lifetime, int(entry.lifetime) + 1)

func adopt(rows: Array) -> void:
	for row in rows:
		var id := int(row.id)
		var source: Dictionary = row.state
		var entry := ensure(id, source)
		for key in ["modelType", "walkDistance", "runDistance"]:
			if source.has(key):
				entry[key] = source[key]

static func _admit_stock_gait(state: Dictionary) -> void:
	# Stock SetBaseAnimation installs secondary walk only for base animation 4.
	state._stock_secondary_gait = 2 if int(state.animation) == 4 else 0
	_invalidate_stock_gait_sample(state)

static func _invalidate_stock_gait_sample(state: Dictionary) -> void:
	var gait: Variant = state.get("gait")
	if gait is Dictionary:
		gait.erase("source_animation")
		gait.erase("secondary_animation")

static func released_terminal_sequence_matches(state: Dictionary, changes: Dictionary) -> bool:
	if bool(state.get("driveHeld",true)) or not state.has("driveSentSequence"):
		return false
	if int(changes.get("actionFlag",-1)) != int(state.driveSentSequence) or int(changes.get("animation",-1)) not in [0,1]:
		return false
	var path: Variant=changes.get("path")
	if not path is Array or not path.is_empty():
		return false
	var position: Variant=changes.get("position")
	if position is Vector3:
		return position.is_finite()
	if not position is Array or position.size()!=3:
		return false
	for value in position:
		if not (value is int or value is float) or not is_finite(float(value)):
			return false
	return true

enum PathAdmission { REPAIR, RETAINED, RESTED, STALE }

static func movement_sequence_stale(state: Dictionary, changes: Dictionary, stock_receive: bool = false) -> bool:
	var incoming := int(changes.get("actionFlag", 0))
	return int(state.script) != 0 and incoming != 0 and (stock_receive or state.has("driveSequence")) and incoming != int(state.get("driveSequence", 0))

static func apply_path_rate(state: Dictionary, changes: Dictionary) -> void:
	state.script = int(bool(changes.get("field8F4", 0)) or state.script != 0)
	state.factor = f(float(changes.get("field8EC", 1)))

static func endpoint_matches(point: Vector3, endpoint: Vector3) -> bool:
	var xy_delta := Vector3(point.x - endpoint.x, point.y - endpoint.y, 0.0)
	return length32(xy_delta) <= f(0.001)

func observe_locomotion_path(id: int, changes: Dictionary, initial: Dictionary, stock_receive: bool = false) -> int:
	observe(id, changes, false, initial, true, stock_receive)
	var state: Dictionary = objects[id]
	apply_path_rate(state, changes)
	if stock_gait_presentation:
		_invalidate_stock_gait_sample(state)
	var retained: Array = state.path
	if not retained.is_empty():
		var endpoint := vector(changes.path.back())
		if endpoint_matches(retained.back(), endpoint):
			# The stock reader can select rest here even when the repair
			# helper would reject the sequence. It keeps the stored path.
			if endpoint_matches(state.render, endpoint):
				state.animation = state.restingBase
				if stock_gait_presentation:
					_admit_stock_gait(state)
				state.previewBase = false
				state.previewAnimationPending = false
				return PathAdmission.RESTED
			return PathAdmission.RETAINED
	return PathAdmission.STALE if movement_sequence_stale(state, changes, stock_receive) else PathAdmission.REPAIR

func observe(id: int, changes: Dictionary, created: bool = false, initial: Dictionary = {}, defer_path: bool = false, stock_receive: bool = false) -> void:
	if created:
		objects.erase(id)
	var state := ensure(id, initial if not initial.is_empty() else changes)
	if state.is_empty():
		return
	# Stock's observation byte and look-bearing fields are independent of
	# whether this packet is allowed to replace the predicted path.
	if changes.has("actionFlag"):
		state.receivedDriveSequence = int(changes.actionFlag)
	if changes.has("facingTarget"):
		state.facingTarget = int(changes.facingTarget)
	if changes.has("orientation"):
		state.targetOrientation = facing(changes.orientation)
		if created:
			state.orientation = state.targetOrientation
	var stale := movement_sequence_stale(state, changes, stock_receive)
	# A final unsent preview can advance the local sequence past the last wire
	# request. After release, only that known wire request's complete idle reply
	# may retire prediction; held input and other stale updates keep their guard.
	var released_terminal: bool=not stock_receive and stale and released_terminal_sequence_matches(state,changes)
	if stale and not released_terminal:
		for key in ["walkRate", "runRate"]:
			if changes.has(key):
				state[key] = changes[key]
		if stock_gait_presentation and (changes.has("walkRate") or changes.has("runRate")):
			_invalidate_stock_gait_sample(state)
		if not changes.has("animation") or int(changes.animation) in [0, 1, 2, 3, 4, 78, 79, 84, 85, 86, 87]:
			return
	if released_terminal:
		state.script=0
		state.releasedTerminalCorrections=int(state.get("releasedTerminalCorrections",0))+1
		state.releasedTerminalSequence=int(changes.actionFlag)
	if changes.has("animation") and not path_animation(int(changes.animation)):
		state.previewBase = false
		state.previewAnimationPending = false
	for key in ["walkRate", "runRate", "animation", "modelType", "walkDistance", "runDistance"]:
		if changes.has(key):
			state[key] = changes[key]
	if stock_gait_presentation:
		if changes.has("animation"):
			_admit_stock_gait(state)
		elif changes.has("path") or changes.has("walkRate") or changes.has("runRate"):
			_invalidate_stock_gait_sample(state)
	if changes.has("animation") and CombatAnimation.category(5, int(changes.animation)) == 1:
		# Preserve the admitted resting word for the stock terminal path restore.
		state.restingBase = int(changes.animation)
	if stock_receive and not defer_path:
		if not stale:
			_apply_stock_non_deferred_receive(id, state, changes)
		return
	if changes.has("path") and not defer_path:
		if not changes.path.is_empty():
			apply_path_rate(state, changes)
		if not changes.path.is_empty() and path_animation(int(state.animation)):
			var end := vector(changes.path[-1])
			if state.path.is_empty() or length32(state.path[-1] - end) > 0.001 or not state.active:
				state.path = changes.path.map(func(point): return Vector3(float(point[0]), float(point[1]), 0))
				state.cursor = 0
				state.newPath = 1
				state.active = true
		else:
			state.path = []
			state.cursor = 0
			state.active = false
	if changes.has("position") and not defer_path and (not state.active or not path_animation(int(state.animation))):
		var position := vector(changes.position)
		if length32(position - state.position) > f(0.0001):
			state.position = position
			state.correction = 512

func _apply_stock_non_deferred_receive(id: int, state: Dictionary, changes: Dictionary) -> void:
	var locomotion := path_animation(int(state.animation))
	if not locomotion:
		if not state.path.is_empty() or state.cursor != 0 or state.active:
			state.path = []
			state.cursor = 0
			state.active = false
	elif changes.has("path") and not changes.path.is_empty():
		apply_path_rate(state, changes)
		# Creation and first observation do not have a retained displayed
		# route to repair. Known actors are received through the repair arm.
		state.path = changes.path.map(vector)
		state.cursor = 0
		state.newPath = 1
		state.active = true
		return
	# Stock accepts an explicit zero waypoint count as a position-only arm,
	# but invokes the actual path clear only for the non-locomotion branch.
	var has_path: bool = locomotion and not state.path.is_empty() and not changes.has("path")
	if not has_path and changes.has("position"):
		_apply_stock_receive_position(id, state, vector(changes.position), changes.has("orientation"))

func _stock_receive_support(candidate: Vector3) -> Dictionary:
	if not support_query.is_valid():
		return {}
	# Unlike per-tick support, the receiver uses the wire/waypoint Z as
	# the remembered height for this one original support projection.
	var support: Variant = support_query.call(candidate, candidate.z)
	if support is Dictionary and support.get("available", false) and support.get("position") is Vector3 \
			and support.position.is_finite() and support.get("normal") is Vector3 and support.normal.is_finite():
		return support
	return {}

func _apply_stock_receive_position(id: int, state: Dictionary, candidate: Vector3, has_orientation: bool) -> void:
	if not candidate.is_finite():
		return
	var support := _stock_receive_support(candidate)
	if not is_same(objects.get(id), state):
		return
	if not support.is_empty():
		candidate = support.position
	var position: Vector3 = state.position
	var render: Vector3 = state.render
	var simulation_changed := length32(position - candidate) > f(0.0001)
	if simulation_changed:
		state.position = candidate
		state.correction = 512
	var display_snap := length32(render) <= f(0.0001) or length32(render - candidate) >= 4.0
	if display_snap:
		state.render = candidate
		if has_orientation:
			state.orientation = state.targetOrientation
	if (simulation_changed or display_snap) and not support.is_empty():
		state._shadow_support_normal = support.normal
	# Apply the cut with the displayed actor. The camera can still follow
	# the previous pivot between packet receipt and pose publication.
	if display_snap and render != candidate:
		state.display_snapped = true

func accept_stock_received_path(id: int, result: Dictionary) -> void:
	if not objects.has(id):
		return
	var state: Dictionary = objects[id]
	# An exhausted stock repair projects the first new waypoint for its
	# support notification, then snaps to the separate authoritative pose.
	var support := _stock_receive_support(vector(result.path[0])) if result.has("reset") else {}
	if not is_same(objects.get(id), state):
		return
	accept_path(id, result)
	if not support.is_empty():
		state._shadow_support_normal = support.normal

func receive_retained_position(id: int, value: Variant) -> bool:
	# The admitted retained-A/first-U boundary bypasses correction and leaves
	# path, cursor, factor, animation and both sequence bytes in their owners.
	if not objects.has(id) or not value is Array or value.size() < 3: return false
	for axis in 3:
		var component: Variant = value[axis]
		if not (component is int or component is float) or not is_finite(float(component)):return false
	var point := Vector3(float(value[0]),float(value[1]),float(value[2]))
	if not point.is_finite(): return false
	var state: Dictionary = objects[id]
	if state.render != point:
		state.display_snapped = true
		note_display_pose_changed(id)
	state.position = point
	state.render = point
	return true

func accept_path(id: int, result: Dictionary, changes: Dictionary = {}) -> void:
	if not objects.has(id):
		return
	var state: Dictionary = objects[id]
	if result.has("reset"):
		state.position = vector(result.reset)
		if state.render != state.position: state.display_snapped = true
		state.render = state.position
	if not changes.is_empty():
		apply_path_rate(state, changes)
	state.path = result.path.map(vector)
	state.cursor = 0
	state.newPath = 1
	state.active = true
	if stock_gait_presentation:
		_invalidate_stock_gait_sample(state)

func preview(id: int, plan: Dictionary, target = null, mode: int = 2) -> void:
	if not objects.has(id) or target == null and mode != 2:
		return
	var state: Dictionary = objects[id]
	var held := mode == 2
	state.driveHeld = held
	state.previewBase = held
	state.finished = false
	state.animation = int(plan.animation)
	if stock_gait_presentation:
		_admit_stock_gait(state)
	state.previewAnimationPending = true
	if target == null:
		return # Rejected held input still selects its movement animation.
	state.script = int(held)
	state.newPath = 0
	if held:
		state.factor = f(float(plan.get("factor", 1)))
		state.previewFacing = vector(plan.facing)
		state.targetOrientation = state.previewFacing
	var end := vector(target)
	if state.path.size() == 2:
		state.path[0] = state.position
		state.path[1] = end
	else:
		state.path = [state.position,end]
	state.cursor = 0
	state.active = true

static func distance(state: Dictionary, dt: int) -> Dictionary:
	var animation := int(state.animation) & 65535
	var rate := f(1600.0001220703125) if animation in [78, 79] else f(float(state.walkRate if animation in [2, 3, 84, 85] else state.runRate))
	if state.script != 0:
		return {"distance": f(f(f(float(dt)) * f(rate * f(float(state.factor)))) / f(1e6)), "acceleration": 1.0, "rate": rate}
	var remaining := 0.0
	var last: Vector3 = state.position
	var path: Array=state.path
	var path_count:=path.size()
	var cursor:=int(state.cursor)
	if cursor<0:cursor=maxi(0,path_count+cursor)
	while cursor<path_count:
		var point: Vector3=path[cursor]
		remaining = f(remaining + length32(Vector3(f(point.x - last.x), f(point.y - last.y), 0)))
		last = point
		cursor+=1
	var half_second := f(f(rate * f(1000)) / f(2e6))
	var limit := 1.0
	if not half_second < remaining:
		var ratio := f(remaining / half_second) if half_second != 0 else 0.0
		limit = f((f(0.1) if ratio < f(0.01) else f(sqrt(ratio))) - f(f(float(dt)) / f(1000)))
	var old := f(float(state.acceleration))
	var next := limit
	if old <= 1:
		next = f(f(f(float(dt)) / (f(500) if state.newPath != 0 else f(1000))) + old)
		if limit <= next:
			next = limit
	var acceleration := f(0.1) if next < f(0.1) else next
	state.acceleration = acceleration
	return {"distance": f(f(f(f(f(float(dt)) * rate) * f(old + acceleration)) * f(0.5)) / f(1e6)), "acceleration": acceleration, "rate": rate}

func step_path(state: Dictionary, amount: float) -> Dictionary:
	var position: Vector3 = state.position
	var direction: Vector3 = state.orientation
	var done := false
	var path: Array=state.path
	var path_count:=path.size()
	while int(state.cursor) < path_count:
		var point: Vector3 = path[int(state.cursor)]
		var delta := Vector3(f(point.x - position.x), f(point.y - position.y), 0)
		var size := length32(delta)
		if amount <= size:
			if size <= f(0.01):
				position = point
			else:
				direction = normalized32(delta)
				position += direction * amount
			if int(state.cursor) == path_count - 1:
				done = length32(position - point) <= f(0.01)
			break
		amount = f(amount - size)
		position = point
		if size > f(0.01):
			direction = normalized32(delta)
		if int(state.cursor) == path_count - 1:
			done = true
			break
		state.cursor += 1
	if int(state.cursor) == path_count - 1 and state.script == 0:
		var end: Vector3 = path[-1]
		var remaining := length32(Vector3(f(end.x - state.position.x), f(end.y - state.position.y), 0))
		if remaining <= 1 and f(f(direction.x * state.orientation.x) + f(direction.y * state.orientation.y)) < f(-0.707):
			direction = -direction
			state.animation = 3
	return {"position": _resolve_path_support(state,position), "direction": direction, "done": done}

func _resolve_path_support(state: Dictionary,position: Vector3) -> Vector3:
	if support_query.is_valid():
		support_stats.queries+=1
		var support_began:=FrameProfile.begin()
		var trace := Trace.begin("motion.support", -1, -1, -1, -1, "", "network_motion.gd:_resolve_path_support") if Trace.active else 0
		var support: Variant=support_query.call(position,state.position.z)
		FrameProfile.finish("world_motion_support_scene_ms",support_began)
		if support is Dictionary and support.get("available") is bool and support.available and support.get("position") is Vector3 and support.position.is_finite() and support.get("normal") is Vector3 and support.normal.is_finite():
			position=support.position
			# The native pose writer sends this same admitted support normal to
			# CNWCObject+0x208 for its retained shadowblob orientation.
			if support.normal != state.get("_shadow_support_normal", Vector3.BACK):
				state._shadow_support_normal = support.normal
			support_stats.available+=1; support_stats.last_reason=""
			if trace: Trace.end(trace, "applied")
		else:
			# An unprepared/retired provider has not executed a native no-hit
			# branch. Retain the previous displayed support instead of inventing
			# a zero/9 floor or grounding the actor on an unrelated base WOK.
			position.z=state.position.z
			if support is Dictionary and support.get("available") is bool and not support.available:
				support_stats.unavailable+=1; support_stats.last_reason=str(support.get("reason","Support projection unavailable"))
			else:
				support_stats.malformed+=1; support_stats.last_reason="Malformed client support projection"
			if trace: Trace.end(trace, "rejected")
	else:
		var height_began:=FrameProfile.begin()
		position.z = f(float(height_query.call(position, state.position.z))) if height_query.is_valid() else state.position.z
		FrameProfile.finish("world_motion_support_height_lane_ms",height_began)
	return position

func shadow_support_normal(id: int) -> Variant:
	# Default written by the native object constructor, in NWN coordinates.
	return objects[id].get("_shadow_support_normal", Vector3.BACK) if objects.has(id) else null

func support_snapshot() -> Dictionary:
	return support_stats.duplicate()

static func correct(state: Dictionary, position: Vector3, dt: int) -> Vector3:
	state.correctionCue = null
	var timer := int(state.correction)
	if dt >= timer:
		state.correction = 0
		return position
	state.correction = timer - dt
	var delta: Vector3 = state.position - state.render
	var xy := f(f(delta.x * delta.x) + f(delta.y * delta.y))
	var square := f(xy + f(delta.z * delta.z))
	if square < f(1e-5) or xy >= 16:
		state.correction = 0
		return position
	if int(state.get("visualAnimation", state.animation)) in [0, 1] and square >= f(0.04):
		var direction := normalized32(delta)
		var forward := normalized32(state.orientation)
		var dot := f(f(f(direction.y * forward.y) + f(direction.x * forward.x)) + f(direction.z * forward.z))
		var cross := f(f(direction.x * forward.y) - f(direction.y * forward.x))
		state.correctionCue = {"animation": (24 if dot >= f(0.707) else (25 if dot <= f(-0.707) else (27 if cross <= 0 else 26))), "type": 6, "duration": int(state.correction) & 65535}
	var ratio := f(f(float(state.correction)) / f(float(dt + int(state.correction))))
	return (state.render - position) * ratio + position

const TURN_ANIMATIONS := [0, 1, 53, 54]

static func _bearing_dot(old: Vector3, desired: Vector3) -> float:
	var products := old * desired
	return f(f(products.y + products.x) + products.z)

static func _turn_sign(old: Vector3, desired: Vector3) -> float:
	var cross := Vector2(old.x * desired.y, old.y * desired.x)
	return -1.0 if f(cross.x - cross.y) < 0.0 else 1.0

static func facing_step(old: Vector3, target: Vector3, animation: int, dt: int, options: Dictionary = {}) -> Dictionary:
	var desired := normalized32(Vector3(target.x, target.y, 0))
	var dot := _bearing_dot(old, desired)
	var sign := _turn_sign(old, desired)
	var requests: Array = []
	if dot < 1 and animation in TURN_ANIMATIONS:
		if dot >= f(0.99):
			return {"orientation": old, "target": desired, "requests": requests}
		var base := int(options.get("restored", 0)) if animation in [53, 54] else animation
		if base == 0 and options.get("model", true) and int(options.get("modelType", 1)) == 1:
			requests.append(80 if sign < 0 else 81)
		elif base == 1:
			requests.append(82 if sign < 0 else 83)
	return {"orientation": _turn(old, desired, dot, animation, dt, sign), "target": desired, "requests": requests}

static func facing_orientation_no_request(old: Vector3, target: Vector3, animation: int, dt: int) -> Vector3:
	# The caller has excluded the four animations that can request turns.
	# Keep every f32 rounding boundary and the original trig order.
	var desired := normalized32(Vector3(target.x, target.y, 0))
	var dot := _bearing_dot(old, desired)
	# cos(angle) cannot exceed one. Even a settled bearing still takes the
	# final normalization, preserving signed zeros and f32 rounding.
	if dot >= 1.0:
		return normalized32(desired)
	return _turn(old, desired, dot, animation, dt)

static func _turn(old: Vector3, desired: Vector3, dot: float, animation: int, dt: int, sign: float = 0.0) -> Vector3:
	const SPEED_LIMITS := Vector2(0.55, 1.55)
	var speed := f(f(1 - dot) * 3)
	if animation == 4:
		speed = f(speed + speed)
	speed = SPEED_LIMITS.x if speed <= SPEED_LIMITS.x else minf(SPEED_LIMITS.y, speed)
	var angle := f(f(f(f(float(dt)) * speed) * 4000) / 1e6)
	var next := desired
	if dot < f(cos(angle)):
		# Request-free movement only needs a turn direction on this branch.
		if sign == 0.0: sign = _turn_sign(old, desired)
		var signed := f(angle * sign)
		var angle_cs := Vector2(cos(signed), sin(signed))
		var first := angle_cs * old.x
		var second := angle_cs * old.y
		next = Vector3(first.x - second.y, first.y + second.x, 0)
	return normalized32(next)

func update_facing_target(id: int,state: Dictionary) -> void:
	# Original model update 0x1407fcdd6..0x1407fcedd resolves owner+0x3a8
	# and writes the horizontal target direction before 0x140807690 turns.
	# The ordinary path direction still wins while a movement path is active.
	var target:=int(state.get("facingTarget",0x7f000000))
	if target==0x7f000000 or target==id or not facing_target_query.is_valid(): return
	var trace := Trace.begin("motion.facing", id, _trace_life(id), target, _trace_life(target), "", "network_motion.gd:update_facing_target") if Trace.active else 0
	var point: Variant=facing_target_query.call(target)
	if trace: Trace.end(trace, "read" if point is Vector3 and point.is_finite() else "miss")
	if not point is Vector3 or not point.is_finite():
		# Native failed lookup restores current facing through the orientation
		# setter. Do not keep turning toward a removed/replaced area's position.
		state.targetOrientation=state.orientation
		return
	var delta: Vector3=point-state.position
	if length32(delta)<=f(0.0001): return
	delta.z=0
	# A vertically coincident target supplies no usable planar bearing.
	if length32(delta)>0: state.targetOrientation=normalized32(delta)
func update(seconds: float) -> void:
	if not is_finite(seconds) or seconds < 0:
		return
	var elapsed := seconds * 1000 + remainder_ms
	var dt := int(elapsed)
	last_delta_ms=dt
	last_delta_frame=Engine.get_process_frames()
	remainder_ms = elapsed - dt
	var notify:=positions_changed.has_connections()
	# Each update owns its triples (id, exact state, captured position).
	# A support or facing callback can start a nested update before emission.
	var pending: Variant=[] if notify else null
	var notify_scope:=_position_scope
	_position_update+=1
	var notify_update:=_position_update
	var diagnostics:=collect_diagnostics
	var evaluated:=0;var settled:=0;var cardinal_rows:=0;var deadband_rows:=0;var full_steps:=0;var active_rows:=0;var correcting:=0;var targeted:=0
	has_complete_display_changes = true
	var solve_began:=FrameProfile.begin()
	if use_native_batch:
		if _native_motion_method.is_empty():
			_native_motion_method=NATIVE_MOTION_VALUES if ClassDB.class_has_method("NwnParticleKernel", NATIVE_MOTION_VALUES) else NATIVE_MOTION
		var step:=_advance_row_values.bind(dt,pending) if _native_motion_method==NATIVE_MOTION_VALUES else _advance_row.bind(dt,pending)
		var totals: Dictionary=ClassDB.class_call_static("NwnParticleKernel",_native_motion_method,objects,step,diagnostics,dt)
		if track_display_changes:
			# Older kernels can settle facing without reporting IDs.
			has_complete_display_changes = bool(totals.completed) and totals.has("display_facing_changes")
			if has_complete_display_changes:
				for id: int in totals.display_facing_changes:
					note_display_pose_changed(id)
		if not totals.completed:
			push_error("Native world motion batch stopped before completing")
		if diagnostics:
			evaluated=totals.rows; active_rows=totals.active; correcting=totals.correcting; targeted=totals.targeted
			settled=totals.settled; cardinal_rows=totals.cardinal; deadband_rows=totals.deadband; full_steps=totals.full
			native_batch_counts=Vector2i(int(totals.native_settled),int(totals.native_paths))
	else:
		for id in objects:
			var state: Dictionary = objects[id]
			if diagnostics:
				evaluated+=1
				if state.active:active_rows+=1
				if int(state.correction)!=0:correcting+=1
			var facing_target:=int(state.get("facingTarget",0x7f000000))
			if diagnostics and facing_target!=0x7f000000 and facing_target!=int(id):targeted+=1
			var branch:=_advance_row_values(int(id),state,false,0,0,0.0,0.0,Vector3.ZERO,Vector3.ZERO,false,dt,pending)
			if diagnostics:
				if branch!=0: settled+=1
				if branch==1: cardinal_rows+=1
				if branch==3: deadband_rows+=1
				if branch==0: full_steps+=1
	FrameProfile.finish("world_motion_solve_inclusive_ms",solve_began)
	if diagnostics:
		evaluation_stats.updates+=1
		evaluation_stats.rows+=evaluated
		evaluation_stats.stationary_settled+=settled
		evaluation_stats.facing_steps+=full_steps
		evaluation_stats.stationary_cardinal+=cardinal_rows
		evaluation_stats.stationary_deadband+=deadband_rows
		evaluation_stats.last_rows=evaluated
		evaluation_stats.last_stationary_settled=settled
		evaluation_stats.last_facing_steps=full_steps
		evaluation_stats.last_active=active_rows
		evaluation_stats.last_correcting=correcting
		evaluation_stats.last_targeted=targeted
	if notify and not pending.is_empty():
		var publish_began:=FrameProfile.begin()
		_publish_positions(pending,notify_scope,notify_update)
		FrameProfile.finish("world_motion_position_publish_inclusive_ms",publish_began)

# Installed kernels without the typed method deliver the same row inputs as
# a Dictionary. Only this adapter decodes that compatibility carrier.
func _advance_row(id: int,state: Dictionary,native_path: Variant,dt: int,pending: Variant) -> int:
	if native_path is Dictionary:
		return _advance_row_values(id,state,true,native_path.cursor,native_path.animation,native_path.acceleration,
			native_path.rate,native_path.position,native_path.direction,native_path.done,dt,pending)
	return _advance_row_values(id,state,false,0,0,0.0,0.0,Vector3.ZERO,Vector3.ZERO,false,dt,pending)

# Return the settled-facing branch for the frame counters. Active path and
# support callbacks execute at the original row boundary for every ingress.
func _advance_row_values(id: int,state: Dictionary,has_native_path: bool,cursor: int,animation: int,
		acceleration: float,rate: float,position: Vector3,direction: Vector3,done: bool,dt: int,pending: Variant) -> int:
	var previous_render: Vector3
	var previous_facing: Vector3
	if track_display_changes or Trace.active:
		previous_render = state.render
		previous_facing = state.orientation
	var facing_target:=int(state.get("facingTarget",0x7f000000))
	state.correctionCue = null
	var notify: bool=pending!=null
	var source_animation := int(state.animation)
	var advances_path: bool = state.active and not state.path.is_empty() and path_animation(source_animation)
	var trace := 0
	if Trace.active:
		var reason := "path" if advances_path else ("correction" if int(state.correction) != 0 else "facing")
		trace = Trace.begin("motion.update", id, _trace_life(id), -1, -1,
			"%s:row:%d" % [reason, state.get("_position_notification_lifetime", -1)], "network_motion.gd:_advance_row_values")
	if advances_path:
		var prior_position: Variant=state.position if notify else null
		if has_native_path:
			if state.script==0: state.acceleration=acceleration
			if state.cursor!=cursor: state.cursor+=cursor-int(state.cursor)
			if state.animation!=animation: state.animation=animation
			position=_resolve_path_support(state,position)
		else:
			var gait:=distance(state,dt)
			var step:=step_path(state,float(gait.distance))
			position=step.position
			direction=step.direction
			rate=gait.rate
			acceleration=gait.acceleration
			done=step.done
		state.position = position
		state.render = correct(state, position, dt)
		state.movementDirection = direction
		if stock_gait_presentation and int(state.animation) != source_animation:
			_admit_stock_gait(state)
		state.gait = {"animation": state.animation, "rate": rate, "script": state.script, "factor": state.factor, "acceleration": acceleration}
		if stock_gait_presentation:
			state.gait.source_animation = source_animation
			state.gait.secondary_animation = int(state.get("_stock_secondary_gait", 0))
		if done:
			state.active = false
			state.acceleration = 0.0
			state.script = 0
			state.finished = true
		if notify and state.position!=prior_position:
			var changes: Array = pending
			changes.append(id)
			changes.append(state)
			changes.append(state.position)
	elif int(state.correction) != 0:
		state.render = correct(state, state.position, dt)
	# Most creatures have no live facing target. The resolver returns
	# immediately for those rows; avoid its second Dictionary lookup and call.
	if facing_target!=0x7f000000 and facing_target!=int(id):
		update_facing_target(int(id),state)
	var target: Vector3 = state.targetOrientation
	if state.active and path_animation(int(state.animation)):
		target = state.get("previewFacing", state.orientation) if state.script != 0 and state.get("previewBase", false) else state.get("movementDirection", state.targetOrientation)
	# Exact native-math fixed bearing. General inputs keep f32 normalization: a
	# numerically equal input can still change by one float step, or carry
	# signed zero. No vector cache/approximate comparison masks that work.
	# For dot==1, the original turn branch cannot run (cos(angle)<=1),
	# and no animation requests are generated for any animation/dt.
	if not state.active:
		var old: Vector3=state.orientation
		# Unit cardinal inputs have length1 exactly in the original f32
		# arithmetic. Copy the *target's* zero signs, not the old facing's.
		if old.is_finite() and (absf(target.x)==1.0 and target.y==0.0 and old.x==target.x or absf(target.y)==1.0 and target.x==0.0 and old.y==target.y):
			state.orientation=Vector3(target.x,target.y,0);state.facingTurn=null
			if track_display_changes:
				_record_display_changes(id, state, previous_render, previous_facing)
			if trace: _trace_motion_result(trace, id, state, previous_render, previous_facing)
			return 1
		var desired:=normalized32(Vector3(target.x,target.y,0))
		var dot := _bearing_dot(old, desired)
		if dot==1.0:
			state.orientation=normalized32(desired);state.facingTurn=null
			if track_display_changes:
				_record_display_changes(id, state, previous_render, previous_facing)
			if trace: _trace_motion_result(trace, id, state, previous_render, previous_facing)
			return 2
		# Preserve the original idle/turn deadband, including its deliberate
		# unchanged old orientation rather than snapping to the target.
		if dot<1.0 and dot>=f(0.99) and int(state.get("visualAnimation",state.animation)) in TURN_ANIMATIONS:
			state.facingTurn=null
			if track_display_changes:
				_record_display_changes(id, state, previous_render, previous_facing)
			if trace: _trace_motion_result(trace, id, state, previous_render, previous_facing)
			return 3
	var visual_animation:=int(state.get("visualAnimation", state.animation))
	if stock_gait_presentation and advances_path and int(state.animation) == 4 and visual_animation == 2:
		# A secondary walk clip still turns with the stored run's coefficient.
		visual_animation = 4
	if visual_animation not in TURN_ANIMATIONS:
		state.orientation=facing_orientation_no_request(state.orientation,target,visual_animation,dt)
		state.facingTurn=null
	else:
		var facing_result := facing_step(state.orientation,target,visual_animation,dt,{"modelType":state.modelType,"restored":state.restingBase})
		state.orientation = facing_result.orientation
		state.facingTurn = null if facing_result.requests.is_empty() else facing_result.requests[0]
	if track_display_changes:
		_record_display_changes(id, state, previous_render, previous_facing)
	if trace: _trace_motion_result(trace, id, state, previous_render, previous_facing)
	return 0

func _trace_motion_result(trace: int, id: int, state: Dictionary, before: Vector3, facing_before: Vector3) -> void:
	if not is_same(objects.get(id), state):
		Trace.end(trace, "invalidated")
	else:
		var moved: bool = state.render != before or display_bearing_changed(facing_before, state.orientation)
		Trace.end(trace, "changed" if moved else "unchanged")

func _publish_positions(pending: Array,scope: int,revision: int) -> void:
	if scope!=_position_scope or revision!=_position_update:return
	var rows: Array=[]
	var states: Dictionary={}
	for offset in range(0, pending.size(), 3):
		var id: int = pending[offset]
		var state: Dictionary = pending[offset + 1]
		if not is_same(objects.get(id), state): continue
		var point: Variant=state.get("position")
		var lifetime: Variant=state.get("lifetime")
		if not point is Vector3 or not point.is_finite() or point!=pending[offset + 2] or not (lifetime is int or lifetime is float and is_finite(lifetime)):continue
		rows.append({"id":id,"native_position":point,"lifetime":lifetime,"motion_lifetime":state._position_notification_lifetime,"motion_epoch":scope,"update":revision})
		states[id]=state
	if rows.is_empty():return
	var prior_emitting:=_position_emitting
	var prior_states:=_position_emission_states
	_position_emitting=true
	_position_emission_states=states
	var emit_began:=FrameProfile.begin()
	var trace := Trace.begin("motion.positions", -1, -1, -1, -1, str(rows.size()), "network_motion.gd:_publish_positions") if Trace.active else 0
	positions_changed.emit(rows)
	if trace: Trace.end(trace, "submitted" if scope == _position_scope and revision == _position_update else "invalidated")
	FrameProfile.finish("world_motion_position_signal_ms",emit_began)
	_position_emission_states=prior_states
	_position_emitting=prior_emitting

func position_change_is_current(row: Dictionary) -> bool:
	if not _position_emitting or not row.get("id") is int or row.get("motion_epoch")!=_position_scope or row.get("update")!=_position_update:return false
	var state: Variant=objects.get(row.id)
	if not state is Dictionary or not row.get("motion_lifetime") is int or row.motion_lifetime!=state.get("_position_notification_lifetime") or row.get("lifetime")!=state.get("lifetime"):return false
	if not is_same(state,_position_emission_states.get(row.id)):return false
	var point: Variant=row.get("native_position")
	return point is Vector3 and point.is_finite() and point==state.get("position")

func pose(id: int) -> Dictionary:
	if not objects.has(id):
		return {}
	var state: Dictionary = objects[id]
	var render_position: Vector3 = state.render
	var orientation: Vector3 = state.orientation
	return {"position": Vector3(render_position.x, render_position.z, -render_position.y), "rotation": -atan2(orientation.x, orientation.y)}

func finish_frame(id: int) -> void:
	var state: Dictionary = objects[id]
	if state.get("finished", false):
		state.finished = false
		state.animation = state.restingBase
		if stock_gait_presentation:
			_admit_stock_gait(state)

func gait_speed(id: int, clip_seconds: float) -> float:
	var state: Dictionary = objects[id]
	if not state.active or not state.has("gait") or clip_seconds <= 0:
		return 1.0
	var gait: Dictionary = state.gait
	var animation:=int(state.animation)
	var creep: bool = (animation & 65535) in [78, 79]
	var rate := f(1600.0001220703125) if creep else f(float(gait.rate))
	var scales := f(f(float(state.get("scale", 1))) * f(float(state.get("scale2", 1))))
	var stride := f(0.8) if creep else f(scales * f(float(state.walkDistance if animation in [2, 3, 84, 85] else state.runDistance)))
	if stride <= 0:
		return 1.0
	var length_ms := f(f(clip_seconds) * 1000)
	var effective := f(rate * f(float(gait.factor))) if gait.script != 0 else rate
	var speed := f(f(effective / 1000) / f(f(stride * 1000) / length_ms))
	return speed if gait.script != 0 else f(speed * f(float(gait.acceleration)))
