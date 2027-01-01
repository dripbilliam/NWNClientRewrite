extends Node

const NativeAnimation = preload("res://systems/model_native_animation.gd")
const CreatureBodyPlayback := preload("res://systems/native_render/creature_body_playback.gd")
const REVERSE_BODY_ANIMATIONS := [3, 81, 83, 212, 238, 240, 256, 258]
# CNWCAnimBaseParts playback, 0x14099f8d0. These requests bypass both
# clothing Gobs before continuing into the body dispatcher.
const SKIP_GARMENT_ANIMATIONS := [0x1d, 0x1e, 0x22, 0x26, 0x27, 0x28, 0x29, 0x46, 0x47]
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
static var scalar_values:=preload("res://systems/native_data/scalar_representation.gd").configured()

signal animation_event(id: int, name: String, serial: int)
signal model_event(id: int, model_index: int, name: String, serial: int)
signal footfall(id: int)

var entities: Dictionary = {}

# Bind after the world commits a posed owner. A prop has one model and
# a creature may have several. Neither sends Godot poses to the renderer.
var _alloy_generation := -1
var _alloy_object := -1
var alloy_error := ""

static var _next_binding_serial := 0
var _binding_serial := 0
var _actor_events_bound := false
var _binding_initial_runs := false
var _alloy_failure: Callable

# A bound rig has fixed piece indices until withdrawal. Index the source
# attachments once, including pieces without a local player (CX add-ins).
# Clip availability, playback requests and callbacks stay live.
class PlaybackParts:
	var body := []
	var wield := []
	var garments := false
	var primary_only := false
	var idle_robe := -1
	var robe_writer: Callable
	var tail_or_wing := false
	var by_scope := {18: [], 243: [], 253: [], 252: []}

	func _init(models: Array) -> void:
		for index in models.size():
			var source: Dictionary = models[index].part_source
			if source.get("compound_item_playback", false):
				wield.append(index)
			if not source.get("follow", true): continue
			var scope := int(source.get("moving_melee_scope", -1))
			if index != 0 and by_scope.has(scope):
				by_scope[scope].append(index)
			else:
				body.append(index)
		garments = not by_scope[18].is_empty() or not by_scope[243].is_empty()
		tail_or_wing = not by_scope[253].is_empty() or not by_scope[252].is_empty()
		# Grafted parts can share a single playback recipient.
		var single_body: bool = body.size() == 1 and body[0] == 0 and wield.is_empty() and not tail_or_wing
		primary_only = single_body and not garments
		# The only extra recipient we can prove here is one following robe.
		# Other attachments still use the full ordered Parts dispatch.
		if single_body and by_scope[18].size() == 1 and by_scope[243].is_empty():
			idle_robe = by_scope[18][0]
			robe_writer = models[idle_robe].play_animation

var _bound_parts: PlaybackParts

# A receipt requires successful writes in normal Parts order (robe then
# body, or body alone). Every write voids the receipt, even
# if the request was rejected, nested or had the same clip name.
const POLE_MODES := [7, 8]
var playback_writer := 0
var _idle_ack := false
var _robe_ack_writer := -1
var _idle_source: Variant
var _idle_revision := -1
var _idle_side := -1
var _idle_addin := false
var _primary_writer: Callable

func remember_idle(id: int, source: Dictionary, revision: int, side: int, before: int) -> void:
	if not _idle_ack or gait_binding(id) == 0 or _bound_parts == null or model_event.has_connections(): return
	if _bound_parts.primary_only:
		if playback_writer != before + 1: return
	elif _bound_parts.idle_robe < 0 or _robe_ack_writer != before + 1 or playback_writer != before + 2:
		return
	_idle_source = source
	_idle_revision = revision
	_idle_side = side

func retains_idle(id: int, source: Dictionary, revision: int, side: int) -> bool:
	if not is_same(source, _idle_source) or revision != _idle_revision or side != _idle_side \
			or _idle_addin or gait_binding(id) == 0 or model_event.has_connections(): return false
	var entry: Dictionary = entities[id]
	var primary: Dictionary = entry.models[0]
	if primary.get("play_animation") != _primary_writer or primary.get("alloy_piece") != 0 \
			or entry.animation != 0 or entry.side != side or primary.get("clip") != "pause1" \
			or primary.get("speed") != 1.0 or not primary.get("loop", false) or primary.has("pole_idle") \
			or (int(entry.context.get("fieldDD", 0)) & 255) in POLE_MODES or entry.has("animation_replacements") \
			or _entry_clip_name(id, entry, 0, side) != "pause1": return false
	if _bound_parts.idle_robe >= 0:
		var index := _bound_parts.idle_robe
		var robe: Dictionary = entry.models[index]
		if robe.get("play_animation") != _bound_parts.robe_writer or robe.get("alloy_piece") != index \
				or robe.get("event_source", false) or not primary.get("event_source", false) \
				or not _follows_playback(robe) or _playback_scope(robe) != 18 \
				or robe.get("clip") != "pause1" or robe.get("speed") != 1.0 or not robe.get("loop", false) \
				or robe.has("pole_idle") or (robe.has("stock_body_owner") and not robe.stock_body_owner.replacement_weapon_completions.is_empty()):
			return false
		if not _active_idle_run(id, index): return false
	return _active_idle_run(id, 0)

func _active_idle_run(id: int, index: int) -> bool:
	# A positive length can describe an unplayed clip. Require CX's only
	# active run advancing at the accepted rate. CX retains time, blend
	# and fade on reuse (DbAnim.Runs), including the initial fade-in.
	var runs: Variant = ClassDB.class_call_static(&"NwnAlloy", &"actor_runs", _alloy_generation, id, index)
	if not runs is Array:
		alloy_error = "Read current idle run: " + str(runs)
		if _alloy_failure.is_valid(): _alloy_failure.call(alloy_error)
		return false
	if runs.size() != 1: return false
	var run: Array = runs[0]
	return run[0] == "pause1" and run[1] == 0 and run[2] == 1.0 and run[3] > 0.0 and run[4] > 0.0

# CX detected a touchdown in a clip with no authored footstep cue.
func alloy_footfall(generation: int, id: int, binding: int) -> bool:
	if not _actor_events_bound or generation != _alloy_generation or id != _alloy_object or binding != _binding_serial:
		return true
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_actor_is_live(id, entry): return true
	var trace := Trace.begin("animation.footfall", id, -1, -1, -1, str(binding), "model_rigs.gd:alloy_footfall") if Trace.active else 0
	footfall.emit(id)
	if trace: Trace.end(trace, "consumed" if binding == _binding_serial and _actor_events_bound else "invalidated")
	return binding != _binding_serial or alloy_error.is_empty()

func fail_alloy_footfall(id: int, error: String) -> void:
	if not alloy_actor_bound(id) or not alloy_error.is_empty(): return
	alloy_error = error
	if _alloy_failure.is_valid(): _alloy_failure.call(error)

func alloy_animation_event(generation: int, id: int, binding: int, index: int, event_name: String) -> bool:
	if not _actor_events_bound or generation != _alloy_generation or id != _alloy_object or binding != _binding_serial:
		if Trace.active: Trace.event("animation.callback", id, -1, -1, -1, "%d:%d:%d" % [generation, binding, index], "model_rigs.gd:alloy_animation_event", "discarded")
		return true
	if Trace.active: Trace.event("animation.recipient", id, -1, -1, -1, str(index), "model_rigs.gd:alloy_animation_event", "read")
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_root_live(entry): return true
	if index < 0 or index >= entry.models.size() or event_name.is_empty(): return false
	if Trace.active:
		Trace.event("animation.arrival", id, -1, -1, -1, "%d:%s" % [index, event_name],
			"model_rigs.gd:alloy_animation_event", "primary" if entry.models[index].get("event_source", false) else "follower")
	# CX sends lowercase start and loop prefixes even on a repeated request.
	# Only raw model listeners receive these. Check connections on each arrival,
	# including nested requests. Done events can be weapon completions.
	var raw_listener := model_event.has_connections()
	if not raw_listener and (event_name.begins_with("start") or event_name.begins_with("loop")):
		return true
	var model: Dictionary = entry.models[index]
	var serial := int(model.get("play_serial", 0))
	if Trace.active: Trace.event("animation.serial", id, -1, -1, -1, str(index), "model_rigs.gd:alloy_animation_event", "read")
	if raw_listener:
		var trace := Trace.begin("animation.callback", id, -1, -1, -1, "%d:%d:%s" % [binding, index, event_name],
			"model_rigs.gd:model_event") if Trace.active else 0
		model_event.emit(id, index, event_name, serial)
		if trace: Trace.end(trace, "consumed" if binding == _binding_serial and _actor_events_bound else "invalidated")
		if not _actor_events_bound or binding != _binding_serial or not _cue_actor_is_live(id, entry): return true
	if not model.get("event_source", false): return true
	if Trace.active: Trace.event("animation.normalize", id, -1, -1, -1, str(index), "model_rigs.gd:alloy_animation_event", "lowercase")
	var key := event_name.to_lower()
	if key in CreatureBodyPlayback.WEAPON_COMPLETIONS or not (key.begins_with("start") or key.begins_with("loop") or key.begins_with("done")):
		var trace := Trace.begin("animation.callback", id, -1, -1, -1, "%d:%d:%s" % [binding, index, event_name],
			"model_rigs.gd:animation_event") if Trace.active else 0
		animation_event.emit(id, event_name, serial)
		if trace: Trace.end(trace, "consumed" if binding == _binding_serial and _actor_events_bound else "invalidated")
	return true

func _play_animation(clip: String, speed: float, flags: int, start: float, index: int, serial: int) -> bool:
	if serial != _binding_serial or _alloy_generation < 0 or not alloy_error.is_empty(): return false
	playback_writer += 1
	_idle_source = null
	_idle_ack = false
	var trace := Trace.begin("animation.request", _alloy_object, -1, -1, -1, "%d:%d:%s" % [serial, index, clip],
		"model_rigs.gd:_play_animation") if Trace.active else 0
	var result: String = ClassDB.class_call_static(&"NwnAlloy", &"request_animation",
		_alloy_generation, _alloy_object, index, clip, speed, flags, start)
	if serial != _binding_serial or _alloy_generation < 0 or not alloy_error.is_empty():
		if trace: Trace.end(trace, "invalidated")
		return false
	if trace: Trace.end(trace, "submitted" if result.is_empty() else ("rejected" if result == "unplayed" else "failed"))
	if result == "unplayed":
		if not _binding_initial_runs: return false
		result = "CX rejected initial clip %s on piece %d" % [clip,index]
	alloy_error = result
	if not alloy_error.is_empty() and _alloy_failure.is_valid(): _alloy_failure.call(alloy_error)
	if result.is_empty() and _actor_events_bound and not _binding_initial_runs and entities.has(_alloy_object):
		# Keep only the base request identity for gameplay. CX supplies all
		# playback phases, including retained/reversed and add-in clips.
		var model: Dictionary = entities[_alloy_object].models[index]
		var cleared := clip.is_empty() or clip.nocasecmp_to("null") == 0
		if cleared or (flags & (8 | 32 | 128 | 512)) == 0:
			var current := "" if cleared else clip
			if current.nocasecmp_to("current") == 0: current = model.get("clip", "")
			if model.get("clip", "") != current or (flags & 64) != 0:
				model.play_serial = int(model.get("play_serial", 0)) + 1
			model.clip = current
			model.speed = speed
			model.loop = (flags & 1) == 0
			if flags == 0 and clip == "pause1" and speed == 1.0 and start == 0.0:
				_idle_ack = index == 0
				if _bound_parts != null and index == _bound_parts.idle_robe: _robe_ack_writer = playback_writer
	return alloy_error.is_empty()

# An explicit Gob request takes a model resref. Clip replacements and overlay
# flags do not select a model. Keep the extra source entirely in CX.
func load_add_in_animations(id: int, index: int, resref: String) -> String:
	if id != _alloy_object or _alloy_generation < 0: return "No bound Alloy animation owner for " + str(id)
	_idle_source = null
	_idle_addin = true
	return ClassDB.class_call_static(&"NwnAlloy", &"load_add_in_animations", _alloy_generation, id, index, resref)

func remove_add_in_animations(id: int, index: int) -> String:
	if id != _alloy_object or _alloy_generation < 0: return "No bound Alloy animation owner for " + str(id)
	_idle_source = null
	_idle_addin = true
	return ClassDB.class_call_static(&"NwnAlloy", &"remove_add_in_animations", _alloy_generation, id, index)

func _send_animation(clip: String, speed: float, flags: int, start: float, index: int, initial_run := false) -> String:
	return ClassDB.class_call_static(&"NwnAlloy", &"play_animation", _alloy_generation,
		_alloy_object, index, clip, speed, flags, start, int(initial_run))

# Only for a new native actor. Hand CX the already accepted runs in
# insertion order, then verify its final slots before the first advance.
func _admit_actor_runs(runs: Array, look: Variant, index: int) -> void:
	var active: Array = []
	for run: Dictionary in runs:
		# A completed one-shot is waiting only for gameplay's Done event.
		if run.done24 or is_same(run, look): continue
		active.append(run)
	for i in range(active.size() - 1, -1, -1):
		var run: Dictionary = active[i]
		alloy_error = _send_animation(str(run.clip0.name), run.speed8, run.flagsC, run.time14, index, true)
		if not alloy_error.is_empty(): return
	for i in range(active.size() - 1, -1, -1):
		var run: Dictionary = active[i]
		alloy_error = ClassDB.class_call_static(&"NwnAlloy", &"seed_actor_run", _alloy_generation,
			_alloy_object, index, i, str(run.clip0.name), run.speed8, run.flagsC, run.time14,
			run.weight18, run.transition1c)
		if not alloy_error.is_empty(): return

# Callable.bind equality ignores the values of bound arguments. Give each
# admitted piece a distinct writer so another piece or an earlier admission
# can't satisfy the idle receipt. Capture the serial once at admission.
func _piece_writer(index: int, serial: int) -> Callable:
	return func(clip: String, speed: float, flags: int, start: float) -> bool:
		return _play_animation(clip, speed, flags, start, index, serial)

func bind_alloy_models(generation: int, id: int, pieces: int, failed: Callable = Callable(), admitting_actor: bool = false) -> String:
	if _alloy_generation >= 0 or not entities.has(id) or entities[id].models.size() != pieces:
		return "Alloy model binding disagrees with the admitted rig for " + str(id)
	_next_binding_serial += 1
	_binding_serial = _next_binding_serial
	_binding_initial_runs = true
	_alloy_generation = generation
	_alloy_object = id
	alloy_error = ""
	if admitting_actor:
		alloy_error = ClassDB.class_call_static(&"NwnAlloy", &"bind_actor_events", generation, id, self, _binding_serial)
		if not alloy_error.is_empty():
			_binding_initial_runs = false
			return alloy_error
		_actor_events_bound = true
	var models: Array = entities[id].models
	for index in models.size():
		var model: Dictionary = models[index]
		var play := _piece_writer(index, _binding_serial) if admitting_actor else _play_animation.bind(index, _binding_serial)
		if index == 0: _primary_writer = play
		model.play_animation = play
		model.alloy_piece = index
		# Admission can occur partway through a run. Seed the active queues
		# once in their original insertion order, then use live requests.
		if model.has("stock_body_owner"):
			model.stock_body_owner.bind_play_animation(play, _admit_actor_runs.bind(index) if admitting_actor else Callable())
		elif model.has("native_owner"):
			var gob: Dictionary = model.native_owner.gob
			gob.play_animation = play
			if admitting_actor:
				_admit_actor_runs(gob.runsE0, null, index)
			else:
				for i in range(gob.runsE0.size() - 1, -1, -1):
					var run: Dictionary = gob.runsE0[i]
					play.call(str(run.clip0.name), float(run.speed8), int(run.flagsC), float(run.time14))
		elif is_instance_valid(model.get("player")) and model.player.is_playing() and not str(model.clip).is_empty():
			if not model.has("base_run_flags"):
				alloy_error = "Missing authored run flags for " + str(id)
				break
			play.call(str(model.clip), float(model.speed), int(model.base_run_flags), model.player.current_animation_position)
		if not alloy_error.is_empty(): break
	_binding_initial_runs = false
	if alloy_error.is_empty():
		_alloy_failure = failed
		if admitting_actor:
			if entities[id].get("creature_playback", false):
				_bound_parts = PlaybackParts.new(models)
			# The initial snapshot is now owned by CX. No secondary run,
			# player, authored event window or pose advances while admitted.
			for model: Dictionary in models:
				if model.has("stock_body_owner"):
					model.stock_body_owner.release_gameplay_runs()
				elif model.has("native_owner"):
					model.native_owner.gob.runsE0.clear()
					model.native_owner.events.clear()
				if is_instance_valid(model.get("player")): model.player.stop(true)
			_refresh_processing()
	return alloy_error

func unbind_alloy_models(generation: int, id: int, resume_gameplay := false) -> String:
	if _alloy_generation != generation or _alloy_object != id: return ""
	var snapshots := []
	var error := ""
	var entry: Variant = entities.get(id)
	if _actor_events_bound:
		_actor_events_bound = false
		_idle_source = null
		_idle_ack = false
		_idle_addin = false
		_robe_ack_writer = -1
		error = ClassDB.class_call_static(&"NwnAlloy", &"unbind_actor_events", generation, id, _binding_serial)
		if error.is_empty() and resume_gameplay and entry != null and _cue_actor_is_live(id, entry):
			for index in entry.models.size():
				var runs: Variant = ClassDB.class_call_static(&"NwnAlloy", &"actor_runs", generation, id, index)
				if not runs is Array:
					error = "Read retiring actor playback: " + str(runs)
					break
				snapshots.append(runs)
	_bound_parts = null
	_primary_writer = Callable()
	_alloy_generation = -1
	_alloy_object = -1
	_alloy_failure = Callable()
	for model: Dictionary in entities.get(id, {}).get("models", []):
		model.erase("play_animation")
		model.erase("alloy_piece")
		if model.has("stock_body_owner"): model.stock_body_owner.bind_play_animation(Callable())
		if model.has("native_owner"): model.native_owner.gob.erase("play_animation")
	if error.is_empty() and not snapshots.is_empty():
		for index in snapshots.size():
			if not _resume_gameplay(entry.models[index], snapshots[index]):
				error = "Could not resume withdrawn actor %d piece %d" % [id, index]
				break
	_refresh_processing()
	return error

func _resume_gameplay(model: Dictionary, slots: Array) -> bool:
	if slots.is_empty():
		model.clip = ""
		model.dormant_finished = true
		return true
	model.dormant_finished = false
	if model.has("stock_body_owner"):
		var owner: CreatureBodyPlayback = model.stock_body_owner
		if not owner.resume_gameplay_runs(slots): return false
		model.clip = owner.clip
		model.speed = owner.speed
		model.loop = owner.loop
		model.last_time = owner.time
		return true
	if model.has("native_owner"):
		var native: NativeAnimation = model.native_owner
		for index in range(slots.size() - 1, -1, -1):
			var row: Array = slots[index]
			if not native.play(row[0], row[2], row[1], row[3]): return false
		native.events.clear()
		_native_clock(model)
		return CreatureBodyPlayback.restore_run_times(native.gob.runsE0, slots)
	if slots.size() != 1 or not is_instance_valid(model.get("player")): return false
	var base: Array = slots[0]
	_play(model, base[0], (int(base[1]) & 1) == 0, base[2], base[3], true, false, true, true)
	return model.player.is_playing()


var registry
var idle_suspended: bool=true
var _pose_advancement_suspended := false
var stock_gob_bounds_after_pose := Callable()
var _bound_admissions: Dictionary
var _tracks_bound_admission := false
var stock_creature_pose := ClassDB.class_exists(CreatureBodyPlayback.STORAGE) and ClassDB.class_has_method(CreatureBodyPlayback.STORAGE, &"dispatch")
var _event_batches: Array=[]
var event_batch_counts:={"allocated":0,"reused":0}
var event_batch_rows:=0
var event_empty_models:=0
var event_interval_models:=0

func _event_batch() -> Array:
	if not _event_batches.is_empty():event_batch_counts.reused+=1;return _event_batches.pop_back()
	event_batch_counts.allocated+=1
	return []
func _release_event_batch(batch: Array) -> void:
	batch.clear()
	# Nested synchronous callbacks borrow independent batches. Cleared scratch
	# contains no models/entities and has a fixed retained high-water bound.
	if _event_batches.size()<4:_event_batches.append(batch)
func event_batch_snapshot() -> Dictionary:
	var result:=event_batch_counts.duplicate()
	result.merge({"rows":event_batch_rows,"empty_models":event_empty_models,"interval_models":event_interval_models,"retained_batches":_event_batches.size()})
	return result

var _direct_clip_names := false

func _init() -> void:
	var script: Script = get_script()
	_direct_clip_names = script != null and script.get_base_script() == null
	set_process(false)

func _ready() -> void:
	_refresh_processing()

func set_pose_advancement_suspended(value: bool) -> void:
	if _pose_advancement_suspended == value:
		return
	_pose_advancement_suspended = value
	_refresh_processing()

# An admitted character Gob still advances its fifth-visit counter after
# the last run ends. A single rig can have independently admitted children.
func track_character_bounds(after_pose: Callable) -> void:
	stock_gob_bounds_after_pose = after_pose
	_tracks_bound_admission = after_pose.is_valid()
	_bound_admissions.clear()
	_refresh_processing()

func set_bound_admission(admitted: bool, owner: int) -> void:
	if not _tracks_bound_admission:
		return
	if admitted:
		_bound_admissions[owner] = true
	elif not _bound_admissions.erase(owner):
		return
	_refresh_processing()

func _refresh_processing() -> void:
	if _pose_advancement_suspended or (_actor_events_bound and entities.size() == 1 and entities.has(_alloy_object)):
		set_process(false)
		idle_suspended = true
		return
	if not _bound_admissions.is_empty() and not entities.is_empty() and stock_gob_bounds_after_pose.is_valid():
		if idle_suspended:
			set_process(true)
			idle_suspended = false
		return
	# A rigid, unanimated model has no per-frame rig work. Its Node3D parts
	# still follow their parent. A completed one-shot needs no more work
	# unless it has attachments or a manual pose.
	for entry in entities.values():
		if not entry.get("manual_poses",{}).is_empty() or not entry.get("attachments",[]).is_empty():
			if idle_suspended:set_process(true);idle_suspended=false
			return
		# Legacy/ad-hoc entries without the construction index retain their
		# original scheduling. The normal construction contract always supplies
		# animated_models, including an empty list for a fully rigid owner.
		if not entry.has("animated_models"):
			if not entry.get("models",[]).is_empty():
				if idle_suspended:set_process(true);idle_suspended=false
				return
			continue
		for model_index in entry.animated_models:
			if int(model_index)<0 or int(model_index)>=entry.models.size():continue
			var model: Dictionary=entry.models[int(model_index)]
			if model.has("native_owner") or not model.get("dormant_finished",false) or model.get("player")!=null and model.player.is_playing():
				if idle_suspended:set_process(true);idle_suspended=false
				return
	# Node automatically enables scripted _process before _ready; always
	# suspend an empty owner here, even if _init already set its idle marker.
	set_process(false);idle_suspended=true

func _animation_finished(_animation: StringName,player: AnimationPlayer) -> void:
	# Resolve the *current* model only at completion. Capturing its Dictionary
	# in a persistent signal would retain retired/replaced model resources.
	var found:=false
	for entry in entities.values():
		for model in entry.get("models",[]):
			if model.get("player")==player:
				model.dormant_finished=true
				found=true
	if found:_refresh_processing()

func _animation_started(_animation: StringName,player: AnimationPlayer) -> void:
	# External callers can hold a part's AnimationPlayer and call play()
	# without entering ModelRigs._play. Wake the current owner immediately.
	var found:=false
	for entry in entities.values():
		for model in entry.get("models",[]):
			if model.get("player")==player:
				model.dormant_finished=false
				found=true
	# An already active owner is processing. Only an idle owner needs the
	# full eligibility walk to wake for an externally started player.
	if found and idle_suspended:_refresh_processing()

func _bind_animation_lifecycle(player: AnimationPlayer,source: Node=null) -> void:
	if source!=null and source!=self:
		if source.has_method("_animation_finished"):
			var old_finished: Callable=Callable(source,"_animation_finished").bind(player)
			if player.animation_finished.is_connected(old_finished):player.animation_finished.disconnect(old_finished)
		if source.has_method("_animation_started"):
			var old_started: Callable=Callable(source,"_animation_started").bind(player)
			if player.animation_started.is_connected(old_started):player.animation_started.disconnect(old_started)
	var finished: Callable=_animation_finished.bind(player)
	if not player.animation_finished.is_connected(finished):player.animation_finished.connect(finished)
	var started: Callable=_animation_started.bind(player)
	if not player.animation_started.is_connected(started):player.animation_started.connect(started)

static func configured_prepared_clips() -> bool: return not OS.get_cmdline_user_args().has("--clip-preparation=main")
var use_prepared_clips:=configured_prepared_clips()
var stats := {"entities": 0, "nodes": 0, "players": 0, "clips": 0, "indexed_clip_models":0,"indexed_clip_metadata":0,"rigid_meshes": 0, "unsupported_channels": [], "pose_frames": 0, "missing_requested_clips": [], "failures": []}

var _configuration
var configuration_steps:=0
var configuration_max_step_us:=0
func begin_configure(value,pivots: Dictionary,metadata: Dictionary) -> bool:
	if _configuration!=null or OS.get_thread_caller_id()!=OS.get_main_thread_id():return false
	registry=value
	if metadata.get("rigs",{}).get("version",0)!=1:return false
	_configuration=preload("res://systems/native_render/rig_construction.gd").new();_configuration.configure(self,pivots,metadata);return true
func configure_step(maximum_units: int=8,budget_us: int=1500) -> Dictionary:
	if OS.get_thread_caller_id()!=OS.get_main_thread_id():return {"status":"failed","reason":"Rig construction requires main thread","units":0}
	if _configuration==null:return {"status":"failed","reason":"No pending rig construction","units":0}
	var result: Dictionary=_configuration.step(maximum_units,budget_us);configuration_steps+=1;configuration_max_step_us=maxi(configuration_max_step_us,int(result.get("step_us",0)))
	if result.status!="pending":_configuration=null
	return result
func cancel_configure() -> void:
	if _configuration!=null:_configuration.cancel();_configuration=null
func _notification(what: int) -> void:
	# An off-tree preview can be freed without receiving _exit_tree(). Return
	# borrowed meshes before Node releases the private construction children.
	if what==NOTIFICATION_PREDELETE and _configuration!=null:_configuration.cancel();_configuration=null
func configure(value,pivots: Dictionary,metadata: Dictionary) -> void:
	if not begin_configure(value,pivots,metadata):return
	while _configuration!=null:
		var result:=configure_step(65536,0)
		if result.status=="failed":_fail(str(result.reason));return

func forget_entity(id: int) -> void:
	if not entities.has(id):
		return
	for model in entities[id].models:
		_close_playback(model)
	for key in entities[id].get("counts", {}):
		stats[key] -= entities[id].counts[key]
	entities.erase(id)
	_refresh_processing()

# The native helper writes gameplay attachments up to the first external
# anchor. CX owns the drawable parts and their skinning.
static var _attachment_writer: RefCounted = ClassDB.instantiate("NwnRigSkinPublisher") \
	if ClassDB.class_exists("NwnRigSkinPublisher") and ClassDB.class_has_method("NwnRigSkinPublisher", &"sync_attachments") else null

func sync_attachments(id: int) -> void:
	if not entities.has(id):return
	var entry: Dictionary = entities[id]
	var wearer_scale:=float(entry.get("wearer_visual_scale",1.0))
	var rows: Array = entry.attachments
	var next := 0
	if _attachment_writer != null:
		next = _attachment_writer.call(&"sync_attachments", entry, rows, wearer_scale)
	# A setter can change later rows or replace entry.nodes. Continue in
	# the original live Array from the first row that has not been written.
	while next < rows.size():
		var attachment = rows[next]
		next += 1
		var held: Node3D = entry.nodes[int(attachment.node)]
		var external: bool = attachment.has("external_anchor")
		var anchor = attachment.external_anchor if external else entry.nodes[int(attachment.anchor)]
		if not is_instance_valid(anchor) or anchor.is_queued_for_deletion():
			if external:held.visible = false
			continue
		if external:held.visible = bool(attachment.get("reference_visible",true))
		var rotation: Quaternion = (held.global_basis if int(attachment.get("flags",0)) == 3 else anchor.global_basis).orthonormalized().get_rotation_quaternion()
		var held_scale:=_vec(attachment.scale)
		# The item uses the creature Gob's visual scale, independent of hand bone scale.
		if not external and wearer_scale!=1.0:held_scale*=wearer_scale
		var target:=Transform3D(Basis(rotation).scaled(held_scale),anchor.global_position)
		# Idle held objects often keep the exact same world transform. Avoid
		# re-dirtying their subtree; still read the live transform so an external
		# pose edit is corrected on the next rig update.
		if held.global_transform!=target:held.global_transform=target

# Anchor membership and node selection use the same immutable authored names.
# Keep the lowest physical index for duplicate names, never a live node.
static func authored_part_index(id: int, entry: Dictionary, model_index: int, parts: Array) -> Variant:
	var fields: Variant = entry.get("authored_names")
	if not entry.has("named_parts") or not parts.is_read_only() or not fields is Array or not fields.is_read_only():
		return null
	var binding: Variant = entry.named_parts.get(model_index)
	if binding == null or not is_same(binding.parts, parts) or not is_same(binding.names, fields):
		if Trace.active: Trace.event("rig.part_index", id, -1, -1, -1, str(model_index), "model_rigs.gd:authored_part_index", "built")
		var lookup := {}
		for part in parts:
			var index := int(part)
			var key := str(fields[index]).to_lower()
			if index < int(lookup.get(key, 0x7fffffff)):
				lookup[key] = index
		lookup.make_read_only()
		binding = {"parts": parts, "names": fields, "lookup": lookup}
		entry.named_parts[model_index] = binding
	return binding.lookup

func node_for(id: int, model_index: int, part_name: String = "root") -> Node3D:
	var entry: Variant = entities.get(id)
	if entry == null or model_index < 0 or model_index >= entry.model_parts.size():
		return null
	var parts: Array = entry.model_parts[model_index]
	var requested := part_name.to_lower()
	var root := requested == "root"
	var chosen := -1
	if not root:
		var lookup: Variant = authored_part_index(id, entry, model_index, parts)
		if lookup != null:
			chosen = lookup.get(requested, -1)
			return entry.nodes[chosen] if chosen >= 0 else null
	# Model parts can be unordered and names can repeat. Only a lower
	# physical index can change the result, even if its parent changed.
	var fields: Variant = entry.get("parents" if root else "authored_names")
	for part in parts:
		var index := int(part)
		if chosen >= 0 and index >= chosen:
			continue
		var matches: bool = not parts.has(int(fields[index])) if root else str(fields[index]).to_lower() == requested
		if matches:
			chosen = index
			if chosen == 0:
				break
	return entry.nodes[chosen] if chosen >= 0 else null
func node_at(id: int,index: int) -> Node3D:
	return entities[id].nodes[index] if entities.has(id) and index>=0 and index<entities[id].nodes.size() else null

func alloy_actor_bound(id: int) -> bool:
	return _actor_events_bound and _alloy_object == id

func gait_binding(id: int) -> int:
	return _binding_serial if alloy_actor_bound(id) and not _binding_initial_runs and alloy_error.is_empty() else 0

# This consumer already speaks engine world coordinates. No Godot node
# transform is sampled or changed when the actor belongs to the native DB.
func alloy_actor_part_pose(id: int, index: int, part: String) -> Array:
	if not alloy_actor_bound(id) or not alloy_error.is_empty(): return []
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_actor_is_live(id, entry): return []
	var pose: Variant = ClassDB.class_call_static(&"NwnAlloy", &"actor_part_pose", _alloy_generation, id, index, part)
	if pose is Array: return pose
	alloy_error = str(pose)
	if _alloy_failure.is_valid(): _alloy_failure.call(alloy_error)
	return []

func playback_state(id: int,model_index: int) -> Dictionary:
	return sample_playback(id, model_index, false)

func sample_playback(id: int, model_index: int, include_primary_length: bool) -> Dictionary:
	if not entities.has(id) or model_index<0 or model_index>=entities[id].models.size(): return {}
	var model: Dictionary=entities[id].models[model_index]
	var clip := str(model.get("clip",""))
	var phase: float
	var serial := int(model.get("play_serial", 0))
	if _alloy_generation >= 0 and id == _alloy_object:
		var sample := _alloy_animation(model_index, clip, "model_rigs.gd:playback_state")
		phase = maxf(0.0, sample.x)
		# CX resolves both fields against the same live run. The caller still
		# checks the requested clip before using this single handoff sample.
		if include_primary_length and model_index == 0 and not clip.is_empty() and _actor_events_bound \
				and not _binding_initial_runs and model.get("alloy_piece") == 0 \
				and model.get("event_source", false) and _follows_playback(model):
			return {"clip":clip, "time":phase, "serial":serial, "primary_length":maxf(0.0, sample.y)}
	else:
		phase = float(model.get("last_time", 0.0))
	return {"clip":clip, "time":phase, "serial":serial}

# The native particle stream consumes clip and time synchronously before
# calling another emitter. Reuse the container only, never the sampled values.
var _particle_clock_sample := {"clip":"", "time":0.0}

func _particle_playback(id: int, model_index: int) -> Dictionary:
	const EMPTY := {}
	var entity: Variant = entities.get(id)
	if entity == null or model_index < 0 or model_index >= entity.models.size(): return EMPTY
	var model: Dictionary = entity.models[model_index]
	_particle_clock_sample.clip = str(model.get("clip", ""))
	_particle_clock_sample.time = maxf(0.0, _alloy_animation(model_index, _particle_clock_sample.clip, "model_rigs.gd:_particle_playback")[0]) if _alloy_generation >= 0 and id == _alloy_object else float(model.get("last_time", 0.0))
	return _particle_clock_sample

func set_manual_pose(id: int, node: Node3D, position: Vector3, quaternion: Quaternion) -> bool:
	if not entities.has(id) or not is_instance_valid(node):
		return false
	var entry: Dictionary = entities[id]
	var index: int = entry.nodes.find(node)
	if index < 0:
		return false
	entry.manual_poses[index] = {"position": position, "quaternion": quaternion, "scale": node.scale}
	_refresh_processing()
	for model in entry.models:
		if model.has("native_owner"): model.native_owner.pose.set_manual(index, position, quaternion)
		if model.has("stock_body_owner"): model.stock_body_owner.seed_manual(index, position, quaternion, node.scale)
	node.position = position
	node.quaternion = quaternion
	return true

func play_native(id: int, model_index: int, clip: Variant, speed: float, flags: int, time: float) -> bool:
	if not entities.has(id) or model_index < 0 or model_index >= entities[id].models.size(): return false
	var entry: Dictionary = entities[id]
	var model: Dictionary = entry.models[model_index]
	if (_actor_events_bound and id == _alloy_object) or model.has("stock_body_owner") or not model.asset_source.get("nativeAnimation") is Dictionary:
		return model.has("play_animation") and model.play_animation.call("" if clip == null else str(clip), speed, flags, time)
	if not model.has("native_owner"):
		var native_owner := NativeAnimation.new()
		native_owner.configure(model.asset_source, model.part_source, entry)
		model["native_owner"] = native_owner
		if model.has("play_animation"): native_owner.gob.play_animation = model.play_animation
		if entry.has("animated_models") and not entry.animated_models.has(model_index): entry.animated_models.append(model_index)
		_refresh_processing()
		if model.player != null: model.player.stop()
	var result: bool = model.native_owner.play(clip, speed, flags, time)
	if result:
		model.play_serial = int(model.get("play_serial", 0)) + 1
		_native_clock(model)
		_emit_native_events(id, model_index, model)
	return result

func sample_native_clip_fraction(id: int,model_index: int,clip: String,fraction: float) -> bool:
	if not entities.has(id) or model_index<0 or model_index>=entities[id].models.size(): return false
	var model: Dictionary=entities[id].models[model_index]
	if not model.asset_source.get("nativeAnimation") is Dictionary: return false
	var length:=0.0
	for source in model.asset_source.get("clips",[]):
		if str(source.name).to_lower()==clip.to_lower():
			length=float(source.length)
			break
	if length<=0.0: return false
	# Original weather setter removes the previous run, advances externally
	# by the clip length at intensity speed, then freezes that same run.
	play_native(id,model_index,clip,0,128,0)
	if not play_native(id,model_index,clip,fraction,0,0): return false
	model.native_owner.advance(length)
	_native_clock(model)
	return play_native(id,model_index,clip,0,0,0)

func _emit_native_events(id: int, model_index: int, model: Dictionary) -> void:
	var pending: Array = model.native_owner.events.duplicate()
	model.native_owner.events.clear()
	for event in pending:
		model_event.emit(id, model_index, str(event), int(model.get("play_serial", 0)))
		if model.get("event_source", false): animation_event.emit(id, str(event), int(model.get("play_serial", 0)))

func _native_clock(model: Dictionary) -> void:
	var runs: Array = model.native_owner.gob.runsE0
	if not runs.is_empty():
		model.clip = str(runs[0].clip0.name)
		model.speed = float(runs[0].speed8)
		model.last_time = float(runs[0].time14)
		model.loop = not (int(runs[0].flagsC) & 1)
		model.base_run_flags = int(runs[0].flagsC) & 7
		model.base_run_start = 0.0

func adopt_entities(source, ids: Array) -> void:
	for id in ids:
		if not source.entities.has(id):
			continue
		entities[id] = source.entities[id]
		for model in entities[id].models:
			var player: AnimationPlayer=model.get("player")
			if is_instance_valid(player):_bind_animation_lifecycle(player,source)
		for key in entities[id].counts:
			stats[key] += entities[id].counts[key]
	for channel in source.stats.unsupported_channels:
		if not stats.unsupported_channels.has(channel):
			stats.unsupported_channels.append(channel)
	_refresh_processing()

func _model(root: Node3D, nodes: Array[Node3D], source: Dictionary, asset: Dictionary) -> Dictionary:
	if asset.clips.is_empty():
		return {"player": null, "names": {}, "clip": "", "loop": false, "speed": 1.0}
	var player := AnimationPlayer.new()
	if has_meta("_nwn_rig_phase_owner"):
		player.set_meta("_nwn_rig_phase_player", true)
	root.add_child(player)
	player.root_node = NodePath("..")
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var library := AnimationLibrary.new()
	var names: Dictionary = {}
	var deferred: Dictionary = {}
	var defaults: Array = source.get("defaults", asset.defaults)
	var indexed_lazy: bool=use_prepared_clips and bool(asset.get("lazyClips",false)) and asset.get("clipIndex") is Dictionary
	# _clip_resource only reads this immutable source map; the bound tracks,
	# AnimationLibrary, event copies and playback clocks remain private.
	var controlled: Dictionary = asset.controlled if indexed_lazy and asset.has("controlled") else asset.get("controlled", {}).duplicate(true)
	for clip in ([] if asset.has("controlled") else asset.clips):
		for channel in clip.tracks:
			var key := str(int(channel.part)) + ":" + str(channel.property)
			var previous: Dictionary = controlled.get(key, {})
			controlled[key] = {"part": int(channel.part), "property": str(channel.property), "bezier": previous.get("bezier", false) or channel.get("sourceInterpolation") == "bezier"}
	for clip in ([] if indexed_lazy else asset.clips):
		if asset.get("lazyClips", false): deferred[str(clip.name)] = clip; continue
		var name := "clip_%s" % names.size()
		library.add_animation(name, _clip_resource(root, nodes, source, defaults, controlled, clip))
		names[str(clip.name)] = name
		stats.clips += 1
	player.add_animation_library("", library)
	stats.players += 1
	for unsupported in asset.get("unsupported", []):
		if not stats.unsupported_channels.has(unsupported):
			stats.unsupported_channels.append(unsupported)
	var event_map := {}
	var transitions := {}
	for clip in ([] if indexed_lazy else asset.clips):
		event_map[str(clip.name)] = clip.get("events", []).duplicate(true)
		transitions[str(clip.name)] = float(clip.get("transition", 0.0))
	var model := {"player": player, "names": names, "clip": "", "loop": false, "follow": source.get("follow", true), "speed": float(source.get("speed", 1.0)), "events": event_map, "transitions": transitions, "play_serial": 0, "last_time": float(source.get("time", 0.0))}
	# Only a completion observed by this owner may suspend a formerly active
	# AnimationPlayer. Externally stopped or never-started players retain the
	# old callback policy, so their queued work is not silently reclassified.
	_bind_animation_lifecycle(player)
	if indexed_lazy: model["indexed_asset"]=asset; stats.indexed_clip_models+=1
	if indexed_lazy or not deferred.is_empty():
		if not indexed_lazy: model["deferred"] = deferred
		model["clip_builder"] = {"root": root, "nodes": nodes, "source": source, "defaults": defaults, "controlled": controlled, "library": library}
	_play(model, str(source.get("clip", "")), bool(source.get("loop", true)), model.speed, float(source.get("time", 0.0)))
	return model

const ClipKeyCache = preload("res://systems/native_render/clip_key_cache.gd")

func _clip_resource(root: Node3D, nodes: Array[Node3D], source: Dictionary, defaults: Array, controlled: Dictionary, clip: Dictionary) -> Animation:
	var animation := Animation.new()
	animation.length = maxf(0.001, float(clip.length))
	var channels: Dictionary = {}
	for channel in clip.tracks: channels[str(int(channel.part)) + ":" + str(channel.property)] = channel
	for channel_key in controlled:
		var part := int(controlled[channel_key].part)
		var property: String = controlled[channel_key].property
		var node: Node3D = nodes[int(source.parts[part])]
		var target_path := str(root.get_path_to(node))
		var property_path := target_path + ":" + property
		var channel: Dictionary = channels.get(channel_key, {"keys": [{"time": 0.0, "value": defaults[part][property]}], "sourceInterpolation": "linear"})
		if controlled[channel_key].bezier and property != "quaternion":
			var keys: Array = ClipKeyCache.keys(channel)
			for axis in 3:
				var track := animation.add_track(Animation.TYPE_BEZIER)
				animation.track_set_path(track, NodePath(property_path + ":" + ["x", "y", "z"][axis]))
				for index in keys.size():
					var key: Dictionary = keys[index]
					var time := float(key.time)
					var value_at_key := float(key.value[axis])
					var incoming := Vector2.ZERO
					var outgoing := Vector2.ZERO
					if index > 0:
						incoming.x = -(time - float(keys[index - 1].time)) / 3.0
						incoming.y = float(key["in"][axis]) if channel.sourceInterpolation == "bezier" else (float(keys[index - 1].value[axis]) - value_at_key) / 3.0
					if index + 1 < keys.size():
						outgoing.x = (float(keys[index + 1].time) - time) / 3.0
						outgoing.y = float(key.out[axis]) if channel.sourceInterpolation == "bezier" else (float(keys[index + 1].value[axis]) - value_at_key) / 3.0
					animation.bezier_track_insert_key(track, time, value_at_key, incoming, outgoing)
			continue
		var type := Animation.TYPE_POSITION_3D if property == "position" else (Animation.TYPE_ROTATION_3D if property == "quaternion" else Animation.TYPE_SCALE_3D)
		ClipKeyCache.append_transform(animation, NodePath(target_path), type, channel)
	return animation

func _deferred_clip(model: Dictionary,name: String) -> Dictionary:
	const EMPTY := {}
	if model.has("indexed_asset"):
		var asset: Dictionary=model.indexed_asset
		return asset.clips[int(asset.clipIndex[name])] if asset.clipIndex.has(name) else EMPTY
	return model.get("deferred", EMPTY).get(name, EMPTY)

func _play(model: Dictionary, name: String, loop: bool, speed: float, time: float = 0.0, restart: bool = false, blend_clip_change: bool = false, immediate: bool = false, resume: bool = false) -> void:
	if model.has("play_animation"):
		var flags := (0 if loop else 1) | (2 if immediate else 0) | (64 if restart and not resume else 0)
		if not model.play_animation.call(name, speed, flags, time): return
		if _actor_events_bound: return
	var deferred_clip: Dictionary=_deferred_clip(model,name) if not model.names.has(name) else {}
	if not model.names.has(name) and not deferred_clip.is_empty():
		var builder: Dictionary = model.clip_builder
		var prepared_key := "clip_%s" % model.names.size()
		builder.library.add_animation(prepared_key, _clip_resource(builder.root, builder.nodes, builder.source, builder.defaults, builder.controlled, deferred_clip))
		model.names[name] = prepared_key
		if model.has("indexed_asset"):
			model.events[name]=deferred_clip.get("events",[]).duplicate(true)
			model.transitions[name]=float(deferred_clip.get("transition",0.0))
			stats.indexed_clip_metadata+=1
			if model.has("entity_counts"): model.entity_counts.indexed_clip_metadata+=1
		stats.clips += 1
		if model.has("entity_counts"): model.entity_counts.clips += 1
	if not model.names.has(name):
		return
	var player: AnimationPlayer = model.player
	var key: String = model.names[name]
	var clip_changed: bool = model.clip != name
	if clip_changed or model.loop != loop or resume:
		player.get_animation(key).loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	player.speed_scale = speed
	# Stock reuses a running Gob clip when the paired code reverses its rate.
	var keep_cursor: bool = not clip_changed and model.loop == loop and player.is_playing() and float(model.speed) * speed < 0.0
	if keep_cursor:
		model.erase("playback_event_origin")
	var starts_run: bool = not keep_cursor and (clip_changed or model.loop != loop or restart or (speed < 0.0 and not player.is_playing()))
	if starts_run:
		# A restart explicitly accepted by the ordinary player creates a new
		# run. Changing only the rate keeps the current cursor in both owners.
		model.base_run_flags = (0 if loop else 1) | (2 if immediate else 0) | (64 if restart and not resume else 0)
		model.base_run_start = time
		if not resume:
			model.play_serial = int(model.get("play_serial", 0)) + 1
		# Ordinary Gob::PlayAnimation changes admit the incoming clip's authored
		# transition even when the caller did not request a restart.
		var transition := 0.0
		if not immediate and (restart or (blend_clip_change and clip_changed and not str(model.clip).is_empty())):
			transition = maxf(0.0, float(model.get("transitions", {}).get(name, 0.0)))
		model.erase("playback_event_origin")
		var reverse_from_end := not resume and speed < 0.0 and time == 0.0
		var clip := player.get_animation(key)
		var start := clip.length if reverse_from_end else time
		if resume:
			start = clampf(time, 0.0, clip.length)
		var from_end := reverse_from_end or (resume and speed < 0.0 and start == clip.length)
		player.play(key, transition, 1.0, from_end)
		if loop and from_end:
			# Sample the authored final pose before resuming loop evaluation.
			clip.loop_mode = Animation.LOOP_NONE
			player.seek(start, true)
			clip.loop_mode = Animation.LOOP_LINEAR
		else:
			player.seek(start, true)
		model.last_time = start
		if reverse_from_end:
			# Godot clamps the pose seek. Stock starts just past the final key.
			model.playback_event_origin = start + 0.00001
		elif resume and time != start:
			# A stock run can start just outside the first or last authored key.
			model.playback_event_origin = time
	model.clip = name
	model.loop = loop
	model.speed = speed
	model.dormant_finished=false
	# _play is also called directly by effects, icons and chunk models. Wake a
	# dormant owner after a new playback request, without rescanning on every
	# ordinary active playback or during staged construction.
	if idle_suspended and not entities.is_empty():_refresh_processing()

func set_animation(id: int, animation: int, speed: float = 1.0) -> void:
	set_playback(id, animation, speed)

static func _trace_rig_read(id: int, caller: String, site: String) -> void:
	Trace.event("animation.rig_read", id, -1, -1, -1, caller, site, "read")

func clip_name(id: int, animation: int, side: int = -1) -> String:
	if not entities.has(id):
		return ""
	var entry: Dictionary = entities[id]
	return _remapped_animation_name(entry, _base_animation_name(entry, animation, side))

# The caller just read the current entry. Resolve its maps and replacements
# afresh before any playback callback. Derived rigs retain virtual clip_name.
func _entry_clip_name(id: int, entry: Dictionary, animation: int, side: int) -> String:
	if not _direct_clip_names: return clip_name(id, animation, side)
	return _remapped_animation_name(entry, _base_animation_name(entry, animation, side))

# Reuse the common numeric keys, never the mapping or its result.
const COMMON_KEYS := ["0", "1", "2", "3", "4"]
static func _base_animation_name(entry: Dictionary, animation: int, side: int) -> String:
	var chosen := int(entry.side) if side < 0 else side
	var side_key: String = COMMON_KEYS[chosen] if chosen >= 0 and chosen < COMMON_KEYS.size() else str(chosen)
	var key: String = COMMON_KEYS[animation] if animation >= 0 and animation < COMMON_KEYS.size() else str(animation)
	return str(entry.side_maps.get(side_key, entry.clip_map).get(key, ""))

func has_animation_stop_replacement(id: int, animation: int, side: int) -> bool:
	if not entities.has(id):
		return false
	var entry: Dictionary = entities[id]
	var name := _base_animation_name(entry, animation, side)
	var replacements: Variant = entry.get("animation_replacements")
	return replacements is Dictionary and replacements.has(name) and replacements[name] in ["", "null"]

static func _remapped_animation_name(entry: Dictionary, name: String) -> String:
	var replacements: Variant = entry.get("animation_replacements")
	return replacements.get(name, name) if replacements is Dictionary else name

static func _body_playback_speed(entry: Dictionary, model: Dictionary, animation: int, speed: float) -> float:
	if animation in REVERSE_BODY_ANIMATIONS and entry.get("creature_playback", false):
		const EMPTY_PART := {}
		if model.get("part_source", EMPTY_PART).get("body_playback_rate", model.get("event_source", false)):
			return -absf(speed)
	return speed

static func _playback_scope(model: Dictionary) -> int:
	const EMPTY := {}
	return int(model.get("part_source", EMPTY).get("moving_melee_scope", -1))

static func _follows_playback(model: Dictionary) -> bool:
	if model.has("alloy_piece"): return model.part_source.get("follow", true)
	return model.get("follow", false)

func _auxiliary_clip(model: Dictionary, name: String) -> String:
	if model.has("alloy_piece"):
		if _alloy_animation(model.alloy_piece, name, "model_rigs.gd:_auxiliary_clip")[1] >= 0.0: return name
		return "default" if _alloy_animation(model.alloy_piece, "default", "model_rigs.gd:_auxiliary_clip")[1] >= 0.0 else ""
	if model.names.has(name) or not _deferred_clip(model, name).is_empty():
		return name
	# Robe and cloak (0x14099fadf/0x14099fb64) and tail and wing
	# (0x14099a3b4/0x14099a409) retry only the affected Gob.
	if model.names.has("default") or not _deferred_clip(model, "default").is_empty():
		return "default"
	return ""

func _play_garments(id: int, entry: Dictionary, animated: Array, pieces: PlaybackParts, animation: int, name: String,
		speed: float, loop: bool, start_time: float, restart: bool, immediate: bool) -> void:
	if animation in SKIP_GARMENT_ANIMATIONS:
		return
	# Parts sends the robe (18), then the worn cloak (243), before Wield
	# and the primary body. Their skip list and signed body rate are specific to garments.
	for scope in [18, 243]:
		for index in pieces.by_scope[scope] if pieces != null else animated:
			if index == 0: continue
			var model: Dictionary = entry.models[index]
			if pieces == null and (not _follows_playback(model) or _playback_scope(model) != scope): continue
			var chosen := _auxiliary_clip(model, name)
			if chosen.is_empty(): continue
			var rate := _body_playback_speed(entry, model, animation, speed)
			if rate == 0.0: rate = 1.0
			if not _play_stock_body(id, index, animation, chosen, rate, loop, start_time, immediate):
				_play(model, chosen, loop, rate, start_time, restart, true, immediate)
			if not is_same(entities.get(id), entry) or (pieces != null and pieces != _bound_parts): return
			if model.has("stock_body_owner"):
				# Only the authoritative body forwards replacement cues.
				model.stock_body_owner.replacement_weapon_completions.clear()

# plpause1 only authors the right arm and cloak. Keep the full body pause
# underneath it and release just this run when the next base takes over.
func _sync_pole_idle(entry: Dictionary, model: Dictionary, owner: CreatureBodyPlayback, animation: int, immediate: bool) -> void:
	var bound := _actor_events_bound and model.has("alloy_piece")
	var clip: String = model.clip if bound else owner.clip
	var loop: bool = model.loop if bound else owner.loop
	var desired := ""
	const EMPTY_CONTEXT := {}
	if animation == 0 and loop and clip == "pause1" and (int(entry.get("context", EMPTY_CONTEXT).get("fieldDD", 0)) & 0xff) in POLE_MODES:
		var name := _remapped_animation_name(entry, "plpause1")
		if name not in ["", "null", "current", clip] and (model.has("play_animation") or model.names.has(name) or not _deferred_clip(model, name).is_empty()):
			desired = name
	var previous: String = model.get("pole_idle", "")
	if not previous.is_empty() and previous != desired:
		if previous != clip:
			if bound: model.play_animation.call(previous, 1.0, 128, 0.0)
			else: owner.end_named_run(previous)
		model.erase("pole_idle")
	if desired.is_empty(): return
	var flags := 8 | (2 if immediate else 0)
	if bound:
		if model.play_animation.call(desired, model.speed, flags, _alloy_animation(model.alloy_piece, clip, "model_rigs.gd:_sync_pole_idle")[0]):
			model.pole_idle = desired
	elif owner.play(desired, owner.speed, flags, owner.time): model.pole_idle = desired

func _play_stock_body(id: int, model_index: int, animation: int, name: String, rate: float, loop: bool, start_time: float, immediate: bool) -> bool:
	var entry: Dictionary = entities[id]
	var model: Dictionary = entry.models[model_index]
	if _actor_events_bound and id == _alloy_object:
		if model.play_animation.call(name, rate, (0 if loop else 1) | (2 if immediate else 0), start_time) \
				and (animation == 0 or model.has("pole_idle")) and _cue_actor_is_live(id, entry):
			_sync_pole_idle(entry, model, null, animation, immediate)
		return true
	if model.has("play_animation") and not model.has("stock_body_owner"): return false
	if model.has("stock_body_rejected") or model.has("native_owner") or not model.has("asset_source"):
		return false
	var player: AnimationPlayer = model.player
	var owner: CreatureBodyPlayback = model.get("stock_body_owner")
	var adopting := owner == null
	if adopting:
		# The player can own a mesh or material clip between two ordinary
		# body runs. Repeated requests keep its current cursor and serial.
		if model.has("stock_player_clips") and model.stock_player_clips.has(name):
			return false
		owner = CreatureBodyPlayback.new()
		if not owner.bind(model.asset_source, model.part_source.parts, entry.nodes, entry.parents, entry.manual_poses, model.get("event_source", false)):
			model.stock_body_rejected = owner.failure
			owner.close()
			return false
	var same_run := owner.active and owner.clip == name
	var flags := (0 if loop else 1) | (2 if immediate else 0)
	var start := start_time
	if adopting and player.is_playing() and model.clip == name:
		# An already published pose and its clock remain authoritative on admission.
		same_run = true
		start = player.current_animation_position
		flags |= 2
	if not owner.play(name, rate, flags, start):
		# A missing optional CX clip leaves its owner and previous run intact.
		if model.has("play_animation"): return true
		# Gob::PlayAnimation searches the selected name on every request.
		# The prepared clip can be unsupported even on a valid rig. Keep
		# structural, binding and interrupted playback failures model-wide.
		if owner.rejected_prepared_clip(name):
			if not model.has("stock_player_clips"):
				model.stock_player_clips = {}
			model.stock_player_clips[name] = owner.failure
		else:
			model.stock_body_rejected = owner.failure
		if not adopting:
			model.erase("stock_body_owner")
			model.erase("pole_idle")
			model.erase("stock_cue_window")
			model.erase("stock_cue_serial")
			# The following compatibility request keeps the physical pose and
			# deliberately selects the requested clip in the ordinary player.
			model.clip = ""
		owner.close()
		return false
	if not is_same(entities.get(id), entry):
		return true
	if adopting:
		model.stock_body_owner = owner
		model.erase("playback_event_origin")
		model.erase("stock_cue_window")
		model.erase("stock_cue_serial")
		owner.set_cue_sink(_deliver_stock_body_cue.bind(id, model_index, owner.get_instance_id()))
		player.stop(true)
	_sync_pole_idle(entry, model, owner, animation, immediate)
	model.clip = owner.clip
	model.speed = rate
	model.loop = loop
	model.base_run_flags = flags
	model.base_run_start = start
	model.last_time = owner.time
	model.dormant_finished = false
	if not same_run:
		model.play_serial = int(model.get("play_serial", 0)) + 1
	owner.lifecycle_events.clear()
	if idle_suspended: _refresh_processing()
	return true

func _recover_stock_body(model: Dictionary, owner: CreatureBodyPlayback) -> bool:
	model.stock_body_rejected = owner.failure
	model.erase("stock_body_owner")
	owner.close()
	var player: AnimationPlayer = model.player
	if owner.interrupted and is_instance_valid(player):
		# The failed native interval did not publish its cues. Resume at the
		# last committed phase so the player can consume this update once.
		_play(model, owner.clip, owner.loop, owner.speed, owner.time, true, false, true, true)
		if player.is_playing():
			return true
	model.dormant_finished = true
	return false

func _close_playback(model: Dictionary) -> void:
	if model.has("native_owner"): model.native_owner.close()
	if model.has("stock_body_owner"): model.stock_body_owner.close()

func has_current_playback(id: int, animation: int, speed: float, loop: bool, side: int, zero_base: bool = false) -> bool:
	# Only CX knows which run can be reused after a source or rate change.
	if _alloy_generation >= 0 and _alloy_object == id: return false
	if not is_finite(speed) or speed <= 0.0:
		return false
	const EMPTY_ENTRY := {}
	var entry: Dictionary = entities.get(id, EMPTY_ENTRY)
	if is_same(entry, EMPTY_ENTRY): return false
	if (side >= 0 and int(entry.side) != side) or int(entry.get("animation", -1)) != animation:
		return false
	var name := _base_animation_name(entry, animation, side)
	if entry.has("animation_replacements"): name = _remapped_animation_name(entry, name)
	if name.is_empty() or name == "null":
		var primary: Dictionary = entry.models[0]
		return has_animation_stop_replacement(id, animation, side) and primary.get("dormant_finished", false) and primary.clip == ""
	if idle_suspended or not is_processing():
		return false
	var found := false
	# Only a reverse animation needs each follower's body-rate flag. Its
	# magnitude is unchanged, so round once at the AnimationPlayer precision.
	var reverse := animation >= 3 and animation in REVERSE_BODY_ANIMATIONS
	var player_speed := 1.0 if speed == 1.0 else Color(speed, 0.0, 0.0, 0.0).r
	var parts: bool = stock_creature_pose and entry.get("creature_playback", false)
	var models: Array = entry.models
	var animated: Array = entry.animated_models if entry.has("animated_models") else range(models.size())
	for model_index in animated:
		var model: Dictionary = models[int(model_index)]
		if not model.get("follow", false):
			continue
		var chosen := name
		if parts and model_index != 0:
			var scope := _playback_scope(model)
			if scope == 18 or scope == 243:
				if animation in SKIP_GARMENT_ANIMATIONS: continue
				chosen = _auxiliary_clip(model, name)
				if chosen.is_empty(): continue
			elif (scope == 253 or scope == 252) and not model.names.has(name):
				# Check both live libraries every time. A new deferred or indexed
				# clip must displace a fallback even on an unchanged base request.
				if not _deferred_clip(model, name).is_empty(): return false
				if not model.names.has("default"):
					if not _deferred_clip(model, "default").is_empty(): return false
					if not model.names.is_empty() and model.get("missing_tw_clip", "") != name:
						return false
					continue
				chosen = "default"
		var rate := _body_playback_speed(entry, model, animation, speed) if reverse else speed
		if zero_base and reverse and parts and model_index != 0 and _playback_scope(model) in [18, 243]:
			rate = 1.0
		if model.has("native_owner") or model.clip != chosen or model.loop != loop or model.speed != rate or model.get("dormant_finished", false):
			return false
		if model.has("stock_body_owner"):
			if not model.stock_body_owner.base_active: return false
			found = true
			continue
		var required_speed := -player_speed if rate < 0.0 else player_speed
		var player: AnimationPlayer = model.player
		# A currently playing, materialized clip also proves the clip-length
		# validation. Godot clamps authored Animation lengths above zero.
		if not is_instance_valid(player) or not player.is_playing() or player.current_animation != model.names.get(chosen, "") or player.speed_scale != required_speed:
			return false
		found = true
	return found

func _stop_model_playback(model: Dictionary) -> void:
	if _actor_events_bound and model.has("alloy_piece"):
		model.play_animation.call("", 1.0, 0, 0.0)
		model.erase("pole_idle")
		return
	if model.has("stock_body_owner"):
		model.stock_body_owner.cancel()
		model.erase("pole_idle")
	elif model.has("native_owner"):
		model.native_owner.play(null, 1.0, 0, 0.0)
		model.native_owner.events.clear()
	else:
		var player: AnimationPlayer = model.player
		if is_instance_valid(player):
			player.stop(true)
		if model.has("play_animation"): model.play_animation.call("", 1.0, 0, 0.0)
	if not str(model.clip).is_empty():
		model.play_serial = int(model.get("play_serial", 0)) + 1
	model.clip = ""
	model.last_time = 0.0
	model.dormant_finished = true

static func _attack_overlay_models(entry: Dictionary) -> Array[int]:
	var models: Array = entry.models
	var members: Array[int] = []
	for scope in [18, 243]:
		for index in range(1, models.size()):
			if int(models[index].get("part_source", {}).get("moving_melee_scope", -1)) == scope:
				members.append(index)
	members.append(0)
	return members

func begin_look(id: int, actor: Node3D, index: int, target: Node3D, aim: Node3D, arcs: Vector2, radius: float) -> bool:
	if not entities.has(id) or entities[id].models.is_empty():
		return false
	# The caller checks both disclosed owners before begin_alloy_look.
	# Only an unbound body needs to create the gameplay look run here.
	if alloy_actor_bound(id): return _cue_actor_is_live(id, entities[id])
	var model: Dictionary = entities[id].models[0]
	var body: CreatureBodyPlayback = model.get("stock_body_owner")
	if body == null or not body.begin_look(index, actor, node_at(id, index), target, aim, arcs, radius):
		return false
	model.dormant_finished = false
	if idle_suspended and not _pose_advancement_suspended:
		_refresh_processing()
	return true

func begin_alloy_look(id: int, target: int, target_part: String, own_part: String, arcs: Vector2, radius: float) -> void:
	if _alloy_generation < 0 or id != _alloy_object or not alloy_error.is_empty(): return
	alloy_error = ClassDB.class_call_static(&"NwnAlloy", &"begin_look_at", _alloy_generation, id, target,
		target_part, own_part, arcs.x, arcs.y, radius)

func end_look(id: int) -> void:
	if _alloy_generation >= 0 and id == _alloy_object and alloy_error.is_empty():
		alloy_error = ClassDB.class_call_static(&"NwnAlloy", &"end_look_at", _alloy_generation, id)
	if not entities.has(id) or entities[id].models.is_empty():
		return
	var body: CreatureBodyPlayback = entities[id].models[0].get("stock_body_owner")
	if body != null:
		body.end_look()

func clear_attack_overlays(id: int) -> void:
	var entry: Dictionary = entities.get(id, {})
	var bound := alloy_actor_bound(id)
	if (not bound and not stock_creature_pose) or not entry.get("creature_playback", false):
		return
	var primary: CreatureBodyPlayback = entry.models[0].get("stock_body_owner")
	if not bound and (primary == null or not primary.active):
		return
	# The stock overlay query requires a positive primary Gob phase. The
	# Parts wrapper removes the same named run from its members first.
	for original in ["xbowr", "plpause1"]:
		var name := _remapped_animation_name(entry, original)
		var phase := _alloy_animation(0, name, "model_rigs.gd:clear_attack_overlays")[0] if _alloy_generation >= 0 and id == _alloy_object else primary.retained_clip_time(name)
		if phase <= 0.0:
			continue
		for index in _attack_overlay_models(entry):
			if not entities.has(id) or not is_same(entities[id], entry):
				return
			var model: Dictionary = entry.models[index]
			if bound:
				if model.play_animation.call(name, 1.0, 128, 0.0) and model.get("pole_idle") == name:
					model.erase("pole_idle")
				continue
			var owner: CreatureBodyPlayback = model.get("stock_body_owner")
			if owner == null or not owner.end_named_run(name):
				continue
			if model.get("pole_idle") == name:
				model.erase("pole_idle")
			var serial := int(model.get("play_serial", 0))
			if owner.base_active and model.clip != owner.clip:
				model.clip = owner.clip
				model.last_time = owner.time
				model.speed = owner.speed
				model.loop = owner.loop
				model.base_run_flags = 0 if owner.loop else 1
				model.base_run_start = owner.time
			model.dormant_finished = not owner.active
			var cue: String = owner.lifecycle_events.back()
			owner.lifecycle_events.clear()
			# A server alias can resolve to attack01/02. Its synchronous
			# completion is forwarded below, so do not queue it again.
			if not owner.replacement_weapon_completions.is_empty() and owner.replacement_weapon_completions.back() == cue:
				owner.replacement_weapon_completions.pop_back()
			model_event.emit(id, index, cue, serial)
			if model.get("event_source", false) and entities.has(id) and is_same(entities[id], entry):
				animation_event.emit(id, cue, serial)

func request_moving_melee(id: int, name: String) -> bool:
	var entry: Dictionary = entities.get(id, {})
	var bound := alloy_actor_bound(id)
	if (not bound and not stock_creature_pose) or not entry.get("creature_playback", false):
		return false
	var primary: CreatureBodyPlayback = entry.models[0].get("stock_body_owner")
	if not bound and (primary == null or primary.failed):
		return false
	if name.is_empty():
		return true
	name = _remapped_animation_name(entry, name)
	if name.is_empty():
		# Parts FE skips its members on empty but the primary Gob clears.
		_stop_model_playback(entry.models[0])
		_refresh_processing()
		return true
	if name == "null":
		# A nonempty literal reaches the members, then each Gob clears.
		for index in _attack_overlay_models(entry):
			_stop_model_playback(entry.models[index])
		_refresh_processing()
		return true
	# Parts sends the primary Gob's active phase to the robe and cloak first.
	# The inherited body request retains its existing run or starts at zero.
	var start := maxf(0.0, _alloy_animation(0, name, "model_rigs.gd:request_moving_melee")[0]) if _alloy_generation >= 0 and id == _alloy_object else primary.retained_clip_time(name)
	var admitted := false
	for index in _attack_overlay_models(entry):
		var model: Dictionary = entry.models[index]
		var member: CreatureBodyPlayback = model.get("stock_body_owner")
		if bound or (member == null and model.has("play_animation")):
			if model.play_animation.call(name, 1.0, 9, 0.0 if index == 0 else start): admitted = true
		elif member != null and member.play_overlay(name, 1.0, 0.0 if index == 0 else start):
			# Flags 9 can create the only live run on a stopped Gob.
			model.dormant_finished = false
			admitted = true
	if admitted and idle_suspended:
		_refresh_processing()
	return true

# The prepared player owns the initial pose until the first base request.
# Resume its existing run so stock playback adopts that cursor and the next
# authored event window starts there. Never restart a run on the old actor.
func resume_equipment_gait(id: int, animation: int, clip: String, length: float, time: float) -> void:
	if _alloy_generation >= 0 or clip.is_empty() or clip != clip_name(id, animation) \
			or playback_state(id, 0).get("clip") != clip \
			or not is_finite(time) or time <= 0.0 or time > length or primary_clip_length(id, animation) != length: return
	var entry: Dictionary = entities[id]
	for model: Dictionary in entry.models:
		if not model.get("follow", false) or model.clip != clip or not model.loop \
				or model.has("stock_body_owner") or model.has("native_owner") \
				or not is_instance_valid(model.player) or not model.player.is_playing(): continue
		_play(model, clip, true, model.speed, time, true, false, true, true)
		if not is_same(entities.get(id), entry): return

func retained_animation_time(id: int, animation: int) -> float:
	var name := clip_name(id, animation)
	if name.is_empty(): return 0.0
	for index in entities[id].models.size():
		var model: Dictionary = entities[id].models[index]
		if not model.get("event_source", false): continue
		if _alloy_generation >= 0 and id == _alloy_object:
			return maxf(0.0, _alloy_animation(index, name, "model_rigs.gd:retained_animation_time")[0])
		if model.has("stock_body_owner"):
			return model.stock_body_owner.retained_clip_time(name)
		if model.clip == name and is_instance_valid(model.player) and model.player.is_playing():
			return model.player.current_animation_position
		break
	return 0.0

func _report_missing_clip(id: int, animation: int, name: String) -> void:
	var missing := "%s/%s/%s" % [id, animation, name]
	if not stats.missing_requested_clips.has(missing):
		stats.missing_requested_clips.append(missing)

func _play_tail_and_wing(id: int, entry: Dictionary, animated: Array, pieces: PlaybackParts, animation: int, name: String,
		speed: float, loop: bool, start_time: float, restart: bool, immediate: bool) -> void:
	# 0x14099a300 visits +1f0 (FD), then +1f8 (FC), then the primary.
	# Each attachment keeps the incoming rate, even on a reversed gait.
	var rate := 1.0 if speed == 0.0 else speed
	for scope in [253, 252]:
		for index in pieces.by_scope[scope] if pieces != null else animated:
			if index == 0: continue
			var model: Dictionary = entry.models[index]
			if pieces == null and (not _follows_playback(model) or _playback_scope(model) != scope): continue
			var chosen := _auxiliary_clip(model, name)
			if chosen.is_empty():
				# Both lookups failed. Leave this player's prior run untouched.
				if not model.names.is_empty():
					_report_missing_clip(id, animation, name)
					model.missing_tw_clip = name
				continue
			model.erase("missing_tw_clip")
			_play(model, chosen, loop, rate, start_time, restart, true, immediate)
			if not is_same(entities.get(id), entry) or (pieces != null and pieces != _bound_parts): return

func set_playback(id: int, animation: int, speed: float = 1.0, loop_override: Variant = null, restart: bool = false, side: int = -1, start_time: float = 0.0, immediate: bool = false) -> void:
	_dispatch_playback(id, animation, speed, loop_override, restart, side, start_time, immediate, speed)

# Parts (0x14099F9A4-C5) reverses before zero substitution. Wield
# (0x14099CC7E) substitutes first, before the primary reverses at 0x140966CD5.
func set_reverse_zero_base(id: int, animation: int, loop: bool, side: int, start_time: float, immediate: bool) -> void:
	_dispatch_playback(id, animation, 1.0, loop, false, side, start_time, immediate, 0.0)

func _dispatch_playback(id: int, animation: int, speed: float, loop_override: Variant, restart: bool, side: int, start_time: float, immediate: bool, garment_speed: float) -> void:
	if Trace.active: _trace_rig_read(id, "dispatch", "model_rigs.gd:_dispatch_playback")
	var found: Variant = entities.get(id)
	if found == null:
		return
	var entry: Dictionary = found
	if side >= 0:
		entry.side = side
	var name := _entry_clip_name(id, entry, animation, -1)
	if name.is_empty() or name == "null":
		if has_animation_stop_replacement(id, animation, side):
			# Ordinary Parts playback clears robe and cloak before the body.
			for index in _attack_overlay_models(entry):
				_stop_model_playback(entry.models[index])
			entry.animation = animation
			_refresh_processing()
		return
	var loop: bool = entry.loop_map.get(str(animation), animation not in [5, 6, 7, 8, 9]) if loop_override == null else bool(loop_override)
	var bound := _alloy_generation >= 0 and id == _alloy_object
	var pieces := _bound_parts if bound else null
	# The attachment lists are fixed for this binding. Only skip walking
	# empty lists. Resolve the clip and rate live and send every request,
	# including repeats that can synchronously reenter through CX Start.
	if pieces != null and pieces.primary_only and not restart and entry.get("animation") == animation \
			and _actor_events_bound and entry.get("creature_playback", false):
		var primary: Dictionary = entry.models[0]
		if primary.part_source.get("body_playback_rate", false):
			var body_rate := _body_playback_speed(entry, primary, animation, speed)
			_play_stock_body(id, 0, animation, name, body_rate, loop, start_time, immediate)
			if is_same(entities.get(id), entry) and pieces == _bound_parts:
				entry.animation = animation
			return
	var animated: Array
	if pieces != null:
		animated = pieces.body
	elif not bound and entry.has("animated_models"):
		animated = entry.animated_models
	else:
		animated = range(entry.models.size())
	# CX handles creature requests independently of the optional pose storage.
	var parts: bool = (alloy_actor_bound(id) or stock_creature_pose) and entry.get("creature_playback", false)
	var followers: bool = parts and (animated.size() > 1 or (animated.size() == 1 and animated[0] != 0))
	if (pieces.garments if pieces != null else followers):
		_play_garments(id, entry, animated, pieces, animation, name, garment_speed, loop, start_time, restart, immediate)
		if not is_same(entities.get(id), entry) or (pieces != null and pieces != _bound_parts): return
	# Stock Wield requests the selected clip on the separate item Gobs
	# before the body. An absent item clip leaves its current run alone.
	var items: Array = pieces.wield if pieces != null else (animated if bound else entry.get("compound_item_models", []))
	for model_index in items:
		if bound and pieces == null and not entry.models[model_index].part_source.get("compound_item_playback", false): continue
		_play(entry.models[model_index], name, loop, speed, start_time, restart, true, immediate)
		if pieces != null and pieces != _bound_parts: return
	if (pieces.tail_or_wing if pieces != null else followers):
		_play_tail_and_wing(id, entry, animated, pieces, animation, name, speed, loop, start_time, restart, immediate)
		if not is_same(entities.get(id), entry) or (pieces != null and pieces != _bound_parts): return
	var replacement_completions: Variant = null
	var replaced_serial := 0
	for model_index in animated:
		var model: Dictionary=entry.models[int(model_index)]
		if pieces == null:
			if not _follows_playback(model): continue
			if parts and model_index != 0 and _playback_scope(model) in [18, 243, 253, 252]: continue
		if not bound and not model.names.has(name) and _deferred_clip(model, name).is_empty():
			if not model.names.is_empty():
				_report_missing_clip(id, animation, name)
			# A missing clip on a follower leaves that Gob's current run intact.
			continue
		var rate := _body_playback_speed(entry, model, animation, speed)
		if parts:
			# The independent Wield and wing/tail players keep their own owners.
			const EMPTY := {}
			if model.get("part_source", EMPTY).get("body_playback_rate", model.get("event_source", false)):
				# Only the unbound playback owner queues replacement completions.
				# A withdrawal during playback changes _bound_parts and exits below.
				var previous_serial := 0
				if pieces == null:
					if Trace.active: Trace.event("animation.replacement_serial", id, -1, -1, -1, str(model_index), "model_rigs.gd:_dispatch_playback", "read")
					previous_serial = int(model.get("play_serial", 0))
				if _play_stock_body(id, int(model_index), animation, name, rate, loop, start_time, immediate):
					if not is_same(entities.get(id), entry) or (pieces != null and pieces != _bound_parts):
						return
					if _actor_events_bound and id == _alloy_object: continue
					var owner: CreatureBodyPlayback = model.stock_body_owner
					if not owner.replacement_weapon_completions.is_empty():
						replacement_completions = owner.replacement_weapon_completions
						owner.replacement_weapon_completions = []
						replaced_serial = previous_serial
					continue
		_play(model, name, loop, rate, start_time, restart, true, immediate)
	entry.animation = animation
	if replacement_completions != null:
		for cue: String in replacement_completions:
			animation_event.emit(id, cue, replaced_serial)

# The two raw results have different meanings. An idle clip still has a
# length. A live run can retain its source after an add-in is removed.
func _alloy_animation(index: int, name: String, site: String = "model_rigs.gd:_alloy_animation") -> Vector2:
	const MISSING := Vector2(-1.0, -1.0)
	if not alloy_error.is_empty(): return MISSING
	var trace := Trace.begin("animation.times", _alloy_object, -1, -1, -1, "%d:%s" % [index, name],
		site) if Trace.active else 0
	var times: Variant = ClassDB.class_call_static(&"NwnAlloy", &"animation_times", _alloy_generation,
		_alloy_object, index, name)
	if trace: Trace.end(trace, "read" if times is Vector2 else "failed")
	if times is Vector2: return times
	alloy_error = times if times is String and not times.is_empty() else "Missing CX animation time and length"
	if _alloy_failure.is_valid(): _alloy_failure.call(alloy_error)
	return MISSING

func clip_length(id: int, animation: int, side: int = -1) -> float:
	if Trace.active: _trace_rig_read(id, "length", "model_rigs.gd:clip_length")
	var found: Variant = entities.get(id)
	if found == null:
		return 0.0
	var entry: Dictionary = found
	var name := _entry_clip_name(id, entry, animation, side)
	for index in entry.models.size():
		var length := _model_clip_length(id, index, entry.models[index], name)
		if length > 0.0:
			return length
	return 0.0

func primary_clip_length(id: int, animation: int) -> float:
	const EMPTY_ENTRY := {}
	const NO_MODELS := []
	if Trace.active: _trace_rig_read(id, "primary", "model_rigs.gd:primary_clip_length")
	var entry: Dictionary = entities.get(id, EMPTY_ENTRY)
	var models: Array = entry.get("models", NO_MODELS)
	if models.is_empty():
		return 0.0
	# Stock gait lengths come from the primary Gob, even with animated equipment.
	return _model_clip_length(id, 0, models[0], _entry_clip_name(id, entry, animation, -1), "model_rigs.gd:primary_clip_length")

func _model_clip_length(id: int, index: int, model: Dictionary, name: String,
		site := "model_rigs.gd:_model_clip_length") -> float:
	if not _follows_playback(model):
		return 0.0
	if _alloy_generation >= 0 and _alloy_object == id:
		return maxf(0.0, _alloy_animation(index, name, site)[1])
	var deferred_clip := _deferred_clip(model, name)
	if not deferred_clip.is_empty():
		return maxf(0.001, float(deferred_clip.length))
	if model.names.has(name):
		return model.player.get_animation(model.names[name]).length
	return 0.0

func _process(delta: float) -> void:
	if not FrameProfile.enabled:
		_profile_process(delta)
		return
	var began:=FrameProfile.begin()
	_profile_process(delta)
	FrameProfile.finish("callback_rigs",began)
func _profile_process(delta: float) -> void:
	_update(delta)

func _exit_tree() -> void:
	if _alloy_generation >= 0: unbind_alloy_models(_alloy_generation, _alloy_object)
	cancel_configure()
	_event_batches.clear()
	var began:=FrameProfile.begin()
	for entry in entities.values():
		for model in entry.models:
			_close_playback(model)
	FrameProfile.finish("rig_exit_close_ms",began)

static func model_events(events: Array, from: float, to: float, flags: int = 0) -> Array:
	from = Color(from,0,0,0).r if scalar_values else PackedFloat32Array([from])[0]
	to = Color(to,0,0,0).r if scalar_values else PackedFloat32Array([to])[0]
	var result: Array = []
	if flags & 2:
		from = -1e9
		to = 1e9
		flags &= ~2
	if flags & 1:
		if to > from:
			result.append_array(model_events(events, from, -1e9, flags))
			from = 1e9
		for i in range(events.size() - 1, -1, -1):
			var time: float = Color(float(events[i].time),0,0,0).r if scalar_values else PackedFloat32Array([float(events[i].time)])[0]
			if time >= to and from > time:
				result.append(str(events[i].name))
	else:
		if from > to:
			result.append_array(model_events(events, from, 1e9, flags))
			from = -1e9
		for event in events:
			var time: float = Color(float(event.time),0,0,0).r if scalar_values else PackedFloat32Array([float(event.time)])[0]
			if to >= time and time > from:
				result.append(str(event.name))
	return result

func _cue_actor_is_live(id: int, entry: Dictionary) -> bool:
	# A signal can replace this ID. Re-read it at each callback boundary.
	return is_same(entities.get(id), entry) and _cue_root_live(entry)

func _cue_root_live(entry: Dictionary) -> bool:
	if is_queued_for_deletion(): return false
	if not entry.has("root"):
		return true
	var root: Variant = entry.root
	return is_instance_valid(root) and not root.is_queued_for_deletion()

func _deliver_stock_body_cue(cue: Variant, id: int, model_index: int, owner_id: int) -> bool:
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_actor_is_live(id, entry):
		return false
	var model: Dictionary = entry.models[model_index]
	var owner: CreatureBodyPlayback = model.get("stock_body_owner")
	if owner == null or owner.get_instance_id() != owner_id:
		return false
	var serial := int(model.get("play_serial", 0))
	model.last_time = owner.time
	var weapon_completion := cue is Dictionary
	var name := str(cue.weapon_completion if weapon_completion else cue)
	if not weapon_completion:
		if model.get("stock_cue_window", -1) != owner.authored_window:
			model.stock_cue_window = owner.authored_window
			model.stock_cue_serial = serial
		else:
			# Later keys of the selected interval still belong to the old run
			# when an earlier Hit has already requested another pose.
			serial = int(model.stock_cue_serial)
		model_event.emit(id, model_index, name, serial)
		if not _cue_actor_is_live(id, entry) or not is_same(model.get("stock_body_owner"), owner):
			return false
	if model.get("event_source", false):
		animation_event.emit(id, name, serial)
	return _cue_actor_is_live(id, entry) and is_same(model.get("stock_body_owner"), owner)

func _deliver_buffered_cues(id: int, entry: Dictionary, batch: Array) -> void:
	for index in range(0, batch.size(), 4):
		if not _cue_actor_is_live(id, entry):
			return
		var model: Dictionary = batch[index + 2]
		var serial := int(batch[index + 1])
		if int(model.get("play_serial", -1)) != serial:
			continue
		var cue: Variant = batch[index]
		var weapon_completion := cue is Dictionary
		var name := str(cue.weapon_completion if weapon_completion else cue)
		if not weapon_completion:
			model_event.emit(id, int(batch[index + 3]), name, serial)
			if not _cue_actor_is_live(id, entry):
				return
		if model.get("event_source", false):
			animation_event.emit(id, name, serial)

# The rig callback also runs for non-character models. Split those
# populations only on detailed runs, without changing the parent total.
static func _record_rig_population(entry: Dictionary) -> void:
	var creature := bool(entry.get("creature_playback", false))
	var body := 0
	var native := 0
	var players := 0
	for model_index in entry.animated_models if entry.has("animated_models") else range(entry.models.size()):
		var model: Dictionary = entry.models[model_index]
		if model.has("native_owner"):
			native += 1
		elif model.has("stock_body_owner"):
			body += 1
		elif model.get("player") != null:
			players += 1
	var prefix := "count_character_rig_" if creature else "count_other_rig_"
	FrameProfile.count(prefix + "entries", 1)
	if body: FrameProfile.count(prefix + "bodies", body)
	if native: FrameProfile.count(prefix + "native_models", native)
	if players: FrameProfile.count(prefix + "players", players)

static func _finish_animation(entry: Dictionary, began: int) -> void:
	var elapsed := (Time.get_ticks_usec() - began) / 1000.0
	FrameProfile.record("actor_animation", elapsed)
	if CreatureBodyPlayback.body_profile_enabled:
		FrameProfile.record("character_rig_animation_ms" if entry.get("creature_playback", false)
			else "other_rig_animation_ms", elapsed)

func _update(delta: float) -> void:
	if _pose_advancement_suspended:
		return
	for id in entities.keys():
		if _actor_events_bound and id == _alloy_object: continue
		var entry: Variant = entities.get(id)
		if entry == null:
			continue
		if FrameProfile.enabled and CreatureBodyPlayback.body_profile_enabled:
			_record_rig_population(entry)
		var phase_began:=FrameProfile.begin() if FrameProfile.enabled else 0
		var emitted: Variant=null
		for model_index in entry.animated_models if entry.has("animated_models") else range(entry.models.size()):
			var model: Dictionary = entry.models[model_index]
			if model.has("native_owner"):
				var step_began := Time.get_ticks_usec() if phase_began > 0 else 0
				model.native_owner.advance(delta)
				if step_began > 0: FrameProfile.finish("actor_animation_native_ms", step_began)
				_native_clock(model)
				var native_events: Array=model.native_owner.events
				if not native_events.is_empty():
					for event in native_events:
						if emitted==null:emitted=_event_batch()
						emitted.append(event);emitted.append(int(model.get("play_serial",0)));emitted.append(model);emitted.append(model_index)
						event_batch_rows+=1
					native_events.clear()
				continue
			if model.has("stock_body_owner"):
				var owner: CreatureBodyPlayback = model.stock_body_owner
				var step_began := Time.get_ticks_usec() if phase_began > 0 else 0
				owner.advance(delta)
				if step_began > 0: FrameProfile.finish("actor_animation_body_ms", step_began)
				if not owner.active and not _cue_actor_is_live(int(id), entry):
					break
				if not is_same(model.get("stock_body_owner"), owner):
					continue
				if not owner.failed:
					model.last_time = owner.time
					# The final sample still owns its run. Only the subsequent
					# removal and Done callback can retire it. Check all other
					# work before sleeping, including the periodic bounds hook.
					if not owner.active and not model.get("dormant_finished", false):
						model.dormant_finished = true
						if _tracks_bound_admission or not stock_gob_bounds_after_pose.is_valid():
							_refresh_processing()
					owner.lifecycle_events.clear()
					continue
				if not _recover_stock_body(model, owner):
					continue
			if model.player != null:
				var player: AnimationPlayer = model.player
				if not player.is_playing() or player.current_animation.is_empty():
					var stopped_began := Time.get_ticks_usec() if phase_began > 0 else 0
					player.advance(delta)
					if stopped_began > 0: FrameProfile.finish("actor_animation_player_ms", stopped_began)
					continue
				var before: float = player.current_animation_position
				if delta > 0.0 and model.has("playback_event_origin"):
					before = float(model.playback_event_origin)
					model.erase("playback_event_origin")
				var length: float = player.current_animation_length
				var serial := int(model.get("play_serial", 0))
				var player_began := Time.get_ticks_usec() if phase_began > 0 else 0
				player.advance(delta)
				if player_began > 0: FrameProfile.finish("actor_animation_player_ms", player_began)
				var after: float = player.current_animation_position if player.is_playing() and not player.current_animation.is_empty() else (length if model.speed >= 0 else 0.0)
				model.last_time = after
				# Read AFTER advance exactly as before: property callbacks can
				# replace clip/event metadata while the player advances.
				var source_events: Array=model.get("events",{}).get(model.clip,[])
				if source_events.is_empty():event_empty_models+=1
				else:
					event_interval_models+=1
					for event in model_events(source_events,before,after,1 if model.speed<0 else 0):
						if emitted==null:emitted=_event_batch()
						emitted.append(event);emitted.append(serial);emitted.append(model);emitted.append(model_index)
						event_batch_rows+=1
		if not _cue_actor_is_live(int(id), entry):
			if emitted != null: _release_event_batch(emitted)
			if phase_began > 0: _finish_animation(entry, phase_began)
			continue
		# Native Part60 gates the entire part's control while its children still
		# animate. Apply saved manual fields before events and attachments.
		for index in entry.manual_poses:
			var manual: Dictionary = entry.manual_poses[index]
			var node: Node3D=entry.nodes[index]
			# These setters always propagate Node3D dirtiness, even for an exact
			# repeat. Keep checking the live node so an animation or external edit
			# still receives the saved manual override in the same frame.
			if node.position!=manual.position:node.position=manual.position
			if node.quaternion!=manual.quaternion:node.quaternion=manual.quaternion
			if node.scale!=manual.scale:node.scale=manual.scale
		if emitted != null:
			_deliver_buffered_cues(int(id), entry, emitted)
			_release_event_batch(emitted)
			if not _cue_actor_is_live(int(id), entry):
				if phase_began > 0: _finish_animation(entry, phase_began)
				continue
		if stock_gob_bounds_after_pose.is_valid():
			var step_began := Time.get_ticks_usec() if phase_began > 0 else 0
			stock_gob_bounds_after_pose.call(int(id))
			if step_began > 0: FrameProfile.finish("actor_animation_bounds_ms", step_began)
		if phase_began>0: _finish_animation(entry, phase_began)
		if not entry.attachments.is_empty():
			phase_began=FrameProfile.begin() if FrameProfile.enabled else 0
			sync_attachments(int(id))
			if phase_began>0:FrameProfile.finish("actor_attachments",phase_began)
	stats.pose_frames += 1

func _vec(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

func diagnostic_sample(ids: Array = []) -> Dictionary:
	# Physical transforms and gameplay clocks only. CX owns the vertex buffers.
	var sample := {"nodes": {}, "clocks": {}}
	for id in entities:
		if not ids.is_empty() and not ids.has(id):
			continue
		var entry: Dictionary = entities[id]
		for index in entry.nodes.size():
			sample.nodes[str(id) + ":" + str(index)] = entry.nodes[index].transform
		for index in entry.models.size():
			var player: AnimationPlayer = entry.models[index].player
			if player != null and player.is_playing():
				sample.clocks[str(id) + ":" + str(index)] = {"clip": entry.models[index].clip, "time": player.current_animation_position}
	return sample

func compare_samples(before: Dictionary, after: Dictionary) -> Dictionary:
	var changed_nodes := 0
	var changed_clocks := 0
	for key in before.get("nodes", {}):
		if after.nodes.has(key) and not before.nodes[key].is_equal_approx(after.nodes[key]):
			changed_nodes += 1
	for key in before.get("clocks", {}):
		if after.clocks.has(key) and (before.clocks[key].clip != after.clocks[key].clip or absf(float(before.clocks[key].time) - float(after.clocks[key].time)) > 0.0001):
			changed_clocks += 1
	var active_clips: Array = []
	for key in after.clocks:
		active_clips.append({"model": key, "clip": after.clocks[key].clip, "time": after.clocks[key].time})
	var requested: Array = []
	for id in entities:
		requested.append({"id": id, "animation": entities[id].animation, "clip": entities[id].clip_map.get(str(entities[id].animation), "")})
	return {"changed_local_parts": changed_nodes, "advanced_model_clocks": changed_clocks, "pose_frames": stats.pose_frames, "active_clips": active_clips, "requested": requested, "missing_requested_clips": stats.missing_requested_clips}

func _quat(value: Array) -> Quaternion:
	return Quaternion(float(value[0]), float(value[1]), float(value[2]), float(value[3]))

func _fail(message: String) -> void:
	stats.failures.append(message)
	push_error(message)
