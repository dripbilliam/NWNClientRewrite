extends RefCounted
## Area shadow publication order for admitted direction messages and phase clocks.

const Scalar = preload("res://systems/area_environment_state.gd")
const WorldTime = preload("res://systems/native_data/world_timer.gd")
const UINT32_MAX := 0xffffffff
const MIN_LIMIT := 1
const MAX_LIMIT := 3
const DEFAULT_LIMIT := 3
const STATIC_PROJECTION_DOT := 0.9998477101325989
const INTERPOLATING_STATIC_PROJECTION_DOT := 0.9961947202682495
const PARALLEL_DOT := 0.9999989867210388
const UNIT_MIN := 0.9999899864196777
const UNIT_MAX := 1.0000100135803223

enum Role { MOON, SUN }
enum Phase { NONE, DAY, NIGHT, DAWN, DUSK }
enum Kind { DIRECTION, LIGHT_LIMIT, REFRESH }

class Event extends RefCounted:
	var kind: Kind
	var night: bool
	var direction: Vector3
	var interpolating: bool
	var rebuild_static_projections: bool
	var projection_night: bool
	var limit: int
	var limit_from_setting: bool

class ProjectionHistory extends RefCounted:
	var world_id := 0
	var generation := -1
	var accepted_direction := Vector3.ZERO

	func claim(id: int, area_generation: int) -> bool:
		if area_generation < generation or (area_generation == generation and id != world_id):
			return false
		world_id = id
		generation = area_generation
		return true

var _world: WeakRef
var _generation := -1
var _projection_history: ProjectionHistory
var _closed := false
var _cycle := false
var _night := false
var _transition := Phase.NONE
var _configured_limit := DEFAULT_LIMIT
var _applied_limit := MIN_LIMIT
var _applied_from_setting := false
var _pending_limit := false
var _calendar: Dictionary = {}
var _active_direction := Vector3.ZERO
var _projection_night := false
var _latest_static_rebuild: Event
var _directions: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _targets: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _remaining: Array[int] = [0, 0]
var _events: Array[Event] = []

func configure(world: Node, generation: int, cycle: bool, night: bool,
		moon: Vector3, sun: Vector3, configured_limit: int, projection_history: ProjectionHistory = null) -> bool:
	if _world != null or not is_instance_valid(world) or generation < 0:
		return false
	if not moon.is_finite() or not sun.is_finite() or configured_limit < MIN_LIMIT or configured_limit > MAX_LIMIT:
		return false
	_world = weakref(world)
	_generation = generation
	_cycle = cycle
	_night = night
	_directions[Role.MOON] = moon
	_directions[Role.SUN] = sun
	_configured_limit = configured_limit
	if not _in_scope(): return false
	_projection_history = projection_history if projection_history != null else ProjectionHistory.new()
	if not _projection_history.claim(world.get_instance_id(), generation):
		close()
		return false
	# Area entry applies its authored night state before the module time setter.
	_steady(night)
	return true

func _in_scope() -> bool:
	var owner: Node = _world.get_ref() if _world != null else null
	return (not _closed and is_instance_valid(owner) and owner.is_inside_tree() and owner.get("generation") == _generation
		and not owner.get("closed") and not owner.get("retiring"))

func matches(world_id: int, generation: int) -> bool:
	return _in_scope() and generation == _generation and _world.get_ref().get_instance_id() == world_id

func matches_steady_direction(world_id: int, generation: int, direction: Vector3, night: bool) -> bool:
	return (matches(world_id,generation) and _transition == Phase.NONE and _night == night
		and _projection_night == night and _active_direction == direction
		and _remaining[Role.MOON] == 0 and _remaining[Role.SUN] == 0)

func set_configured_limit(value: int) -> bool:
	if not _in_scope() or value < MIN_LIMIT or value > MAX_LIMIT: return false
	_configured_limit = value
	return true

func synchronize_unobserved_limit(value: int) -> bool:
	if not set_configured_limit(value):
		return false
	# A direction update can allocate the clock before the scene attaches.
	# Replace the seed only when the area selected the saved count.
	if _applied_from_setting:
		_applied_limit = value
		for event in _events:
			if event.kind == Kind.LIGHT_LIMIT and event.limit_from_setting:
				event.limit = value
	return true

func request_configured_limit(value: int) -> bool:
	var changed := value != _configured_limit
	if not set_configured_limit(value):
		return false
	_pending_limit = _pending_limit or changed
	return true

func applied_limit() -> int:
	return _applied_limit if _in_scope() else 0

func active_direction() -> Vector3:
	return _active_direction

func projection_night() -> bool:
	return _projection_night

func latest_static_rebuild() -> Event:
	return _latest_static_rebuild if _in_scope() else null

func close() -> void:
	_closed = true
	_events.clear()
	_calendar.clear()
	_latest_static_rebuild = null

func stage_direction(role: int, direction: Vector3, seconds: float) -> bool:
	if not _in_scope() or role not in [Role.MOON, Role.SUN] or not direction.is_finite() or not is_finite(seconds):
		return false
	var duration := Scalar.f(seconds)
	if duration > 0:
		_targets[role] = direction
		_remaining[role] = _milliseconds(duration)
	else:
		_directions[role] = direction
		_remaining[role] = 0
		if role == _current_role(): _direction(role)
	return true

static func _milliseconds(seconds: float) -> int:
	var milliseconds := Scalar.f(seconds * 1000.0)
	# CVTTSS2SI saturates to INT64_MIN for overflow, and stock stores the low DWORD.
	if milliseconds >= 9223372036854775808.0: return 0
	return int(milliseconds) & UINT32_MAX

func receive_phase(phase: int) -> bool:
	if not _in_scope() or phase < Phase.NONE or phase > Phase.DUSK: return false
	if not _cycle: return true
	match phase:
		Phase.DAY: _steady(false)
		Phase.NIGHT: _steady(true)
		Phase.DAWN, Phase.DUSK:
			_steady(phase == Phase.DAWN)
			_transition = phase
			_emit(Kind.REFRESH)
	return true

func advance(elapsed: float, duration: float, direction_delta_ms: int) -> bool:
	if not _in_scope() or not is_finite(elapsed) or not is_finite(duration) or duration <= 0:
		return false
	if direction_delta_ms < 0 or direction_delta_ms > UINT32_MAX: return false
	if _transition != Phase.NONE: _advance_phase(Scalar.f(Scalar.f(elapsed) / Scalar.f(duration)))
	# The ordinary environment updater advances Moon then Sun after the
	# clock transition, even when the updated direction is currently inactive.
	for role in [Role.MOON, Role.SUN]:
		var remaining := _remaining[role]
		if remaining == 0: continue
		var complete := direction_delta_ms >= remaining
		if complete:
			_directions[role] = _targets[role]
			_remaining[role] = 0
		else:
			var fraction := Scalar.f(Scalar.f(direction_delta_ms) / Scalar.f(remaining))
			_directions[role] = interpolate(_directions[role], _targets[role], fraction)
			_remaining[role] -= direction_delta_ms
		if role == _current_role(): _direction(role, not complete)
	# CNWClientArea::Update applies the dirty setting after its transition
	# and direction work. Day keeps the dirty bit until the night branch.
	if _pending_limit and _night:
		_apply_limit(true)
		_pending_limit = false
	return true

func advance_calendar(elapsed: float, duration: float, day: int, time: int, day_length: int) -> bool:
	if (not _in_scope() or day < 0 or day > UINT32_MAX or day_length < 1 or day_length > UINT32_MAX
			or time < 0 or time >= day_length):
		return false
	var now := {"day": day, "time": time}
	var time_delta := 0
	if not _calendar.is_empty():
		var difference := WorldTime.subtract_world_times(now, _calendar, day_length)
		if not difference.get("outputsDefined", false):
			_calendar = now
			return false
		# Stock updates the saved calendar pair, then uses the time output
		# of SubtractWorldTimes for these timers, even across midnight.
		time_delta = difference.time
	if not advance(elapsed, duration, time_delta):
		return false
	_calendar = now
	return true

func drain_events() -> Array[Event]:
	var events := _events
	_events = []
	return events if _in_scope() else []

func _current_role() -> Role:
	return Role.MOON if _night else Role.SUN

func _steady(night: bool) -> void:
	_night = night
	_transition = Phase.NONE
	_direction(_current_role())
	_apply_limit(night)
	_emit(Kind.REFRESH)

func _advance_phase(progress: float) -> void:
	var next_night := _transition == Phase.DUSK
	var next_role := Role.MOON if next_night else Role.SUN
	if progress >= 1.0:
		# The completion paths call refresh before repositioning and before
		# publishing the night bit. Neither path rewrites the light limit.
		_emit(Kind.REFRESH)
		_direction(next_role)
		_night = next_night
		_transition = Phase.NONE
	elif progress >= 0.5 and _night != next_night:
		_direction(next_role)
		_apply_limit(next_night)
		_night = next_night
		_emit(Kind.REFRESH)

func _apply_limit(from_setting: bool) -> void:
	_applied_from_setting = from_setting
	_applied_limit = _configured_limit if from_setting else MIN_LIMIT
	var event := _emit(Kind.LIGHT_LIMIT, _applied_limit)
	event.limit_from_setting = from_setting

func _direction(role: Role, interpolating := false) -> void:
	var result := _emit(Kind.DIRECTION)
	_active_direction = _directions[role]
	result.direction = _active_direction
	result.interpolating = interpolating
	result.projection_night = _projection_night
	# The area always updates the physical Sun position. Only a qualifying
	# raw float32 dot invalidates the retained BSP projections.
	var threshold := INTERPOLATING_STATIC_PROJECTION_DOT if interpolating else STATIC_PROJECTION_DOT
	if (_projection_history.generation == _generation
			and _dot(_projection_history.accepted_direction, _active_direction) < threshold):
		_projection_history.accepted_direction = _active_direction
		result.rebuild_static_projections = true
		_latest_static_rebuild = result

func _emit(kind: Kind, limit := 0) -> Event:
	if kind == Kind.REFRESH:
		_projection_night = _night
	var result := Event.new()
	result.kind = kind
	result.night = _night
	result.limit = limit
	_events.append(result)
	return result

static func _dot(a: Vector3, b: Vector3) -> float:
	return Scalar.f(Scalar.f(Scalar.f(a.x * b.x) + Scalar.f(a.y * b.y)) + Scalar.f(a.z * b.z))

static func interpolate(from: Vector3, to: Vector3, fraction: float) -> Vector3:
	var dot := _dot(from, to)
	if absf(dot) > PARALLEL_DOT: return from
	var tangent := to - from * dot
	var length_squared := _dot(tangent, tangent)
	if length_squared == 0.0:
		tangent = Vector3.RIGHT
	elif length_squared < UNIT_MIN or length_squared > UNIT_MAX:
		tangent *= Scalar.f(sqrt(Scalar.f(1.0 / length_squared)))
	var angle := Scalar.f(Scalar.f(acos(dot)) * fraction)
	return from * Scalar.f(cos(angle)) + tangent * Scalar.f(sin(angle))
