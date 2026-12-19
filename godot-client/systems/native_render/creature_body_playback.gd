extends RefCounted
# Transform-only owner for ordinary creature Parts. Scene materials, effects,
# movement, attachments and skin dispatch remain with their existing owners.
const Keys := preload("res://systems/native_render/clip_key_cache.gd")
const PackedKeys := preload("res://systems/native_data/packed_animation_keys.gd")
const Plan := preload("res://systems/native_data/model_control_plan.gd")
const Runs := preload("res://systems/model_runs.gd")
const LookRun := preload("res://systems/native_render/creature_look_run.gd")
const NativeAnimation := preload("res://systems/model_native_animation.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
const STORAGE := &"NwnModelPoseStorage"
const RUN_FLAGS := 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 | 512
const FIELD_OFFSETS := {"position": 16, "quaternion": 28, "scale": 44}
const FIELD_WIDTHS := {"position": 3, "quaternion": 4, "scale": 1}
const STORAGE_FIELDS := {16: 3, 28: 4, 44: 1}
const BINDING_STRIDE := 48
static var packed_binding_enabled := ClassDB.class_exists(STORAGE) and ClassDB.class_has_method(STORAGE, &"configure_body") \
	and not OS.get_cmdline_user_args().has("--rig-body-binding=records")
# Replay the pre-correction arithmetic for comparisons with frozen builds.
static var inherited_run_scale := not OS.get_cmdline_user_args().has("--rig-inherited-scale=keys")
static var packed_compiler_enabled := ClassDB.class_exists(&"NwnParticleKernel") \
	and ClassDB.class_has_method(&"NwnParticleKernel", &"model_body_prepare") \
	and not OS.get_cmdline_user_args().has("--rig-clip-compiler=records")
const MAX_KEY_FLOATS := 65535
const WEAPON_COMPLETIONS := ["doneattack01", "doneattack02"]
const OVERLAY_FLAGS := 9
const MAX_CUE_DEPTH := 16

class ClipLibrary extends RefCounted:
	var asset: Dictionary
	var parents: PackedInt32Array
	var ready: Dictionary = {}
	var rejected: Dictionary = {}
	var indices: Dictionary = {}

	func _init(data: Dictionary, physical_parents: PackedInt32Array) -> void:
		asset = data
		parents = physical_parents
		indices = data.get("clipIndex", {})
		if indices.is_empty():
			for index in data.clips.size():
				var clip: Dictionary = data.clips[index]
				indices[str(clip.name).to_lower()] = index

class OverlayDiagnostics extends RefCounted:
	var events: Array[Dictionary] = []
	var origins: Dictionary = {}
	var serial := 0
	var inline_cursor := 0

# Per-run native spans and counters add overhead even to ordinary frame profiling.
static var direct_body_enabled := not OS.get_cmdline_user_args().has("--rig-body-call=dispatch")
static var body_profile_enabled := OS.get_cmdline_user_args().has("--rig-body-profile")
static var batch_pose_enabled := (ClassDB.class_has_method(&"Node3D", &"nwn_try_apply_body_batch")
	and not OS.get_cmdline_user_args().has("--rig-body-setters=separate"))
static var combined_pose_enabled := (ClassDB.class_has_method(&"Node3D", &"nwn_try_apply_body_pose")
	and not OS.get_cmdline_user_args().has("--rig-body-setters=separate"))
static var _libraries: Array[WeakRef] = []

var clip := ""
var time := 0.0
var speed := 1.0
var loop := false
var active := false
var base_active := false
var overlay_active := false
var failed := false
var interrupted := false
var failure := ""
var events: Array = []
# Read by the cue receiver to retain the emitting run across inline callbacks.
var authored_window: int = 0
var lifecycle_events: Array[String] = []
var replacement_weapon_completions: Array[String] = []

var _library: ClipLibrary
var _storage: RefCounted
var _direct_body := false
# A single, full-weight, cue-free loop has no live transition or event
# metadata to search between wraps. Retain its public run clock and the
# immutable plan only until the next change to the run list.
static var retain_loop := not OS.get_cmdline_user_args().has("--rig-loop-plan=lookup")
var _plain_run: Dictionary
var _plain_plan: PackedByteArray
var _plain_end := -1.0
var _plain_scale := 1.0
var _gob: Dictionary = {}
var _providers: Dictionary = {}
var _apply_input: Dictionary = {}
var _part_slots: Dictionary = {}
var _weapon_callbacks := false
var _overlay_diagnostics: OverlayDiagnostics
var _cue_sink := Callable()
var _cue_depth := 0
var _ending_named_run := false
var _advancing := false
var _closed := false
var _look: LookRun

func bind(asset: Dictionary, part_indices: Variant, nodes: Array, parents: Variant, manual_poses: Dictionary, weapon_callbacks: bool = false) -> bool:
	if _closed or _storage != null:
		return _reject("Creature body playback is already configured or closed.")
	if not ClassDB.class_exists(STORAGE) or not ClassDB.class_has_method(STORAGE, &"dispatch"):
		return _reject("Creature body pose storage is unavailable in this runtime.")
	if not asset.get("clips") is Array or not asset.get("defaults") is Array or not _index_array(part_indices) or not _index_array(parents):
		return _reject("Creature body playback requires prepared clips, Part indices and hierarchy.")
	if part_indices.is_empty() or asset.defaults.size() != part_indices.size() or nodes.size() != parents.size():
		return _reject("Creature body model and physical Part counts differ.")
	var unprojected: Variant = asset.get("unsupported", [])
	if not unprojected is Array or not unprojected.is_empty():
		return _reject("Prepared creature body has unprojected controller data: " + str(unprojected))

	var slots: Dictionary = {}
	var local_parents := PackedInt32Array()
	var children: Array[Array] = []
	var parts: Array[Dictionary] = []
	var packed := packed_binding_enabled
	var rows := PackedByteArray()
	if packed and (part_indices.size() > 1000000 or rows.resize(BINDING_STRIDE * part_indices.size()) != OK):
		return _reject("Creature body binding size is invalid.")
	for slot in part_indices.size():
		if not part_indices[slot] is int:
			return _reject("Creature body Part indices must be integers.")
		var rig_index: int = part_indices[slot]
		if rig_index < 0 or rig_index >= nodes.size() or slots.has(rig_index):
			return _reject("Creature body Part indices are invalid or repeated.")
		var node: Variant = nodes[rig_index]
		if not node is Node3D or not is_instance_valid(node) or node.is_queued_for_deletion():
			return _reject("Creature body Part is no longer a live Node3D.")
		var parent_index := int(parents[rig_index])
		var local_parent: int = slots.get(parent_index, -1)
		if slot > 0 and local_parent < 0:
			return _reject("Creature body playback requires one ordered, rooted hierarchy.")
		var position: Vector3 = node.position
		var rotation: Quaternion = node.quaternion
		var part_scale: Vector3 = node.scale
		if not _valid_pose(position, rotation, part_scale):
			return _reject("Creature body playback cannot seed a non-finite or non-uniform Part pose.")

		slots[rig_index] = slot
		local_parents.append(local_parent)
		if packed:
			# The cold bind keeps only IDs and the same initial native pose
			# bytes. The parent slot reconstructs the ordered child lists.
			var row: int = slot * BINDING_STRIDE
			rows.encode_u64(row, node.get_instance_id())
			rows.encode_s32(row + 8, rig_index)
			rows.encode_s32(row + 12, local_parent)
			_encode_pose(rows, row, position, rotation, part_scale.x)
			continue
		children.append([])
		if local_parent >= 0:
			children[local_parent].append(slot)
		var seed := PackedByteArray()
		seed.resize(0x240)
		_encode_pose(seed, 0, position, rotation, part_scale.x)
		parts.append({
			"id30": slot, "object": node, "view": seed, "fields": STORAGE_FIELDS,
			"source": {"type": "dummy", "children": children[slot]},
			"dirty60": int(manual_poses.has(rig_index)), "field8c": 0, "materials": [],
		})

	var storage: RefCounted = ClassDB.instantiate(STORAGE)
	var configured: Dictionary
	if packed:
		configured = storage.call(&"configure_body", {"rows":rows, "manual":manual_poses,
			"combined_pose":combined_pose_enabled, "body_batch":batch_pose_enabled})
	else:
		configured = storage.call(&"dispatch", 0, {
			"parts":parts, "binding":part_indices if part_indices is Array else Array(part_indices),
			"root":0, "emitter_fields":{}, "sparse_channels":true, "errors_only":true,
			"combined_pose":combined_pose_enabled, "body_batch":batch_pose_enabled,
		})
	if configured.has("error"):
		storage.call(&"dispatch", 8, {})
		return _reject(str(configured.error))

	_storage = storage
	_direct_body = direct_body_enabled and storage.has_method(&"apply_body")
	_part_slots = slots
	_apply_input = {
		"plan": null, "time": 0.0, "weight": 1.0, "scale": 1.0,
		"manual": manual_poses, "scope": null, "profile": false,
	}
	_weapon_callbacks = weapon_callbacks
	_library = _clip_library(asset, local_parents)
	_gob = {"model68": _library.ready, "model80": null, "runsE0": [], "root90": null}
	_providers = {
		"findAnimation": _find_prepared_clip,
		"createRun": func(_clip): return {},
		"destroyRun": func(_run, _bytes): pass,
		"animationScale": _animation_scale,
		"playbackScale": func(_owner): return 1.0,
		"applyClip": _apply,
		"animateEvents": _authored_events,
		"event": _lifecycle_event,
	}
	if _cue_sink.is_valid():
		_providers["alive"] = _run_alive
	failure = ""
	return true

func prepare_clip(name: String) -> bool:
	if _closed or failed or _library == null:
		return _reject("Creature body playback is unavailable for this model.")
	var key := Runs.lower(name)
	if _library.ready.has(key):
		failure = ""
		return true
	if _library.rejected.has(key):
		return _reject(_library.rejected[key])
	var index: int = _library.indices.get(key, -1)
	if index < 0 or index >= _library.asset.clips.size():
		return _reject("Creature body clip is absent: " + key)

	var source: Dictionary = _library.asset.clips[index]
	var result := _compile(source, _library.parents)
	if result.has("error"):
		var reason := "Creature body clip %s: %s" % [key, result.error]
		_library.rejected[key] = reason
		return _reject(reason)
	# Index the immutable clip's binary32 event times for empty-window checks.
	# The original rows still define order, including coincident cues.
	var event_times := PackedFloat32Array()
	for event in source.get("events", []):
		var at := Runs.f(event.time)
		if is_finite(at):
			event_times.append(at)
	event_times.sort()
	_library.ready[key] = {
		"event_times": event_times, "body_scale": source.get("body_scale", 1.0) if inherited_run_scale else 1.0,
		"name": str(source.name), "length90": Runs.f(source.length), "transition94": float(source.get("transition", 0.0)),
		"events": source.get("events", []), "plan": result.get("plan"),
	}
	failure = ""
	return true

# Only an immutable clip compiler rejection can be remembered across a
# switch to AnimationPlayer. A dead owner or a failed bind has no such key.
func rejected_prepared_clip(name: String) -> bool:
	if _closed or failed or _library == null or failure.is_empty():
		return false
	return _library.rejected.get(Runs.lower(name), "") == failure

# The sink belongs to this physical Gob and can replace/stop its runs while
# handling a cue. A false result means the original Gob has been retired.
func set_cue_sink(sink: Callable) -> void:
	if _closed or _advancing:
		return
	_cue_sink = sink
	if _cue_sink.is_valid():
		_providers["alive"] = _run_alive
	else:
		_providers.erase("alive")

func _run_alive() -> bool:
	return not _closed and not failed and _storage != null

func _can_change_runs() -> bool:
	return not _gob.has("play_animation") and _run_alive() and (not _advancing or _cue_depth > 0)

func _dispatch_cue(cue: Variant) -> bool:
	if _cue_depth >= MAX_CUE_DEPTH:
		return _run_alive()
	if _overlay_diagnostics != null:
		_overlay_diagnostics.inline_cursor += 1
	_cue_depth += 1
	var survives := bool(_cue_sink.call(cue))
	_cue_depth -= 1
	if not survives:
		close()
	return _run_alive()

func bind_play_animation(play_animation: Callable, admit: Callable = Callable()) -> void:
	if not play_animation.is_valid():
		_gob.erase("play_animation")
		return
	_gob.play_animation = play_animation
	var runs: Array = _gob.runsE0
	if admit.is_valid():
		admit.call(runs, _look.run if _look != null else null)
		return
	for i in range(runs.size() - 1, -1, -1):
		var run: Dictionary = runs[i]
		if _look != null and is_same(run, _look.run): continue
		play_animation.call(str(run.clip0.name), float(run.speed8), int(run.flagsC), float(run.time14))

func release_gameplay_runs() -> void:
	# The bound Gob has already accepted these slots. Drop only the local
	# records, without another PlayAnimation request or lifecycle callback.
	_gob.runsE0.clear()
	_clear_run_state()

# Disclosure ended, but this gameplay owner is still alive. Reopen its
# actual last runs without advancing them or sending callbacks back to CX.
func resume_gameplay_runs(slots: Array) -> bool:
	if _gob.has("play_animation") or not _can_change_runs(): return false
	for index in range(slots.size() - 1, -1, -1):
		var row: Array = slots[index]
		if not play(row[0], row[2], row[1], row[3]): return false
	if not restore_run_times(_gob.runsE0, slots): return false
	lifecycle_events.clear()
	replacement_weapon_completions.clear()
	_update_clock()
	return true

static func restore_run_times(runs: Array, slots: Array) -> bool:
	if runs.size() != slots.size(): return false
	for index in runs.size():
		var run: Dictionary = runs[index]
		var row: Array = slots[index]
		if str(run.clip0.name).nocasecmp_to(row[0]) != 0 or run.flagsC != row[1]: return false
		run.time14 = row[3]
		run.weight18 = row[4]
		run.transition1c = row[5]
	return true

func play(name: Variant, rate: float, flags: int, start: float = 0.0) -> bool:
	var request := "" if name == null else str(name)
	if _gob.has("play_animation"):
		return _gob.play_animation.call(request, rate, flags, start)
	if not _can_change_runs():
		return _reject("Creature body playback cannot accept a run now.")
	if not is_finite(Runs.f(rate)) or not is_finite(Runs.f(start)) or (flags & ~RUN_FLAGS) != 0:
		return _reject("Creature body playback flags, rate or start are unsupported.")
	var key := Runs.lower(request)
	if key in ["", "null"]:
		_clear_gameplay_runs()
		return true
	if key != "current" and (flags & 128) == 0 and not prepare_clip(key):
		return false
	if Runs.play(_gob, key, rate, flags, start, _providers) == 0:
		return _reject("Creature body run could not be admitted: " + key)
	if not _run_alive():
		return false
	if _overlay_diagnostics != null and (flags & (8 | 64 | 128 | 512)) == 0:
		# A named run reused as a base or queued run no longer has overlay
		# provenance. Previously recorded cues remain in the journal.
		_overlay_diagnostics.origins.erase(key)
	_update_clock()
	failure = ""
	return true

func play_overlay(name: String, rate: float, phase: float = 0.0) -> bool:
	if _gob.has("play_animation"):
		return _gob.play_animation.call(name, rate, OVERLAY_FLAGS, phase)
	var key := Runs.lower(name)
	if key in ["", "null", "current"]:
		return _reject("Creature body overlay requires an authored clip name.")
	# Flags 9 accepts a bound Gob without a base and can reuse a same-name
	# run across flags. Runs retains the reused clock and blend.
	if not play(key, rate, OVERLAY_FLAGS, phase):
		return false
	if _overlay_diagnostics != null:
		_overlay_diagnostics.serial += 1
		_overlay_diagnostics.origins[key] = _overlay_diagnostics.serial
		# Flags 9 does not fire a runtime start event. This marks admission for
		# the optional observer only.
		_overlay_diagnostics.events.append({"kind": "admitted", "name": key, "clip": key,
			"run": _overlay_diagnostics.serial, "event_index": -1})
	return true

# A missing named run is a normal no-op. A reserved selector or unavailable
# receiver reports a failure without reaching the clear-all path.
func end_named_run(name: String) -> bool:
	if _gob.has("play_animation"):
		return _gob.play_animation.call(name, 1.0, 128, 0.0)
	if not _can_change_runs():
		return _reject("Creature body playback cannot end a run now.")
	var key := Runs.lower(name)
	if key in ["", "null", "current"]:
		return _reject("Creature body end requires an authored clip name.")
	failure = ""
	# The explicit Parts caller publishes this Done in member order.
	_ending_named_run = true
	var removed := Runs.play(_gob, key, 1.0, 128, 0.0, _providers)
	_ending_named_run = false
	if removed == 0 or not _run_alive():
		return false
	_update_clock()
	return true


func enable_overlay_diagnostics() -> void:
	if _overlay_diagnostics == null:
		_overlay_diagnostics = OverlayDiagnostics.new()

func take_overlay_events() -> Array[Dictionary]:
	if _overlay_diagnostics == null:
		return []
	var batch := _overlay_diagnostics.events
	_overlay_diagnostics.events = []
	return batch

func begin_look(rig_index: int, actor: Node3D, head: Node3D, target: Node3D,
		aim: Node3D, arcs: Vector2, radius: float) -> bool:
	if not _can_change_runs() or not _part_slots.has(rig_index) or actor == target:
		return false
	if not LookRun.live(actor) or not LookRun.live(head) or not LookRun.live(target) or not LookRun.live(aim):
		return false
	var runs: Array = _gob.runsE0
	# Begin replaces the previous private run only if both physical Parts
	# resolved. Reuse its allocation for an identical request already at the
	# front. Control resets the two keys and clock on every admitted tick.
	if _look != null:
		if not _look.ending and _look.target == target and _look.aim == aim and _look.head == head \
				and _look.source == actor and not runs.is_empty() and is_same(runs[0], _look.run):
			_look.distance = radius
			_look.limits = arcs
			return true
		Runs.remove(runs, _look.run)
	_look = LookRun.new(_part_slots[rig_index], _apply_input.manual, actor, head, target, aim, arcs, radius)
	runs.push_front(_look.run)
	_update_clock()
	return true

func end_look() -> void:
	if _look != null:
		_look.ending = true

func _control_look() -> void:
	# Gob::Animate 14004dbd0 checks IsActive before the ordinary Done
	# dispatch. A completed private clip never emits a named event.
	if _look.run.done24 == 0:
		var error := _look.control(_storage)
		if not error.is_empty():
			_fail(error)
			return
	if _look.run.done24 != 0:
		Runs.remove(_gob.runsE0, _look.run)
		_look = null
		_update_clock()

func advance(delta: float) -> void:
	if _gob.has("play_animation") or _closed or failed or not active or _advancing or delta < 0.0:
		return
	var step := Runs.f(delta)
	if not is_finite(step):
		return
	_advancing = true
	if _look != null:
		_control_look()
		if not active:
			_advancing = false
			return
	if _overlay_diagnostics != null and _cue_sink.is_valid():
		_overlay_diagnostics.inline_cursor = 0
	var old_window := authored_window
	var steady := _advance_steady_loop(step)
	if not steady:
		Runs.advance(_gob, step, _providers)
	_advancing = false
	if _closed:
		_release()
	elif not steady or failed or authored_window != old_window:
		# An inline cue can replace or cancel the current run.
		_update_clock()

func _advance_steady_loop(step: float) -> bool:
	if _plain_end >= 0.0 and not (body_profile_enabled and FrameProfile.enabled):
		var last: float = _plain_run.time14
		var next := Runs.f(last + step)
		if next > _plain_end or next < 0.0: return false
		_plain_run.previous10 = last
		_plain_run.time14 = next
		var error: String = _storage.call(&"apply_body", _plain_plan, next, 1.0, _plain_scale, _apply_input.manual)
		if not _closed:
			if error.is_empty(): time = next
			else: _fail(error)
		return true
	# One steady base and an optional private, freshly keyed look run.
	# Leave transitions, wraps and competing overlays to Runs.advance.
	var runs: Array = _gob.runsE0
	var base := 0
	if runs.size() != 1:
		if runs.size() != 2 or _look == null or _look.ending or step > LookRun.DURATION \
				or not is_same(runs[0], _look.run):
			return false
		base = 1
	var run: Dictionary = runs[base]
	if int(run.flagsC) & ~2 or run.weight18 != 1.0:
		return false
	var source: Dictionary = run.clip0
	var previous: float = run.time14
	var rate: float = run.speed8
	# The stored clock and rate are already binary32. Round product and sum separately.
	var current := Runs.f(previous + (step if rate == 1.0 else Runs.f(rate * step)))
	if current < 0.0 or current > source.length90:
		return false
	var reverse := int(rate < 0.0)
	if base == 1 and not source.events.is_empty():
		# When an inline cue can reorder runs, execute both through the
		# general walker. It rereads the queue after callback dispatch.
		var cues: PackedFloat32Array = source.event_times
		var next := cues.bsearch(previous, reverse != 0) - reverse
		if next >= 0 and next < cues.size() and (cues[next] >= current if reverse else cues[next] <= current):
			return false
	run.previous10 = previous
	run.time14 = current
	_apply(source, previous, current, 1.0, run.scale20, null, reverse)
	if _closed or failed:
		return true
	time = current
	if base == 1:
		_look.run.time14 = step
		_apply(_look.clip, 0.0, step, 1.0, 1.0, null, 0)
	elif not source.events.is_empty():
		# Search (previous, current] forward or [current, previous) backward.
		var times: PackedFloat32Array = source.event_times
		var index := times.bsearch(previous, reverse != 0) - reverse
		if index >= 0 and index < times.size() and (times[index] >= current if reverse else times[index] <= current):
			_authored_events(source, previous, current, reverse)
	return true

func cancel() -> void:
	if _gob.has("play_animation"):
		_gob.play_animation.call("", 1.0, 0, 0.0)
		return
	if _closed or _storage == null or (_advancing and _cue_depth == 0):
		return
	_clear_gameplay_runs()

func _clear_gameplay_runs() -> void:
	Runs.play(_gob, null, 1.0, 0, 0.0, _providers)
	_clear_run_state()

func _clear_run_state() -> void:
	_look = null
	events.clear()
	if _cue_depth == 0:
		_clear_overlay_diagnostics()
	elif _overlay_diagnostics != null:
		# Selected authored keys still belong to their original window.
		_overlay_diagnostics.origins.clear()
	lifecycle_events.clear()
	replacement_weapon_completions.clear()
	_update_clock()
	failure = ""

func seed_manual(rig_index: int, position: Vector3, rotation: Quaternion, part_scale: Vector3) -> bool:
	if _closed or failed or _storage == null or _advancing or not _part_slots.has(rig_index):
		return false
	if not _valid_pose(position, rotation, part_scale):
		return _reject("Creature body playback cannot retain a non-finite or non-uniform manual pose.")
	var slot: int = _part_slots[rig_index]
	var rows := {
		16: [position.x, -position.z, position.y],
		28: [rotation.w, rotation.x, -rotation.z, rotation.y],
		44: [part_scale.x],
	}
	for offset: int in rows:
		var result: Dictionary = _storage.call(&"dispatch", 3, {
			"index": slot, "offset": offset, "values": rows[offset],
		})
		if result.has("error"):
			_fail(str(result.error))
			return false
	return true

func has_only_overlay(name: String) -> bool:
	if not overlay_active: return false
	for run: Dictionary in _gob.runsE0:
		if (int(run.flagsC) & 8) != 0 and run.clip0.name != name and (_look == null or not is_same(run, _look.run)):
			return false
	return true

func retained_clip_time(name: String) -> float:
	if _closed or failed:
		return 0.0
	for run: Dictionary in _gob.get("runsE0", []):
		if str(run.clip0.name) == name:
			return maxf(0.0, float(run.time14))
	return 0.0

func snapshot() -> Dictionary:
	return {
		"active": active, "base_active": base_active, "overlay_active": overlay_active,
		"closed": _closed, "failed": failed, "failure": failure,
		"clip": clip, "time": time, "speed": speed, "loop": loop,
		"prepared_clips": _library.ready.size() if _library != null else 0,
		"rejected_clips": _library.rejected.duplicate() if _library != null else {},
		"storage": _storage.call(&"dispatch", 7, {}) if _storage != null else {},
	}

func close() -> void:
	if _closed:
		return
	_closed = true
	active = false
	base_active = false
	overlay_active = false
	if _storage != null:
		_storage.call(&"dispatch", 8, {})
	if not _advancing:
		_release()

func _release() -> void:
	_forget_plain_run()
	_look = null
	_gob.clear()
	_providers.clear()
	_cue_sink = Callable()
	_apply_input.clear()
	_library = null
	_storage = null
	_part_slots.clear()
	events.clear()
	_overlay_diagnostics = null
	lifecycle_events.clear()
	replacement_weapon_completions.clear()

func _forget_plain_run() -> void:
	if _plain_end < 0.0: return
	_plain_end = -1.0
	_plain_scale = 1.0
	_plain_run = {}
	_plain_plan = PackedByteArray()

func _update_clock() -> void:
	_forget_plain_run()
	var runs: Array = _gob.runsE0
	active = not failed and not runs.is_empty()
	base_active = false
	overlay_active = false
	if not active:
		return
	var current: Dictionary = runs[0]
	if (int(current.flagsC) & 40) == 0:
		_read_base_clock(current)
		if retain_loop and _direct_body and runs.size() == 1 and _look == null \
				and (int(current.flagsC) & ~2) == 0 and current.weight18 == 1.0 \
				and speed == 1.0:
			var source: Dictionary = current.clip0
			if source.events.is_empty() and source.plan != null and source.length90 > 0.0:
				_plain_run = current
				_plain_plan = source.plan.blob
				_plain_scale = current.scale20
				_plain_end = source.length90
		return
	for run: Dictionary in runs:
		var flags := int(run.flagsC)
		if (flags & 8) != 0:
			# Only authored overlays affect attack and leg placement gates.
			if _look == null or not is_same(run, _look.run):
				overlay_active = true
		elif not base_active and (flags & 40) == 0:
			_read_base_clock(run)

func _read_base_clock(run: Dictionary) -> void:
	base_active = true
	clip = str(run.clip0.name)
	time = float(run.time14)
	speed = float(run.speed8)
	loop = (int(run.flagsC) & 1) == 0

func _animation_scale(available: Dictionary, selected: Variant) -> float:
	# Reusing "current" can remove the base from runs before the name
	# lookup. Its clock still names the resolved clip until the new start.
	if selected == null:
		selected = available.get(Runs.lower(clip), {})
	return selected.get("body_scale", 1.0)

func _find_prepared_clip(available: Dictionary, name: String) -> Variant:
	return available.get(Runs.lower(name))

func _lifecycle_event(name: String, _data: Variant) -> void:
	if _closed or failed:
		return
	lifecycle_events.append(name)
	if _overlay_diagnostics != null:
		_record_overlay_lifecycle(name)
	if not _weapon_callbacks or name.to_lower() not in WEAPON_COMPLETIONS:
		return
	# The creature Gob registers the doneattack callbacks alongside blur_end.
	# Keep tick completions in order with authored events, and replacements
	# available to the caller before the incoming clip can advance.
	if not _advancing or _ending_named_run:
		replacement_weapon_completions.append(name)
	elif _cue_sink.is_valid():
		_update_clock()
		_dispatch_cue({"weapon_completion": name})
	else:
		events.append({"weapon_completion": name})

func _record_overlay_lifecycle(name: String) -> void:
	var event_name := Runs.lower(name)
	if not event_name.begins_with("done"):
		return
	var key := event_name.substr(4)
	var run_id: int = _overlay_diagnostics.origins.get(key, 0)
	if run_id == 0:
		return
	_overlay_diagnostics.events.append({"kind": "done", "name": name,
		"clip": key, "run": run_id, "event_index": -1})
	_overlay_diagnostics.origins.erase(key)

func _authored_events(source: Dictionary, previous: float, to: float, reverse: int) -> void:
	if _closed or failed or source.events.is_empty():
		return
	var authored := NativeAnimation.event_names(source.events, previous, to, reverse)
	var key := ""
	var run_id := 0
	if _overlay_diagnostics != null and not _overlay_diagnostics.origins.is_empty():
		key = Runs.lower(str(source.name))
		run_id = _overlay_diagnostics.origins.get(key, 0)
	if _cue_sink.is_valid():
		if authored.is_empty():
			return
		authored_window += 1
		_update_clock()
		for cue: String in authored:
			if run_id != 0:
				_record_authored_overlay(cue, key, run_id, _overlay_diagnostics.inline_cursor)
			# Run changes do not invalidate this selected authored window.
			if not _dispatch_cue(cue):
				return
		return
	if run_id != 0:
		for index in authored.size():
			_record_authored_overlay(authored[index], key, run_id, events.size() + index)
	events.append_array(authored)

func _record_authored_overlay(name: String, key: String, run_id: int, event_index: int) -> void:
	_overlay_diagnostics.events.append({"kind": "authored", "name": name, "clip": key,
		"run": run_id, "event_index": event_index})

func _apply(source: Dictionary, _previous: float, phase: float, weight: float, position_scale: float, _motion: Variant, _reverse: int) -> void:
	if _closed or failed:
		return
	if source.plan == null:
		if _look != null and is_same(source, _look.clip):
			var profile_look := body_profile_enabled and FrameProfile.enabled
			var applied := _look.apply(_storage, phase, weight, profile_look)
			if applied.has("error") and not _closed:
				_fail(str(applied.error))
			elif profile_look and FrameProfile.enabled:
				_record_body_profile(applied)
		return
	# Keep the full dispatch for optional profiling and older kernels.
	# The direct method uses the same live manual dictionary and can close
	# this owner synchronously when a Part setter emits a notification.
	if _direct_body and not (body_profile_enabled and FrameProfile.enabled):
		var error: String = _storage.call(&"apply_body", source.plan.blob, phase, weight, position_scale, _apply_input.manual)
		if not error.is_empty() and not _closed:
			_fail(error)
		return
	# advance() prevents nested ticks. Reuse the private input, retaining
	# the live manual pose dictionary and releasing each plan after dispatch.
	_apply_input.plan = source.plan.blob
	_apply_input.time = phase
	_apply_input.weight = weight
	_apply_input.scale = position_scale
	var detailed := body_profile_enabled and FrameProfile.enabled
	if detailed: _apply_input.profile = true
	var result: Dictionary = _storage.call(&"dispatch", 1, _apply_input)
	_apply_input.plan = null
	if detailed:
		# A synchronous pose notification can turn off profiling. Always
		# restore the reused input, even after cancellation or an error.
		_apply_input.profile = false
		if body_profile_enabled and FrameProfile.enabled and not result.has("error"):
			_record_body_profile(result)
	if result.has("error") and not _closed:
		_fail(str(result.error))

static func _record_body_profile(result: Dictionary) -> void:
	# Each run can publish before its own cue. The native spans include
	# input/override setup, plan binding + evaluation, and scene publication
	# respectively. Empty control visits are a subset of all control visits.
	const FIELDS := ["manual_ms", "evaluate_ms", "publish_ms", "controls", "empty_controls"]
	if not result.has_all(FIELDS):
		FrameProfile.count("count_actor_animation_body_profile_unavailable", 1)
		return
	FrameProfile.record("actor_animation_body_manual_ms", result.manual_ms)
	FrameProfile.record("actor_animation_body_evaluate_ms", result.evaluate_ms)
	FrameProfile.record("actor_animation_body_publish_ms", result.publish_ms)
	FrameProfile.count("count_actor_animation_body_applications", 1)
	FrameProfile.count("count_actor_animation_body_controls", result.controls)
	FrameProfile.count("count_actor_animation_body_empty_controls", result.empty_controls)

func _reject(reason: String) -> bool:
	if not failed:
		failure = reason
	return false

func _fail(reason: String) -> void:
	interrupted = active
	failure = reason
	failed = true
	active = false
	base_active = false
	overlay_active = false
	events.clear()
	_clear_overlay_diagnostics()
	lifecycle_events.clear()
	replacement_weapon_completions.clear()

func _clear_overlay_diagnostics() -> void:
	if _overlay_diagnostics != null:
		_overlay_diagnostics.events.clear()
		_overlay_diagnostics.origins.clear()

static func _index_array(value: Variant) -> bool:
	return value is Array or value is PackedInt32Array or value is PackedInt64Array

static func _valid_pose(position: Vector3, rotation: Quaternion, part_scale: Vector3) -> bool:
	return position.is_finite() and rotation.is_finite() and rotation.length_squared() > 0.0 \
		and part_scale.is_finite() and part_scale.is_equal_approx(Vector3.ONE * part_scale.x)

static func _encode_pose(view: PackedByteArray, offset: int, position: Vector3, rotation: Quaternion, part_scale: float) -> void:
	view.encode_float(offset + 16, position.x)
	view.encode_float(offset + 20, -position.z)
	view.encode_float(offset + 24, position.y)
	view.encode_float(offset + 28, rotation.w)
	view.encode_float(offset + 32, rotation.x)
	view.encode_float(offset + 36, -rotation.z)
	view.encode_float(offset + 40, rotation.y)
	view.encode_float(offset + 44, part_scale)

static func _clip_library(asset: Dictionary, parents: PackedInt32Array) -> ClipLibrary:
	for index in range(_libraries.size() - 1, -1, -1):
		var cached: ClipLibrary = _libraries[index].get_ref()
		if cached == null:
			_libraries.remove_at(index)
		elif is_same(cached.asset, asset) and cached.parents == parents:
			return cached
	var library := ClipLibrary.new(asset, parents)
	_libraries.append(weakref(library))
	return library

static func _compile(clip: Dictionary, parents: PackedInt32Array) -> Dictionary:
	if not clip.get("tracks") is Array or not _valid_duration(clip.get("length")) or not _valid_duration(clip.get("transition", 0.0)):
		return {"error": "Prepared track or duration metadata is invalid."}
	if not clip.get("meshTracks", []).is_empty() or not clip.get("emitterTracks", []).is_empty():
		return {"error": "Animated mesh and emitter controls require their original playback owners."}

	# The player retains baked position_scale. The body owner has original
	# key pools and scales the interpolated vector in GetVectorValue order.
	var tracks: Array = clip.tracks
	if inherited_run_scale and clip.has("body_scale"):
		if not _valid_duration(clip.body_scale):
			return {"error": "Invalid inherited position scale."}
		var copied := false
		for i in tracks.size():
			var track: Dictionary = tracks[i]
			if track.get("property") != "position": continue
			if not track.get("native_keys") is Dictionary:
				return {"error": "Inherited positions require original keys."}
			if track.get("position_scale", 1.0) == 1.0: continue
			if not copied:
				tracks = tracks.duplicate()
				copied = true
			tracks[i] = track.duplicate()
			tracks[i].position_scale = 1.0

	# Binary body keys are already typed. Build the same immutable, routed
	# plan directly and leave every other format to the general compiler.
	if packed_compiler_enabled and not tracks.is_empty():
		var direct: Dictionary = ClassDB.class_call_static(&"NwnParticleKernel", &"model_body_prepare", {
			"parents":parents.to_byte_array(), "tracks":tracks,
			"basis":PackedKeys.CLIENT_BASIS, "inverse":PackedKeys._inverse_client_basis,
		})
		if direct.has("plan"):
			return {"plan":Plan.from_body(direct).value}

	var hierarchy: Array[Dictionary] = []
	for index in parents.size():
		hierarchy.append({
			"id34": index, "flags98": 1, "controllers78": [], "controllerCount80": 0,
			"values88": PackedFloat32Array(), "valueCount90": 0, "children68": [], "childCount70": 0,
		})
	var seen: Dictionary = {}
	for track: Dictionary in tracks:
		var part := int(track.get("part", -1))
		var property := str(track.get("property", ""))
		if part < 0 or part >= hierarchy.size() or not FIELD_OFFSETS.has(property):
			return {"error": "Transform control has an unknown Part or property."}
		var key := Vector2i(part, FIELD_OFFSETS[property])
		if seen.has(key):
			return {"error": "Multiple transform controls write the same Part field."}
		seen[key] = true
		var interpolation := str(track.get("sourceInterpolation", ""))
		if interpolation not in ["linear", "slerp"] or interpolation == "slerp" and property != "quaternion":
			return {"error": "Transform interpolation requires an independent implementation: " + interpolation}
		var append_error := _append_keys(hierarchy[part], track, property)
		if not append_error.is_empty():
			return {"error": append_error}

	# Keep only written Parts and their routing ancestors in the bound plan.
	# Event-only clips retain their clocks and cues with no pose submission.
	for index in range(parents.size() - 1, 0, -1):
		var child: Dictionary = hierarchy[index]
		if child.controllerCount80 == 0 and child.children68.is_empty():
			continue
		hierarchy[parents[index]].children68.push_front(child)
	for node: Dictionary in hierarchy:
		node.childCount70 = node.children68.size()
	var root: Dictionary = hierarchy[0]
	if root.controllerCount80 == 0 and root.childCount70 == 0:
		return {}
	var result := Plan.acquire(root)
	return result if result.has("error") else {"plan": result.value}

static func _valid_duration(value: Variant) -> bool:
	return (value is int or value is float) and float(value) >= 0.0 and is_finite(Runs.f(float(value)))

static func _append_keys(node: Dictionary, track: Dictionary, property: String) -> String:
	if property == "quaternion" or property == "position":
		var packed: Variant = _append_packed_transform(node, track, property)
		if packed != null:
			return packed
	if not track.get("keys") is Array and not track.get("native_keys") is Dictionary:
		return "Prepared transform track has no key storage."
	var keys := Keys.keys(track)
	var rows := keys.size()
	if rows == 0:
		return ""
	var columns: int = FIELD_WIDTHS[property]
	var original_width := 4 if property == "quaternion" else 3
	var pool: PackedFloat32Array = node.values88
	var first_time := pool.size()
	var first_value := first_time + rows
	var end := first_value + rows * columns
	if end > MAX_KEY_FLOATS:
		return "Transform keys exceed native Part pool bounds."
	pool.resize(end)
	var previous_time := -1.0
	for row in rows:
		var key: Dictionary = keys[row]
		var at: Variant = key.get("time")
		if not (at is int or at is float) or float(at) < 0.0:
			return "Transform key times are invalid or unordered."
		var index := first_time + row
		pool[index] = float(at)
		var time := pool[index]
		if not is_finite(time) or time < previous_time:
			return "Transform key times are invalid or unordered."
		previous_time = time

	for row in rows:
		var key: Dictionary = keys[row]
		var value: Variant = key.get("value")
		if not value is Array or value.size() != original_width:
			return "Transform key has invalid coordinates."
		for component: Variant in value:
			if not (component is int or component is float):
				return "Transform key has invalid coordinates."
		var offset := first_value + row * columns
		pool[offset] = value[0]
		match property:
			"position":
				pool[offset + 1] = -value[2]
				pool[offset + 2] = value[1]
			"quaternion":
				# Key storage uses xyzw. The live Part seed above uses wxyz.
				pool[offset + 1] = -value[2]
				pool[offset + 2] = value[1]
				pool[offset + 3] = value[3]
			"scale":
				if value[0] != value[1] or value[0] != value[2]:
					if not value.all(_finite_number):
						return "Transform key has invalid coordinates."
					return "Non-uniform authored scale requires a different pose owner."
		for component in columns:
			if not is_finite(pool[offset + component]):
				return "Transform key has invalid coordinates."
	_store_key_pool(node, pool, property, rows, first_time, first_value, columns)
	return ""

static func _store_key_pool(node: Dictionary, pool: PackedFloat32Array, property: String,
		rows: int, first_time: int, first_value: int, columns: int) -> void:
	node.controllers78.append({
		"displacement0": FIELD_OFFSETS[property], "rows4": rows,
		"timeIndex6": first_time, "valueIndex8": first_value, "columnsA": columns, "paddingB": 0,
	})
	node.controllerCount80 = node.controllers78.size()
	node.values88 = pool
	node.valueCount90 = pool.size()

static func _append_packed_transform(node: Dictionary, track: Dictionary, property: String) -> Variant:
	var rotation := property == "quaternion"
	var columns := 4 if rotation else 3
	var source_property := "orientation" if rotation else "position"
	var data: Variant = track.get("native_keys")
	if not data is Dictionary or track.get("property") != property \
		or track.get("source_property") != source_property or int(data.get("components", 0)) != columns \
		or data.get("bezier", false) or data.get("ascii_axis_angle", false):
		return null
	var values: Variant = data.get("values")
	var times: Variant = data.get("time_values", values)
	if not (values is PackedFloat32Array or values is PackedFloat64Array) \
		or not (times is PackedFloat32Array or times is PackedFloat64Array):
		return null
	var rows := int(data.rows)
	var first := int(data.first)
	var time_offset := 0 if data.has("time_values") else int(data.times)
	if rows <= 0 or first < 0 or time_offset < 0 or first + rows * columns > values.size() \
		or time_offset + rows > times.size():
		return null
	var pool: PackedFloat32Array = node.values88
	var first_time := pool.size()
	var first_value := first_time + rows
	var end := first_value + rows * columns
	if end > MAX_KEY_FLOATS:
		return "Transform keys exceed native Part pool bounds."
	pool.resize(end)
	var previous_time := -1.0
	for row in rows:
		var time := float(times[time_offset + row])
		if time < 0.0:
			return "Transform key times are invalid or unordered."
		pool[first_time + row] = time
		time = pool[first_time + row]
		if not is_finite(time) or time < previous_time:
			return "Transform key times are invalid or unordered."
		previous_time = time
	if rotation:
		var normalize_authored := not bool(data.get("axis_angle_converted", false))
		for row in rows:
			var input := first + row * 4
			var q := PackedKeys.client_quaternion(
				float(values[input]), float(values[input + 1]), float(values[input + 2]),
				float(values[input + 3]), normalize_authored)
			if not q.is_finite():
				return "Transform key has invalid coordinates."
			var output := first_value + row * 4
			pool[output] = q.x
			pool[output + 1] = -q.z
			pool[output + 2] = q.y
			pool[output + 3] = q.w
	else:
		var position_scale := float(track.get("position_scale", 1.0))
		for row in rows:
			var input := first + row * 3
			var output := first_value + row * 3
			# Decoding to Godot axes and packing back to Part axes cancel.
			for axis in 3:
				pool[output + axis] = float(values[input + axis]) * position_scale
				if not is_finite(pool[output + axis]):
					return "Transform key has invalid coordinates."
	_store_key_pool(node, pool, property, rows, first_time, first_value, columns)
	return ""


static func _finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(Runs.f(float(value)))
