extends RefCounted
# Cosmetic two-joint leg solve. Authored locals are restored before the
# next playback tick, so sparse pose writes keep their original state.
const FULL_DISTANCE := 16.0
const MAX_DISTANCE := 24.0
const MAX_STEP := 0.28
const SAMPLE_INTERVAL := 0.075
const LIFT_BLEND := 0.12
const EPSILON := 0.0001

class Leg extends RefCounted:
	var thigh: Node3D
	var shin: Node3D
	var foot: Node3D
	var saved: Array[Basis] = []
	var published: Array[Basis] = []
	var point := Vector3.INF
	var normal := Vector3.UP
	var floor_height := INF
	var sample_left := 0.0
	var lift := 0.0
	var tilt := Quaternion.IDENTITY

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
	for leg in _legs:
		if leg.saved.is_empty():
			continue
		var bones := [leg.thigh, leg.shin, leg.foot]
		for index in bones.size():
			var bone: Node3D = bones[index]
			# A later pose writer may have already replaced the correction.
			if is_instance_valid(bone) and bone.basis == leg.published[index]:
				bone.basis = leg.saved[index]
		leg.saved.clear()
		leg.published.clear()

func apply(delta: float) -> void:
	if _legs.is_empty() or not is_instance_valid(_actor) or not _actor.is_visible_in_tree() or not _eligible.is_valid() or _eligible.call() != true:
		_clear_samples()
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
	var distance_weight := 1.0 - smoothstep(FULL_DISTANCE, MAX_DISTANCE, sqrt(distance_squared))
	var low_foot := minf(_legs[0].foot.global_position.y, _legs[1].foot.global_position.y)
	for leg in _legs:
		var point := leg.foot.global_position
		_sample_floor(leg, point, origin.y, delta)
		var planted := 1.0 - smoothstep(0.03, LIFT_BLEND, point.y - low_foot)
		var offset := leg.floor_height - origin.y
		if not is_finite(offset) or absf(offset) > MAX_STEP:
			leg.lift = 0.0
			leg.tilt = Quaternion.IDENTITY
			continue
		var weight := planted * distance_weight
		var blend := clampf(delta * 18.0, 0.0, 1.0)
		leg.lift = lerpf(leg.lift, offset * weight, blend)
		var surface_tilt := Quaternion(Vector3.UP, leg.normal)
		leg.tilt = leg.tilt.slerp(Quaternion.IDENTITY.slerp(surface_tilt, weight), blend)
		_solve(leg, point + Vector3.UP * leg.lift)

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
		return
	leg.point = point
	leg.sample_left = SAMPLE_INTERVAL
	leg.floor_height = INF
	if not _support.is_valid():
		return
	var hit: Variant = _support.call(point, reference_height)
	if not hit is Dictionary or hit.get("available") != true or hit.get("branch", "") in ["missing_area", "missing_scene", "missing_tile", "no_hit"]:
		return
	var position: Variant = hit.get("position")
	var normal: Variant = hit.get("normal")
	if not position is Vector3 or not position.is_finite() or not normal is Vector3 or not normal.is_finite():
		return
	# Stock polygon hits provide height but leave the normal at zero.
	var surface := Vector3.UP if normal == Vector3.ZERO else Vector3(normal.x, normal.z, -normal.y).normalized()
	if surface.y < 0.8:
		return
	leg.floor_height = position.z
	leg.normal = surface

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

	leg.saved.assign([leg.thigh.basis, leg.shin.basis, leg.foot.basis])
	var foot_basis := leg.foot.global_basis
	var hip_rotation := Quaternion((knee - hip).normalized(), (knee_goal - hip).normalized())
	leg.thigh.basis = thigh_parent.global_basis.inverse() * Basis(hip_rotation) * leg.thigh.global_basis
	var moved_knee := leg.shin.global_position
	var knee_rotation := Quaternion((leg.foot.global_position - moved_knee).normalized(), (ankle_goal - moved_knee).normalized())
	leg.shin.basis = leg.thigh.global_basis.inverse() * Basis(knee_rotation) * leg.shin.global_basis
	leg.foot.basis = leg.shin.global_basis.inverse() * Basis(leg.tilt) * foot_basis
	leg.published.assign([leg.thigh.basis, leg.shin.basis, leg.foot.basis])

static func _uniform_basis(value: Basis) -> bool:
	var scale := value.get_scale()
	return value.is_finite() and value.determinant() > EPSILON \
		and absf(scale.x - scale.y) < 0.001 and absf(scale.x - scale.z) < 0.001
