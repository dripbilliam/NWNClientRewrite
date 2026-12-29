extends "res://tools/alloy/prop_pixels_check.gd"

# Exercise the live disclosure and selection writers on the installed door.
# A disclosed trap can arrive before its model finishes loading.
const Traps = preload("res://systems/native_render/trap_presentation.gd")
var _traps := Traps.new()
var _view := Camera3D.new()

func _load() -> bool:
	_world.add_child(_view)
	_world.add_child(_traps)
	_registry.configure_live_highlights(true, true)
	_registry.configure_highlights(_view)
	_traps.configure(_world, {})
	var revealed := _door(false)
	revealed.replicated.trapPresentation = {"revealed":true, "hostile":true, "revision":1}
	_traps.receive([revealed])
	return await super._load()

func _submit(active: Array, glow: Array, roots: int, claims: int) -> bool:
	if not _check(_presenter._sync_highlights(_world, _registry, _view, null),
			"highlight submission " + _presenter._fault): return false
	var sent: Array = _presenter._highlight_inputs.get(DOOR_ID, [])
	if active.is_empty():
		if not _check(sent.is_empty(), "cached door channels after withdrawal"): return false
	elif not _check(sent.size() == 4 and Array(sent[1]) == active and Array(sent[2]) == glow,
			"wrong door channels " + str(sent)): return false
	var state: Dictionary = JSON.parse_string(ClassDB.class_call_static(BACKEND, &"stats"))
	var receipt: Dictionary = state.glow
	return _check(receipt.scene == state.worldScene and receipt.roots == roots and receipt.claims == claims
			and _presenter.owns_glow(DOOR_ID) == (roots == 1), "door membership " + str([receipt, sent]))

func _checkpoint(stage: String, delta: float) -> void:
	super._checkpoint(stage, delta)
	if _failed or stage != "closed": return
	if not _submit([1,0,0,0,0], [0,0,0,0,0], 0, 0): return
	_registry.mark([DOOR_ID], DOOR_ID, true)
	if not _submit([1,1,1,0,0], [0,1,1,0,0], 0, 0): return
	_traps.receive([_door(false)])
	if not _submit([0,1,1,0,0], [0,1,1,0,0], 1, 1): return
	_registry.mark([DOOR_ID], -1, true)
	if not _submit([0,0,1,0,0], [0,0,1,0,0], 1, 1): return
	var sent: Array = _presenter._highlight_inputs[DOOR_ID]
	var late: Variant = ClassDB.class_call_static(BACKEND, &"highlight", GENERATION - 1, DOOR_ID, 1, sent[0], sent[1], sent[2])
	var invalid: Variant = ClassDB.class_call_static(BACKEND, &"highlight", GENERATION, DOOR_ID, 1, sent[0], PackedInt32Array(), sent[2])
	if not _check(late is String and late.contains("targets an inactive area") and invalid is String
			and invalid.contains("Invalid CX highlight channels"), "unexpected rejection " + str([late, invalid])): return
	if not _submit([0,0,1,0,0], [0,0,1,0,0], 1, 1): return
	_registry.mark([], -1, false)
	if not _submit([], [], 0, 0): return
	print("CX installed door trap, hover, Tab, stale request and withdrawal verified")
