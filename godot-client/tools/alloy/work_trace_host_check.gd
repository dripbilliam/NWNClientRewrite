extends "res://tools/alloy/program_texture_check.gd"

# Run only through the offscreen suite with a private CX profile. Two
# disclosed wizards use one programmed texture concurrently. Synthetic
# triggers are labelled so these are never mistaken for gameplay timings.
const Recorder = preload("res://tools/alloy/work_trace.gd")

func _pose_tile(index: int) -> String:
	if index == 0: Recorder.tick(true, GENERATION)
	return super._pose_tile(index)

func _open_pose() -> bool:
	if not super._open_pose(): return false
	Recorder.tick(true, GENERATION)
	return _check(Recorder.active, "Work capture was not enabled by private CX settings")

func _retained_scenery() -> bool:
	if not await super._retained_scenery(): return false
	var first := int(_world.desired[WIZARD_ID].object.nativeLifetime)
	var second := int(_world.desired[TRANSFER_ID].object.nativeLifetime)
	var root_id := Recorder.begin("fixture.trigger", WIZARD_ID, first, -1, -1, "465", "work_trace_host_check")
	if not _check(root_id > 0 and Recorder.current() == root_id, "Missing trace root"): return false
	Recorder.end(root_id, "queued")
	await process_frame
	for id in [WIZARD_ID, TRANSFER_ID]:
		var span := Recorder.begin("fixture.target", id, first if id == WIZARD_ID else second, WIZARD_ID, first,
				"465", "work_trace_host_check", root_id)
		var ok := _event(id, ICE, "A") and _expect(id, "vdu_tex_ice")
		Recorder.end(span, "applied" if ok else "failed")
		if not ok: return false
	for id in [TRANSFER_ID, WIZARD_ID]:
		if not _event(id, ICE, "D") or not _expect(id): return false
	for n in [0, 1, 2, 4, 8, 16, 32, 64, 128]:
		var batch := Recorder.begin("fixture.probes", -1, -1, -1, -1, str(n), "work_trace_host_check")
		for i in n:
			var actor := WIZARD_ID if i % 2 == 0 else TRANSFER_ID
			if not _expect(actor): return false
			Recorder.event("fixture.checked", actor, first if actor == WIZARD_ID else second, -1, -1,
					str(n), "work_trace_host_check", "verified")
		Recorder.end(batch, "complete")
	if not _check(Recorder.current() == 0, "Unbalanced native trace"): return false
	print("Work capture verified two simultaneous ice owners and nine call counts")
	return true
