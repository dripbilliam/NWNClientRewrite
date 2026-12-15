extends RefCounted
# Transform-only owner for ordinary creature Parts. Scene materials, effects,
# movement, attachments and skin dispatch remain with their existing owners.
const Keys := preload("res://systems/native_render/clip_key_cache.gd")
const PackedKeys := preload("res://systems/native_data/packed_animation_keys.gd")
const Plan := preload("res://systems/native_data/model_control_plan.gd")
const Runs := preload("res://systems/model_runs.gd")
const NativeAnimation := preload("res://systems/model_native_animation.gd")
const STORAGE := &"NwnModelPoseStorage"
const RUN_FLAGS := 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 | 512
const FIELD_OFFSETS := {"position": 16, "quaternion": 28, "scale": 44}
const FIELD_WIDTHS := {"position": 3, "quaternion": 4, "scale": 1}
const STORAGE_FIELDS := {16: 3, 28: 4, 44: 1}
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
var _gob: Dictionary = {}
var _providers: Dictionary = {}
var _manual: Dictionary = {}
var _part_slots: Dictionary = {}
var _weapon_callbacks := false
var _overlay_diagnostics: OverlayDiagnostics
var _cue_sink := Callable()
var _cue_depth := 0
var _ending_named_run := false
var _advancing := false
var _closed := false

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
	for slot in part_indices.size():
		var rig_index := int(part_indices[slot])
		if rig_index < 0 or rig_index >= nodes.size() or slots.has(rig_index):
			return _reject("Creature body Part indices are invalid or repeated.")
		var node: Variant = nodes[rig_index]
		if not node is Node3D or not is_instance_valid(node) or node.is_queued_for_deletion():
			return _reject("Creature body Part is no longer a live Node3D.")
		var parent_index := int(parents[rig_index])
		var local_parent: int = slots.get(parent_index, -1)
		if slot > 0 and local_parent < 0:
			return _reject("Creature body playback requires one ordered, rooted hierarchy.")
		if not _valid_pose(node.position, node.quaternion, node.scale):
			return _reject("Creature body playback cannot seed a non-finite or non-uniform Part pose.")

		slots[rig_index] = slot
		local_parents.append(local_parent)
		children.append([])
		if local_parent >= 0:
			children[local_parent].append(slot)
		var seed := _packed_pose(node.position, node.quaternion, node.scale.x)
		parts.append({
			"id30": slot, "object": node, "view": seed, "fields": STORAGE_FIELDS,
			"source": {"type": "dummy", "children": children[slot]},
			"dirty60": int(manual_poses.has(rig_index)), "field8c": 0, "materials": [],
		})

	var storage: RefCounted = ClassDB.instantiate(STORAGE)
	var configured: Dictionary = storage.call(&"dispatch", 0, {
		"parts": parts, "binding": part_indices, "root": 0, "emitter_fields": {}, "sparse_channels": true,
	})
	if configured.has("error"):
		storage.call(&"dispatch", 8, {})
		return _reject(str(configured.error))

	_storage = storage
	_part_slots = slots
	_manual = manual_poses
	_weapon_callbacks = weapon_callbacks
	_library = _clip_library(asset, local_parents)
	_gob = {"model68": _library.ready, "model80": null, "runsE0": [], "root90": null}
	_providers = {
		"findAnimation": _find_prepared_clip,
		"createRun": func(_clip): return {},
		"destroyRun": func(_run, _bytes): pass,
		"animationScale": func(_asset, _clip): return 1.0,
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
	_library.ready[key] = {
		"name": str(source.name), "length90": float(source.length), "transition94": float(source.get("transition", 0.0)),
		"events": source.get("events", []), "plan": result.get("plan"),
	}
	failure = ""
	return true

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
	return _run_alive() and (not _advancing or _cue_depth > 0)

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

func play(name: Variant, rate: float, flags: int, start: float = 0.0) -> bool:
	if not _can_change_runs():
		return _reject("Creature body playback cannot accept a run now.")
	if not is_finite(Runs.f(rate)) or not is_finite(Runs.f(start)) or (flags & ~RUN_FLAGS) != 0:
		return _reject("Creature body playback flags, rate or start are unsupported.")
	var key := "" if name == null else Runs.lower(str(name))
	if key in ["", "null"]:
		cancel()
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

func advance(delta: float) -> void:
	if _closed or failed or not active or _advancing or not is_finite(Runs.f(delta)) or delta < 0.0:
		return
	_advancing = true
	if _overlay_diagnostics != null and _cue_sink.is_valid():
		_overlay_diagnostics.inline_cursor = 0
	Runs.advance(_gob, delta, _providers)
	_advancing = false
	if _closed:
		_release()
	else:
		_update_clock()

func cancel() -> void:
	if _closed or _storage == null or (_advancing and _cue_depth == 0):
		return
	Runs.play(_gob, null, 1.0, 0, 0.0, _providers)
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
	_gob.clear()
	_providers.clear()
	_cue_sink = Callable()
	_manual = {}
	_library = null
	_storage = null
	_part_slots.clear()
	events.clear()
	_overlay_diagnostics = null
	lifecycle_events.clear()
	replacement_weapon_completions.clear()

func _update_clock() -> void:
	var runs: Array = _gob.runsE0
	active = not failed and not runs.is_empty()
	base_active = false
	overlay_active = false
	if not active:
		return
	var current: Dictionary = runs[0]
	if (int(current.flagsC) & 40) == 0:
		_read_base_clock(current)
		return
	for run: Dictionary in runs:
		var flags := int(run.flagsC)
		if (flags & 8) != 0:
			overlay_active = true
		elif not base_active and (flags & 40) == 0:
			_read_base_clock(run)

func _read_base_clock(run: Dictionary) -> void:
	base_active = true
	clip = str(run.clip0.name)
	time = float(run.time14)
	speed = float(run.speed8)
	loop = (int(run.flagsC) & 1) == 0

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
	if _closed or failed or source.plan == null:
		return
	var result: Dictionary = _storage.call(&"dispatch", 1, {
		"plan": source.plan.blob, "time": phase, "weight": weight, "scale": position_scale,
		"manual": _manual, "scope": null, "profile": false,
	})
	if result.has("error") and not _closed:
		_fail(str(result.error))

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

static func _packed_pose(position: Vector3, rotation: Quaternion, part_scale: float) -> PackedByteArray:
	var view := PackedByteArray()
	view.resize(0x240)
	view.encode_float(16, position.x)
	view.encode_float(20, -position.z)
	view.encode_float(24, position.y)
	view.encode_float(28, rotation.w)
	view.encode_float(32, rotation.x)
	view.encode_float(36, -rotation.z)
	view.encode_float(40, rotation.y)
	view.encode_float(44, part_scale)
	return view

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

	var hierarchy: Array[Dictionary] = []
	for index in parents.size():
		hierarchy.append({
			"id34": index, "flags98": 1, "controllers78": [], "controllerCount80": 0,
			"values88": PackedFloat32Array(), "valueCount90": 0, "children68": [], "childCount70": 0,
		})
	var seen: Dictionary = {}
	for track: Dictionary in clip.tracks:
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
