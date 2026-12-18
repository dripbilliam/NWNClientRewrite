extends RefCounted
# Cosmetic two-joint leg solve. Authored locals are restored before the
# next playback tick, so sparse pose writes keep their original state.
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
static var feet_profile_enabled := OS.get_cmdline_user_args().has("--rig-feet-profile")
# A grouped writer cannot correct legs during body playback. Cues and the
# support callback must see the previous joints in their normal order.
static var compiled_legs := ClassDB.class_has_method(&"Node3D", &"nwn_try_solve_leg") \
	and not OS.get_cmdline_user_args().has("--rig-leg-solver=script")
var use_compiled_legs := compiled_legs
static var has_foot_session := ClassDB.class_has_method(&"Node3D", &"nwn_place_feet") \
	and ClassDB.class_has_method(&"Node3D", &"nwn_restore_feet") \
	and not OS.get_cmdline_user_args().has("--rig-feet-session=script")
var _boundary := Callable(self, &"_foot_boundary")
var solved_in_engine := 0
var _joint_poses: Array = [Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY]
const FULL_DISTANCE := 16.0
const MAX_DISTANCE := 24.0
const MAX_STEP := 0.28
const SAMPLE_INTERVAL := 0.075
const LIFT_BLEND := 0.12
const EPSILON := 0.0001
const UNAVAILABLE_BRANCHES := ["missing_area", "missing_scene", "missing_tile", "no_hit"]

class Leg extends RefCounted:
	# Both paths share the same state, including during a support callback.
	enum { CORRECTED, SAVED_THIGH, SAVED_SHIN, SAVED_FOOT, PUBLISHED_THIGH, PUBLISHED_SHIN, PUBLISHED_FOOT,
		POINT, NORMAL, FLOOR_HEIGHT, SAMPLE_LEFT, LIFT, TILT, THIGH, SHIN, FOOT }
	var fields: Array = [false, Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY,
		Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY, Vector3.INF, Vector3.UP,
		INF, 0.0, 0.0, Quaternion.IDENTITY, null, null, null]
	var corrected: bool:
		get: return fields[CORRECTED]
		set(value): fields[CORRECTED] = value
	var saved_thigh: Basis:
		get: return fields[SAVED_THIGH]
		set(value): fields[SAVED_THIGH] = value
	var saved_shin: Basis:
		get: return fields[SAVED_SHIN]
		set(value): fields[SAVED_SHIN] = value
	var saved_foot: Basis:
		get: return fields[SAVED_FOOT]
		set(value): fields[SAVED_FOOT] = value
	var published_thigh: Basis:
		get: return fields[PUBLISHED_THIGH]
		set(value): fields[PUBLISHED_THIGH] = value
	var published_shin: Basis:
		get: return fields[PUBLISHED_SHIN]
		set(value): fields[PUBLISHED_SHIN] = value
	var published_foot: Basis:
		get: return fields[PUBLISHED_FOOT]
		set(value): fields[PUBLISHED_FOOT] = value
	var point: Vector3:
		get: return fields[POINT]
		set(value): fields[POINT] = value
	var normal: Vector3:
		get: return fields[NORMAL]
		set(value): fields[NORMAL] = value
	var floor_height: float:
		get: return fields[FLOOR_HEIGHT]
		set(value): fields[FLOOR_HEIGHT] = value
	var sample_left: float:
		get: return fields[SAMPLE_LEFT]
		set(value): fields[SAMPLE_LEFT] = value
	var lift: float:
		get: return fields[LIFT]
		set(value): fields[LIFT] = value
	var tilt: Quaternion:
		get: return fields[TILT]
		set(value): fields[TILT] = value
	var thigh: Node3D:
		get: return fields[THIGH] if is_instance_valid(fields[THIGH]) else null
		set(value): fields[THIGH] = value
	var shin: Node3D:
		get: return fields[SHIN] if is_instance_valid(fields[SHIN]) else null
		set(value): fields[SHIN] = value
	var foot: Node3D:
		get: return fields[FOOT] if is_instance_valid(fields[FOOT]) else null
		set(value): fields[FOOT] = value

var _actor: Node3D
var _legs: Array[Leg] = []
var _support: Callable
var _eligible: Callable

func configure(rig: Node, actor: Node3D, id: int, support_query: Callable, pose_query: Callable) -> bool:
	if not is_instance_valid(actor) or not rig.has_method("node_for") or not support_query.is_valid() or not pose_query.is_valid():
		return false
	var pelvis: Node3D = rig.node_for(id, 0, "pelvis_g")
	if not is_instance_valid(pelvis):
		return false
	var legs: Array[Leg] = []
	for side in ["l", "r"]:
		var leg := Leg.new()
		leg.thigh = rig.node_for(id, 0, side + "thigh_g")
		leg.shin = rig.node_for(id, 0, side + "shin_g")
		leg.foot = rig.node_for(id, 0, side + "foot_g")
		if not _valid_chain(leg) or leg.thigh.get_parent() != pelvis:
			return false
		legs.append(leg)
	restore()
	_actor = actor
	_legs = legs
	_support = support_query
	_eligible = pose_query
	return true

static func _valid_chain(leg: Leg) -> bool:
	return is_instance_valid(leg.thigh) and is_instance_valid(leg.shin) and is_instance_valid(leg.foot) \
		and leg.shin.get_parent() == leg.thigh and leg.foot.get_parent() == leg.shin

func restore() -> void:
	# This runs before actor_animation starts, unlike apply() below.
	var began := FrameProfile.begin() if feet_profile_enabled else 0
	if has_foot_session and use_compiled_legs and began == 0 and _legs.size() == 2:
		if ClassDB.class_call_static(&"Node3D", &"nwn_restore_feet", _legs[0].fields, _legs[1].fields): return
	for leg in _legs:
		if not leg.corrected:
			continue
		# A later pose writer may have replaced only part of the correction.
		if is_instance_valid(leg.thigh) and leg.thigh.basis == leg.published_thigh:
			leg.thigh.basis = leg.saved_thigh
		if is_instance_valid(leg.shin) and leg.shin.basis == leg.published_shin:
			leg.shin.basis = leg.saved_shin
		if is_instance_valid(leg.foot) and leg.foot.basis == leg.published_foot:
			leg.foot.basis = leg.saved_foot
		leg.corrected = false
		if began > 0: FrameProfile.count("count_actor_animation_feet_restored_legs", 1)
	if began > 0:
		FrameProfile.finish("actor_animation_feet_restore_ms", began)
		FrameProfile.count("count_actor_animation_feet_restore_visits", 1)

func apply(delta: float) -> void:
	var detailed := feet_profile_enabled and FrameProfile.enabled
	if detailed: FrameProfile.count("count_actor_animation_feet_apply", 1)
	if _legs.is_empty() or not is_instance_valid(_actor) or not _actor.is_visible_in_tree() or not _eligible.is_valid():
		_clear_samples()
		return
	var eligibility_began := FrameProfile.begin() if detailed else 0
	var denied: bool = _eligible.call() != true
	if detailed:
		FrameProfile.finish("actor_animation_feet_eligibility_ms", eligibility_began)
		FrameProfile.count("count_actor_animation_feet_eligibility_queries", 1)
	if denied:
		_clear_samples()
		return
	if has_foot_session and use_compiled_legs and not detailed:
		var count: int = ClassDB.class_call_static(&"Node3D", &"nwn_place_feet",
			_actor, _legs[0].fields, _legs[1].fields, delta, _boundary, _joint_poses)
		if count >= 0:
			solved_in_engine += count
			return
	var camera := _actor.get_viewport().get_camera_3d()
	if not is_instance_valid(camera):
		_clear_samples()
		return
	var origin := _actor.global_position
	var distance_squared := camera.global_position.distance_squared_to(origin)
	if distance_squared >= MAX_DISTANCE * MAX_DISTANCE or not camera.is_position_in_frustum(origin + Vector3.UP * 0.6):
		_clear_samples()
		return
	if not _valid_chain(_legs[0]) or not _valid_chain(_legs[1]):
		_clear_samples()
		return
	if detailed: FrameProfile.count("count_actor_animation_feet_admitted", 1)
	var distance_weight := 1.0 - smoothstep(FULL_DISTANCE, MAX_DISTANCE, sqrt(distance_squared))
	var low_foot := minf(_legs[0].foot.global_position.y, _legs[1].foot.global_position.y)
	for leg in _legs:
		if not _valid_chain(leg): return
		var point := leg.foot.global_position
		_sample_floor(leg, point, origin.y, delta)
		if not _legs.has(leg) or not _valid_chain(leg): return
		# Continue sampling the floor, but skip the identity solve on level ground.
		if leg.floor_height == origin.y and leg.normal == Vector3.UP \
				and leg.lift == 0.0 and leg.tilt == Quaternion.IDENTITY:
			if detailed: FrameProfile.count("count_actor_animation_feet_flat", 1)
			continue
		var planted := 1.0 - smoothstep(0.03, LIFT_BLEND, point.y - low_foot)
		var offset := leg.floor_height - origin.y
		if not is_finite(offset) or absf(offset) > MAX_STEP:
			if detailed: FrameProfile.count("count_actor_animation_feet_invalid_floor", 1)
			leg.lift = 0.0
			leg.tilt = Quaternion.IDENTITY
			continue
		var weight := planted * distance_weight
		var blend := clampf(delta * 18.0, 0.0, 1.0)
		leg.lift = lerpf(leg.lift, offset * weight, blend)
		var surface_tilt := Quaternion(Vector3.UP, leg.normal)
		leg.tilt = leg.tilt.slerp(Quaternion.IDENTITY.slerp(surface_tilt, weight), blend)
		var solve_began := FrameProfile.begin() if detailed else 0
		var goal := point + Vector3.UP * leg.lift
		if not use_compiled_legs or not _try_compiled(leg, goal):
			_solve(leg, goal)
		if detailed:
			FrameProfile.finish("actor_animation_feet_solve_ms", solve_began)
			FrameProfile.count("count_actor_animation_feet_solve_attempts", 1)

func _foot_boundary(side: int, point: Vector3, height: float, _delta: float, solve: bool) -> bool:
	if _legs.size() != 2 or side < 0 or side > 1: return false
	var leg := _legs[side]
	if solve:
		# A support callback may have replaced or retired a joint.
		if not _valid_chain(leg): return false
		_solve(leg, point)
	else:
		# The engine already tested the timer and displacement before this miss.
		_refresh_floor(leg.fields, Vector3(point.x, -point.z, height), height)
	return _legs.size() == 2 and leg == _legs[side]

func _clear_samples() -> void:
	for leg in _legs:
		leg.sample_left = 0.0
		leg.point = Vector3.INF
		leg.floor_height = INF
		leg.lift = 0.0
		leg.tilt = Quaternion.IDENTITY

func _sample_floor(leg: Leg, foot: Vector3, reference_height: float, delta: float) -> void:
	leg.sample_left -= delta
	var point := Vector3(foot.x, -foot.z, reference_height)
	if leg.sample_left > 0.0 and leg.point.distance_squared_to(point) < 0.0256:
		if feet_profile_enabled and FrameProfile.enabled:
			FrameProfile.count("count_actor_animation_feet_cache_hits", 1)
		return
	_refresh_floor(leg.fields, point, reference_height)

func _refresh_floor(fields: Array, point: Vector3, reference_height: float) -> void:
	fields[Leg.POINT] = point
	fields[Leg.SAMPLE_LEFT] = SAMPLE_INTERVAL
	fields[Leg.FLOOR_HEIGHT] = INF
	if not _support.is_valid():
		return
	var began := FrameProfile.begin() if feet_profile_enabled else 0
	var hit: Variant = _support.call(point, reference_height)
	if began > 0:
		FrameProfile.finish("actor_animation_feet_support_ms", began)
		FrameProfile.count("count_actor_animation_feet_queries", 1)
	if not hit is Dictionary or hit.get("available") != true or hit.get("branch", "") in UNAVAILABLE_BRANCHES:
		return
	var position: Variant = hit.get("position")
	var normal: Variant = hit.get("normal")
	if not position is Vector3 or not position.is_finite() or not normal is Vector3 or not normal.is_finite():
		return
	# Stock polygon hits provide height but leave the normal at zero.
	var surface := Vector3.UP if normal == Vector3.ZERO else Vector3(normal.x, normal.z, -normal.y).normalized()
	if surface.y < 0.8:
		return
	fields[Leg.FLOOR_HEIGHT] = position.z
	fields[Leg.NORMAL] = surface

func _try_compiled(leg: Leg, goal: Vector3) -> bool:
	if absf(leg.lift) < EPSILON and leg.tilt.get_angle() < EPSILON:
		return true
	var result: int = ClassDB.class_call_static(&"Node3D", &"nwn_try_solve_leg",
		leg.thigh, leg.shin, leg.foot, goal, leg.tilt, _joint_poses)
	if result < 0: return false
	if result == 0: return true
	leg.saved_thigh = _joint_poses[0]
	leg.saved_shin = _joint_poses[1]
	leg.saved_foot = _joint_poses[2]
	leg.published_thigh = _joint_poses[3]
	leg.published_shin = _joint_poses[4]
	leg.published_foot = _joint_poses[5]
	leg.corrected = true
	solved_in_engine += 1
	if feet_profile_enabled and FrameProfile.enabled:
		FrameProfile.count("count_actor_animation_feet_solves", 1)
	return true

static func _solve(leg: Leg, goal: Vector3) -> void:
	if absf(leg.lift) < EPSILON and leg.tilt.get_angle() < EPSILON:
		return
	var thigh_parent: Node3D = leg.thigh.get_parent()
	if not is_instance_valid(thigh_parent) or not _uniform_basis(thigh_parent.global_basis) \
			or not _uniform_basis(leg.thigh.basis) or not _uniform_basis(leg.shin.basis):
		return
	var hip := leg.thigh.global_position
	var knee := leg.shin.global_position
	var ankle := leg.foot.global_position
	var upper := (knee - hip).length()
	var lower := (ankle - knee).length()
	var offset := goal - hip
	if minf(upper, lower) <= EPSILON or offset.length_squared() <= EPSILON * EPSILON:
		return
	var axis := offset.normalized()
	var distance := clampf(offset.length(), absf(upper - lower) + EPSILON, upper + lower - EPSILON)
	var bend := (knee - hip).slide(axis).normalized()
	if bend.is_zero_approx():
		var forward := axis.cross(leg.thigh.global_basis.x).normalized()
		bend = forward if forward.dot(-leg.foot.global_basis.z) >= 0.0 else -forward
	if bend.is_zero_approx():
		return
	var along := (upper * upper - lower * lower + distance * distance) / (2.0 * distance)
	var knee_goal := hip + along * axis + sqrt(maxf(0.0, upper * upper - along * along)) * bend
	var ankle_goal := hip + distance * axis

	leg.saved_thigh = leg.thigh.basis
	leg.saved_shin = leg.shin.basis
	leg.saved_foot = leg.foot.basis
	var foot_basis := leg.foot.global_basis
	var hip_rotation := Quaternion((knee - hip).normalized(), (knee_goal - hip).normalized())
	leg.thigh.basis = thigh_parent.global_basis.inverse() * Basis(hip_rotation) * leg.thigh.global_basis
	var moved_knee := leg.shin.global_position
	var knee_rotation := Quaternion((leg.foot.global_position - moved_knee).normalized(), (ankle_goal - moved_knee).normalized())
	leg.shin.basis = leg.thigh.global_basis.inverse() * Basis(knee_rotation) * leg.shin.global_basis
	leg.foot.basis = leg.shin.global_basis.inverse() * Basis(leg.tilt) * foot_basis
	leg.published_thigh = leg.thigh.basis
	leg.published_shin = leg.shin.basis
	leg.published_foot = leg.foot.basis
	leg.corrected = true
	if feet_profile_enabled and FrameProfile.enabled:
		FrameProfile.count("count_actor_animation_feet_solves", 1)

static func _uniform_basis(value: Basis) -> bool:
	var scale := value.get_scale()
	return value.is_finite() and value.determinant() > EPSILON \
		and absf(scale.x - scale.y) < 0.001 and absf(scale.x - scale.z) < 0.001
