extends "res://tools/alloy/blind_lights_check.gd"

const Recorder = preload("res://tools/alloy/work_trace.gd")
var _tested := false

func _pose_tile(index: int) -> String:
	if index == 0: Recorder.tick(true, GENERATION)
	return super._pose_tile(index)

func _open_pose() -> bool:
	if not super._open_pose(): return false
	Recorder.tick(true, GENERATION)
	return _check(Recorder.active, "Missing counters")

func _sync_light(name: String, label: int, repeats := 1) -> bool:
	var token := Recorder.begin("fixture.update", label, 1, WIZARD_ID, WIZARD_ID, name, "light_publication_check")
	var ok := true
	for i in repeats:
		if not _presenter._sync_blind_lights(_world):
			ok = false
			break
		Recorder.event("fixture.light.sync", label, 1, WIZARD_ID, WIZARD_ID, name, "light_publication_check", "checked")
	Recorder.end(token, "checked" if ok else "failed")
	return _check(ok, "Light update " + name + " " + _presenter._fault)

func _add(id: int, paired: bool = false) -> int:
	var effect := super._add(id, paired)
	if effect == 0 or _tested: return effect
	_tested = true
	if not _check(id == WIZARD_ID and not paired and _fx.alloy_view_lights.size() == 1, "Expected one blackout"): return 0
	if not _sync_light("light-first", 9101) or not _sync_light("light-stable", 9102, 32): return 0
	# Keep the physical effect alive across native withdrawal of each parent.
	# The inherited Vulkan check observes the final selected light and fog.
	for owner in [TRANSFER_ID, WIZARD_ID]:
		if not _check(_presenter._remove_actor(owner, true) and _presenter._sync_actors(_world, 0.0),
				"Light owner readmission " + _presenter._fault): return 0
		if not _sync_light("light-rebind-" + str(owner), 9103 if owner == TRANSFER_ID else 9104): return 0
	if not _sync_light("light-settled", 9105): return 0
	print("Light publication counts verified")
	return effect
