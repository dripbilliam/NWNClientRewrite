extends SceneTree

# Verify model selection, repeated writes and the live roster across nested callbacks.
const Owner = preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")
const State = preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const Alpha = preload("res://systems/native_render/visibility/alpha_program.gd")
const PARTS := 17

# Record calls including duplicate, unchanged writes.
class Tap extends State:
	var label: int
	var visits: Array
	func apply_alpha_word(word: int, value: float, flag18: bool = false, colour_shift: bool = true) -> bool:
		visits.append(label)
		return super.apply_alpha_word(word, value, flag18, colour_shift)

var _trace := HashingContext.new()
var _failures := []
var _visits := []

func _check(ok: bool, reason: String) -> void:
	if not ok and _failures.size() < 12: _failures.append(reason)

func _owner() -> Owner:
	var owner := Owner.new()
	for i in PARTS: owner.begin_model(i)
	return owner

func _tap(label: int) -> Tap:
	var model := Tap.new()
	model.label = label
	model.visits = _visits
	return model

func _full() -> Array[int]:
	var ids: Array[int] = []
	for i in PARTS: ids.append(i)
	return ids

func _roster() -> void:
	var owner := _owner()
	var ids := _full()
	_check(owner.set_alpha(0.5, ids), "full")
	var old: State = owner.models[6]
	owner.models[6] = State.new()
	_check(owner.set_alpha(0.75, ids) and old.alpha == 0.5 and owner.models[6].alpha == 0.75, "new state at same ID")
	ids[6] = 3
	_check(owner.set_alpha(0.25, ids) and owner.models[6].alpha == 0.75 and owner.models[3].alpha == 0.25, "changed ID")
	var before := var_to_bytes(owner.snapshot())
	ids[-1] = PARTS
	_check(not owner.set_alpha(0.125, ids) and not owner.set_alpha(0.125, [1, 2, 3.0]), "invalid tail")
	_check(owner.set_alpha(0.125, []) and not owner.set_alpha(NAN) and not owner.set_alpha(INF)
		and not owner.set_alpha(-INF) and var_to_bytes(owner.snapshot()) == before, "no partial publication")
	var root_state: State = owner.models[0]
	for word in [0, 0x80000000, 0x80000000, 0, 0x3eaaaaab]:
		var revision := root_state.revision + int(root_state.alpha_word != word)
		_check(owner.set_alpha(Alpha.scalar(word)) and root_state.alpha_word == word
			and Alpha.word(root_state.alpha) == word and root_state.revision == revision, "exact scalar " + str(word))
		_trace.update(var_to_bytes([root_state.alpha_word, root_state.revision, root_state.draw_admitted()]))
	_trace.update(var_to_bytes(owner.snapshot()))
	old.close()
	owner.close()

func _nested(owner: Owner, ids: Array[int]) -> void:
	owner.models[2] = _tap(22)
	ids[1] = 3
	_check(owner.set_alpha(0.25, ids, true, false), "nested selection")

func _reentry() -> void:
	var owner := _owner()
	for i in 4: owner.models[i] = _tap(i)
	var ids: Array[int] = [0, 2, 2, 1]
	var old: State = owner.models[2]
	owner.models[0].highlight_state_changed.connect(_nested.bind(owner, ids), CONNECT_ONE_SHOT)
	_check(owner.set_alpha(0.5, ids) and _visits == [0, 0, 3, 22, 1, 2, 2, 1], "outer snapshot and nested order")
	_check(old.alpha == 0.5 and old.revision == 1 and owner.models[2].alpha == 0.25
		and owner.models[2].gob_flag18 and not owner.models[2].colour_shift_active
		and owner.models[1].alpha == 0.5 and owner.models[0].alpha == 0.25, "nested state identity")
	_trace.update(var_to_bytes([_visits, old.snapshot(), owner.snapshot()]))
	_visits.clear()
	ids[1] = 2
	_check(owner.set_alpha(0.5, ids) and _visits == [0, 22, 22, 1], "next publication uses replacement")
	_visits.clear()
	owner.models[0].highlight_state_changed.connect(owner.close, CONNECT_ONE_SHOT)
	_check(not owner.set_alpha(0.125, ids) and _visits == [0] and owner.closed and owner.models.is_empty()
		and not owner.set_alpha(0.5, ids), "withdraw during publication")
	old.close()

func _switch_model(owner: Owner, ids: Array[int]) -> void:
	owner.models[1] = _tap(30)
	ids.reverse()
	_check(owner.set_alpha(0.75, ids), "replacement in reverse order")

func _ordered_targets() -> void:
	var owner := Owner.new()
	var ids: Array[int] = [0, 1, 2]
	for index in ids: owner.models[index] = _tap(index)
	var original: State = owner.models[1]
	_visits.clear()
	owner.models[0].highlight_state_changed.connect(_switch_model.bind(owner, ids), CONNECT_ONE_SHOT)
	_check(owner.set_alpha(0.25, ids), "full ordered publication")
	_check(_visits == [0, 2, 30, 0, 1, 2], "finish the original roster in order")
	_check(original.alpha == 0.25 and owner.models[1].alpha == 0.75 and owner.models[2].alpha == 0.25,
		"outer and nested publications are independent")
	_trace.update(var_to_bytes([_visits, original.snapshot(), owner.snapshot()]))
	_visits.clear()
	ids.reverse()
	_check(owner.set_alpha(0.75, ids) and _visits == [0, 30, 2], "next full selection")
	_visits.clear()
	_check(not owner.set_alpha(0.5, [0, 1, 2.0]) and _visits.is_empty(), "equal numbers with wrong types")
	ids[1] = 0
	_check(owner.set_alpha(0.125, ids) and _visits == [0, 0, 2], "duplicate selection")
	_trace.update(var_to_bytes([_visits, owner.snapshot()]))
	original.close()
	owner.close()
	_visits.clear()

func _initialize() -> void:
	_trace.start(HashingContext.HASH_SHA256)
	_roster()
	_reentry()
	_ordered_targets()
	var checksum := _trace.finish().hex_encode()
	_check(checksum == "ff1e653b0b01fa2bc0bae67957757102a780f83221c3bb8062939080894ffd73", "reference state and callback order")
	print("ALPHA_OWNER_CHECK sha256=", checksum, " failures=", _failures)
	quit(0 if _failures.is_empty() else 1)
