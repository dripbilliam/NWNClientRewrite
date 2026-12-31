extends RefCounted

# CNWCCreature::AIUpdate 1407fc68a -> 14080fa60 selects a target. The
# subsequent 140803f20 resolves HEADTRACK, the Gobs and their named Parts.
# Coordinates here are NWN XYZ, before display smoothing and axis conversion.
const LookMath = preload("res://systems/native_render/creature_look_math.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const END := 0x7f000000
const KEEP := -1
const _NEXT := -2
const _NEAR_ZERO := 0.00009999999747378752 # 140d8191c
const _ALLOWED := [0, 2, 3, 4, 36, 78, 79, 84, 85, 86, 87]

# Read immediately after select() when it returns a target ID.
var range_limit := 0.0
var _controlled := -1
var _hovered := -1
var _speaker := -1
var _speaking: Array = []
var _listed: Dictionary = {}
var _players := PackedInt64Array()
var _roster_keys := PackedInt64Array()
var _point_ids := PackedInt64Array()
var _points := PackedVector3Array()
var _creatures := PackedByteArray()
var _point_count := -1

func reset() -> void:
	set_roster([], false)
	set_focus(-1, -1, -1)
	_speaking.clear()
	begin_frame()

func begin_frame() -> void:
	# Collected only if an admitted actor reaches the final fallback slot.
	_point_count = -1
	range_limit = 0.0

func set_focus(controlled_id: int, hovered_id: int, speaker_id: int) -> void:
	_controlled = controlled_id
	_hovered = hovered_id
	_speaker = speaker_id

func set_speaking(ids: Array) -> void:
	# Optional active overhead speakers (+e0), in native area order.
	if ids != _speaking:
		_speaking = ids.duplicate()

func set_roster(rows: Array, known: bool = true) -> bool:
	# HandleServerToPlayerPlayerList 1407a98a2 -> 1407a9b8c. Entry+34 is
	# objectId, distinct from the optional character.id. Keep only ID and
	# DM bit. UI refreshes can replace or mutate the original containers.
	var count := rows.size() if known else 0
	var changed := _roster_keys.size() != count
	for index in count:
		var row: Variant = rows[index]
		if row is Array and row.size() == 2:
			row = row[1]
		if not row is Dictionary or not row.has("objectId") or not row.has("isDM"):
			count = 0
			changed = not _roster_keys.is_empty()
			break
		var id := int(row.objectId)
		var key := ~id if row.isDM else id
		if not changed and _roster_keys[index] != key:
			changed = true
	if not changed:
		return false
	_listed.clear()
	_players.clear()
	_roster_keys.resize(count)
	for index in count:
		var row: Variant = rows[index]
		if row is Array:
			row = row[1]
		var id := int(row.objectId)
		_roster_keys[index] = ~id if row.isDM else id
		if id < 0 or id == END:
			continue
		_listed[id] = true
		if not row.isDM:
			_players.append(id)
	_point_ids.resize(_players.size())
	_points.resize(_players.size())
	_creatures.resize(_players.size())
	_point_count = -1
	return true

func select(world, actor: int, state: Dictionary, movement: Dictionary) -> int:
	range_limit = 0.0
	# Constructor 1407fb201/1407fb5a8 initializes +37c to 0xffff.
	# 140783b83 copies m_nAIState. Both IsAlive and CanUseLegs are needed.
	if (int(state.get("field8D4", 0xffff)) & 3) != 3 or (int(movement.animation) & 0xffff) not in _ALLOWED:
		return END
	var origin: Vector3 = movement.position
	var forward: Vector3 = movement.orientation
	var result: int
	# +424. The actee survives delta merging in the rewrite, but native
	# 140783af4..140783baa clears +384 except for AI state action 2.
	if int(state.get("field8D6", 0)) == 2:
		result = _candidate(world, actor, int(state.get("field8D8", END)), origin, forward)
		if result != _NEXT:
			return result
	var controlled: int = world.controlled_id
	if controlled == _controlled:
		# +428. UpdateMouseCursorAppearance 1406f306a writes the hovered
		# object. The movement facingTarget has separate semantics.
		if actor == controlled and _hovered >= 0:
			result = _candidate(world, actor, _hovered, origin, forward)
			if result != _NEXT:
				return result
		# +42c. HandleServerToPlayerDialog 1407966c3/1407966de pairs the
		# controlled actor with the current speaker, not the owner.
		if _speaker >= 0 and _speaker != END:
			if actor == controlled or actor == _speaker:
				result = _candidate(world, actor, _speaker if actor == controlled else controlled, origin, forward)
			else:
				result = _nearest_speaker(world, actor, origin, forward, _speaker)
			if result != _NEXT:
				return result
		elif not _speaking.is_empty():
			result = _nearest_speaker(world, actor, origin, forward, END)
			if result != _NEXT:
				return result
	# +430. 1406d89c0 searches the entire roster, including DMs. Only
	# actors absent from that list search for a nearby non-DM player.
	if _players.is_empty() or _listed.has(actor):
		if Trace.active:
			Trace.event("look.roster", actor, -1, -1, -1, "", "creature_look_targets.gd:select",
					"empty" if _players.is_empty() else "listed")
		return END
	if _point_count < 0:
		_collect_points(world)
	if Trace.active:
		Trace.event("look.roster", actor, -1, -1, -1, str(_point_count), "creature_look_targets.gd:select", "search")
	if _point_count == 0:
		return END
	return _nearest_player(world, actor, state, origin, forward)

func _candidate(world, actor: int, id: int, origin: Vector3, forward: Vector3) -> int:
	if id == actor or id < 0 or id == END:
		return _NEXT
	var point: Variant = world.motion_target_position(id)
	if not point is Vector3:
		return _NEXT
	return _admit(world, id, point - origin, forward, 8.0)

func _admit(world, id: int, delta: Vector3, forward: Vector3, limit: float) -> int:
	# 14080fed2..14080ff36 tests horizontal bearing after a 3D zero check.
	# A matched bearing commits the slot. Missing Gob or excess distance
	# then returns from 140803f20 without ending or trying another target.
	var distance := delta.length()
	if distance >= _NEAR_ZERO:
		var horizontal := LookMath._unit(Vector3(delta.x, delta.y, 0.0))
		var angle := LookMath._f(acos(forward.dot(horizontal)))
		if not LookMath._f(angle * LookMath.TO_DEGREES) <= 110.0:
			return _NEXT
	if distance > limit or not is_instance_valid(world.instances.get(id)):
		return KEEP
	range_limit = limit
	return id

func _nearest_speaker(world, actor: int, origin: Vector3, forward: Vector3, speaker: int) -> int:
	var best := END
	var distance := 8.0
	var delta := Vector3.ZERO
	# Native chooses the nearest first, then rejects self or a bad bearing.
	for index in _speaking.size() + 1:
		var id := int(_speaking[index]) if index < _speaking.size() else speaker
		if id < 0 or id == END:
			continue
		var point: Variant = world.motion_target_position(id)
		if point is Vector3:
			var offset: Vector3 = point - origin
			var length := offset.length()
			if length < distance:
				distance = length
				delta = offset
				best = id
	if best == END or best == actor:
		return _NEXT
	return _admit(world, best, delta, forward, 8.0)

func _collect_points(world) -> void:
	_point_count = 0
	for id in _players:
		if Trace.active:
			Trace.event("look.point", id, -1, -1, -1, "", "creature_look_targets.gd:_collect_points", "read")
		var point: Variant = world.motion_target_position(id)
		if not point is Vector3:
			continue
		var creature := int(world.desired[id].object.objectType) == 5
		if creature:
			var model: Node = world.instances.get(id)
			if is_instance_valid(model) and model.get_meta(&"native_fade_blocked", false):
				continue
		_point_ids[_point_count] = id
		_points[_point_count] = point
		_creatures[_point_count] = int(creature)
		_point_count += 1

static func _visible(flags: Variant) -> bool:
	return flags is Array and flags.size() >= 2 and (bool(flags[0]) or bool(flags[1]))

func _nearest_player(world, actor: int, state: Dictionary, origin: Vector3, forward: Vector3) -> int:
	# 1407842f2 and 1407b79fe populate +3f0. The native list must be
	# nonempty for creature candidates. A matching record with both low
	# bits clear rejects that candidate, an unmatched ID does not.
	var observer: Dictionary = world.desired[actor].object
	var records: Variant = observer.get("playerState")
	if records is Dictionary:
		records = records.get("visibility")
	var has_records: bool = records is Dictionary and not records.is_empty()
	var flags: Variant = state.get("visibility")
	var controlled: int = world.controlled_id
	var has_controlled: bool = controlled >= 0 and controlled != END and flags is Array and flags.size() >= 2
	var best := -1
	var distance := 5.0
	for index in _point_count:
		# The five-metre limit is strict. Ties keep the earlier roster entry.
		# Only a closer point can change the selection and needs visibility.
		if Trace.active:
			Trace.event("look.distance", actor, -1, -1, -1, str(_point_ids[index]),
					"creature_look_targets.gd:_nearest_player", "tested")
		var length := origin.distance_to(_points[index])
		if not (length < distance):
			continue
		if _creatures[index]:
			if not has_records and not has_controlled:
				continue
			var id := _point_ids[index]
			var recorded := false
			if has_records:
				# An explicit null is a hidden record. This selector cannot be
				# a wire value, so only a missing key can try another source.
				if Trace.active:
					Trace.event("look.visibility", actor, -1, -1, -1, str(id),
							"creature_look_targets.gd:_nearest_player", "number")
				var record: Variant = records.get(id, self)
				if is_same(record, self):
					if Trace.active:
						Trace.event("look.visibility", actor, -1, -1, -1, str(id),
								"creature_look_targets.gd:_nearest_player", "string")
					record = records.get(str(id), self)
				recorded = not is_same(record, self)
				if recorded and not _visible(record): continue
			if not recorded and id == controlled and has_controlled and not _visible(flags):
				continue
		distance = length
		best = index
	if best < 0:
		return END
	var result := _admit(world, _point_ids[best], _points[best] - origin, forward, 5.0)
	return END if result == _NEXT else result
