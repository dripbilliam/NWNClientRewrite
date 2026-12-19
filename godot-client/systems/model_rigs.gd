extends Node

const NativeAnimation = preload("res://systems/model_native_animation.gd")
const CreatureBodyPlayback := preload("res://systems/native_render/creature_body_playback.gd")
const FootPlacement := preload("res://systems/native_render/foot_placement.gd")
const REVERSE_BODY_ANIMATIONS := [3, 81, 83, 212, 238, 240, 256, 258]
# CNWCAnimBaseParts playback, 0x14099f8d0. These requests bypass both
# clothing Gobs before continuing into the body dispatcher.
const SKIP_GARMENT_ANIMATIONS := [0x1d, 0x1e, 0x22, 0x26, 0x27, 0x28, 0x29, 0x46, 0x47]
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const SkinPreparation=preload("res://systems/native_data/skin_preparation.gd")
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

# CX detected a touchdown in a clip with no authored footstep cue.
func alloy_footfall(generation: int, id: int, binding: int) -> bool:
	if not _actor_events_bound or generation != _alloy_generation or id != _alloy_object or binding != _binding_serial:
		return true
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_actor_is_live(id, entry): return true
	footfall.emit(id)
	return binding != _binding_serial or alloy_error.is_empty()

func fail_alloy_footfall(id: int, error: String) -> void:
	if not alloy_actor_bound(id) or not alloy_error.is_empty(): return
	alloy_error = error
	if _alloy_failure.is_valid(): _alloy_failure.call(error)

func alloy_animation_event(generation: int, id: int, binding: int, index: int, event_name: String) -> bool:
	if not _actor_events_bound or generation != _alloy_generation or id != _alloy_object or binding != _binding_serial:
		return true
	var entry: Variant = entities.get(id)
	if entry == null or not _cue_actor_is_live(id, entry): return true
	if index < 0 or index >= entry.models.size() or event_name.is_empty(): return false
	var model: Dictionary = entry.models[index]
	var serial := int(model.get("play_serial", 0))
	# The model callback gets the original Gob event, including lifecycle
	# notifications. Only the designated gameplay source owns combat/audio.
	model_event.emit(id, index, event_name, serial)
	if not _actor_events_bound or binding != _binding_serial or not _cue_actor_is_live(id, entry): return true
	if not model.get("event_source", false): return true
	var key := event_name.to_lower()
	if key in CreatureBodyPlayback.WEAPON_COMPLETIONS or not (key.begins_with("start") or key.begins_with("loop") or key.begins_with("done")):
		animation_event.emit(id, event_name, serial)
	return true

func _play_animation(clip: String, speed: float, flags: int, start: float, index: int, serial: int) -> bool:
	if serial != _binding_serial or _alloy_generation < 0 or not alloy_error.is_empty(): return false
	var result: String = ClassDB.class_call_static(&"NwnAlloy", &"request_animation",
		_alloy_generation, _alloy_object, index, clip, speed, flags, start)
	if serial != _binding_serial or _alloy_generation < 0 or not alloy_error.is_empty(): return false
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
	return alloy_error.is_empty()

# An explicit Gob request takes a model resref. Clip replacements and overlay
# flags do not select a model. Keep the extra source entirely in CX.
func load_add_in_animations(id: int, index: int, resref: String) -> String:
	if id != _alloy_object or _alloy_generation < 0: return "No bound Alloy animation owner for " + str(id)
	return ClassDB.class_call_static(&"NwnAlloy", &"load_add_in_animations", _alloy_generation, id, index, resref)

func remove_add_in_animations(id: int, index: int) -> String:
	if id != _alloy_object or _alloy_generation < 0: return "No bound Alloy animation owner for " + str(id)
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
		var play := _play_animation.bind(index, _binding_serial)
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
		error = ClassDB.class_call_static(&"NwnAlloy", &"unbind_actor_events", generation, id, _binding_serial)
		if error.is_empty() and resume_gameplay and entry != null and _cue_actor_is_live(id, entry):
			for index in entry.models.size():
				var runs: Variant = ClassDB.class_call_static(&"NwnAlloy", &"actor_runs", generation, id, index)
				if not runs is Array:
					error = "Read retiring actor playback: " + str(runs)
					break
				snapshots.append(runs)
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
# This table is separate from entities: a publisher retains its input entry,
# and putting the publisher inside that entry would create a reference cycle.
static func configured_native_skin_publisher() -> bool:
	return ClassDB.class_exists("NwnRigSkinPublisher") and OS.get_cmdline_user_args().has("--rig-skin-publisher=native")
var use_native_skin_publisher: bool=configured_native_skin_publisher()
var compact_skin_palette := not OS.get_cmdline_user_args().has("--rig-skin-palette=full")
static var compact_render_binds := not OS.get_cmdline_user_args().has("--rig-render-binds=full")
static var native_bind_remap := ClassDB.class_exists(&"NwnRigSkinPublisher") and ClassDB.class_has_method(&"NwnRigSkinPublisher", &"remap_skin_indices")
var use_combined_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-combined=off")
var use_identity_skin_setter: bool=OS.get_cmdline_user_args().has("--rig-script-skin-identity=on")
var use_skip_identity_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-sparse-skip=off")
var use_skip_unchanged_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-unchanged-skip=off")
var skin_unchanged_setter_skips: int=0
var native_skin_publishers: Dictionary={}
var native_skin_reentrant_fallbacks: int=0
# Optional single-owner profiling. Include publisher selection, the
# synchronous update and its return status. No clock reads by default.
var sample_skin_boundary := false
var last_skin_usec := -1
var idle_suspended: bool=true
var _pose_advancement_suspended := false
var _foot_placement: FootPlacement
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

func _init() -> void:
	set_process(false)

func _ready() -> void:
	_refresh_processing()

func set_foot_placement(placement: FootPlacement) -> void:
	if _foot_placement != null:
		_foot_placement.restore()
	_foot_placement = placement

func set_pose_advancement_suspended(value: bool) -> void:
	if _pose_advancement_suspended == value:
		return
	if value and _foot_placement != null:
		_foot_placement.restore()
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
	# still follow their parent normally. A completed one-shot with no skin,
	# attachment or manual pose work is likewise dormant until its next play.
	for entry in entities.values():
		if not entry.get("manual_poses",{}).is_empty() or not entry.get("attachments",[]).is_empty() or not entry.get("skins",[]).is_empty():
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

func _publish_skin_native(id: int,entry: Dictionary) -> Variant:
	if not use_native_skin_publisher:return 1
	const EMPTY_BINDING := []
	var binding: Array=native_skin_publishers.get(id,EMPTY_BINDING)
	if binding.is_empty() or not is_same(binding[0],entry):
		var publisher: RefCounted=ClassDB.instantiate("NwnRigSkinPublisher")
		if not bool(publisher.call("configure",entry)):return 1
		binding=[entry,publisher];native_skin_publishers[id]=binding
	var status: int=int(binding[1].call("publish"))
	# Existing ModelRigs allows a force-update listener to recurse into _update.
	# The engine rejects before touching its outer scratch, so this nested call
	# must use the original script branch and its own local rigid array.
	if status==3:
		native_skin_reentrant_fallbacks+=1
		return 1
	if status==2:
		var continuation: Dictionary=binding[1].call("take_continuation")
		if not continuation.is_empty():return continuation
	if status>1:
		var message: String="Native skin publication interrupted at a callback boundary: "+str(status)
		if not stats.failures.has(message):stats.failures.append(message)
		push_error(message)
	return status

func native_skin_snapshot(id: int) -> Dictionary:
	var binding: Array=native_skin_publishers.get(id,[])
	return binding[1].call("inspect") if not binding.is_empty() else {}

func native_skin_publication_snapshot() -> Dictionary:
	var out: Dictionary={"enabled":use_native_skin_publisher,"publishers":native_skin_publishers.size(),"reentrant_fallbacks":native_skin_reentrant_fallbacks,"totals":{},"entries":[]}
	for id: int in native_skin_publishers:
		var row: Dictionary=native_skin_snapshot(id)
		for key: String in ["calls","completed","fallbacks","partial_failures","continuations","node_reads","bone_writes","force_calls"]:out.totals[key]=int(out.totals.get(key,0))+int(row.get(key,0))
		row.id=id;out.entries.append(row)
	return out


static func configured_prepared_clips() -> bool: return not OS.get_cmdline_user_args().has("--clip-preparation=main")
var use_prepared_clips:=configured_prepared_clips()
var stats := {"entities": 0, "nodes": 0, "players": 0, "clips": 0, "indexed_clip_models":0,"indexed_clip_metadata":0,"skin_meshes": 0, "skin_prepared_meshes":0,"skin_main_meshes":0,"rigid_meshes": 0, "skin_vertices": 0, "unsupported_channels": [], "pose_frames": 0, "missing_requested_clips": [], "failures": []}

var _configuration
var configuration_steps:=0
var configuration_max_step_us:=0
func construction_skeletal() -> bool:return false
func begin_configure(value,pivots: Dictionary,metadata: Dictionary) -> bool:
	if _configuration!=null or OS.get_thread_caller_id()!=OS.get_main_thread_id():return false
	registry=value
	if not construction_skeletal() and metadata.get("rigs",{}).get("version",0)!=1:return false
	_configuration=preload("res://systems/native_render/rig_construction.gd").new();_configuration.configure(self,pivots,metadata,construction_skeletal());return true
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
	if entities.size() == 1:
		set_foot_placement(null)
	native_skin_publishers.erase(id)
	for model in entities[id].models:
		_close_playback(model)
	for key in entities[id].get("counts", {}):
		stats[key] -= entities[id].counts[key]
	entities.erase(id)
	_refresh_processing()

# Stateless between calls, including recursive updates. Older engines keep
# the same script implementation and external anchors still run in script.
static var _attachment_writer: RefCounted = ClassDB.instantiate("NwnRigSkinPublisher") \
	if ClassDB.class_exists("NwnRigSkinPublisher") and ClassDB.class_has_method("NwnRigSkinPublisher", &"sync_attachments") else null

func sync_attachments(id: int) -> void:
	if not entities.has(id):return
	var entry: Dictionary = entities[id]
	var wearer_scale:=float(entry.get("wearer_visual_scale",1.0))
	var rows: Array = entry.attachments
	var next := 0
	if use_native_skin_publisher and _attachment_writer != null:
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

func node_for(id: int, model_index: int, part_name: String = "root") -> Node3D:
	var entry: Variant = entities.get(id)
	if entry == null or model_index < 0 or model_index >= entry.model_parts.size():
		return null
	var parts: Array = entry.model_parts[model_index]
	var requested := part_name.to_lower()
	var root := requested == "root"
	var fields: Variant = entry.get("parents" if root else "authored_names")
	var chosen := -1
	# Only index immutable construction data, and only for models actually queried.
	# Resolve the physical index against the current nodes on every call.
	if not root and entry.has("named_parts") and parts.is_read_only() and fields is Array and fields.is_read_only():
		var binding: Variant = entry.named_parts.get(model_index)
		if binding == null or not is_same(binding.parts, parts) or not is_same(binding.names, fields):
			var lookup := {}
			for part in parts:
				var index := int(part)
				var key := str(fields[index]).to_lower()
				if index < int(lookup.get(key, 0x7fffffff)):
					lookup[key] = index
			binding = {"parts": parts, "names": fields, "lookup": lookup}
			entry.named_parts[model_index] = binding
		chosen = binding.lookup.get(requested, -1)
		return entry.nodes[chosen] if chosen >= 0 else null
	# Model parts can be unordered and names can repeat. Only a lower
	# physical index can change the result, even if its parent changed.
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
	if not entities.has(id) or model_index<0 or model_index>=entities[id].models.size(): return {}
	var model: Dictionary=entities[id].models[model_index]
	var clip := str(model.get("clip",""))
	var phase := maxf(0.0, _alloy_animation(model_index, clip)[0]) if _alloy_generation >= 0 and id == _alloy_object else float(model.get("last_time",0.0))
	return {"clip":clip,"time":phase,"serial":int(model.get("play_serial",0))}

# The native particle stream consumes clip and time synchronously before
# calling another emitter. Reuse the container only, never the sampled values.
var _particle_clock_sample := {"clip":"", "time":0.0}

func _particle_playback(id: int, model_index: int) -> Dictionary:
	const EMPTY := {}
	var entity: Variant = entities.get(id)
	if entity == null or model_index < 0 or model_index >= entity.models.size(): return EMPTY
	var model: Dictionary = entity.models[model_index]
	_particle_clock_sample.clip = str(model.get("clip", ""))
	_particle_clock_sample.time = maxf(0.0, _alloy_animation(model_index, _particle_clock_sample.clip)[0]) if _alloy_generation >= 0 and id == _alloy_object else float(model.get("last_time", 0.0))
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

func set_model_colour_scope(id: int,model_index: int,scope: int,rgb: Variant) -> bool:
	if not entities.has(id) or model_index<0 or model_index>=entities[id].models.size(): return false
	var entry: Dictionary=entities[id]; var model: Dictionary=entry.models[model_index]
	if model.has("stock_body_owner") or not model.asset_source.get("nativeAnimation") is Dictionary: return false
	if not model.has("native_owner"):
		if rgb==null: return true
		# Preserve the held model's current clock when admitting its native Part
		# owner; this is a colour change, not another attack/animation event.
		var playing: bool=model.player!=null and model.player.is_playing() and not model.player.current_animation.is_empty()
		var at: float=model.player.current_animation_position if playing else float(model.get("last_time",0.0))
		var owner:=NativeAnimation.new(); owner.configure(model.asset_source,model.part_source,entry)
		if playing:
			if not owner.play(model.clip,float(model.speed),0 if model.loop else 1,at): owner.close(); return false
			owner.events.clear()
		model.native_owner=owner
		if model.has("play_animation"): owner.gob.play_animation = model.play_animation
		if model.player!=null: model.player.stop()
		if not entry.animated_models.has(model_index): entry.animated_models.append(model_index)
		_refresh_processing()
		_native_clock(model)
	return model.native_owner.pose.set_colour_scope(scope,rgb,entry.manual_poses)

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
		native_skin_publishers.erase(id)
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
		var target_path: String
		var property_path: String
		if source.has("skeleton_target"):
			var skeleton_path:=str(root.get_path_to(source.skeleton_target))
			target_path=skeleton_path+":part_"+str(source.parts[part])
			property_path=skeleton_path+":bones/"+str(source.parts[part])+"/"+property
		else:
			var node: Node3D = nodes[int(source.parts[part])]
			target_path=str(root.get_path_to(node)); property_path=target_path+":"+property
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

func clip_name(id: int, animation: int, side: int = -1) -> String:
	if not entities.has(id):
		return ""
	var entry: Dictionary = entities[id]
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
	if entry.get("creature_playback", false) and animation in REVERSE_BODY_ANIMATIONS:
		if model.get("part_source", {}).get("body_playback_rate", model.get("event_source", false)):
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
		if _alloy_animation(model.alloy_piece, name)[1] >= 0.0: return name
		return "default" if _alloy_animation(model.alloy_piece, "default")[1] >= 0.0 else ""
	if model.names.has(name) or not _deferred_clip(model, name).is_empty():
		return name
	# Robe and cloak (0x14099fadf/0x14099fb64) and tail and wing
	# (0x14099a3b4/0x14099a409) retry only the affected Gob.
	if model.names.has("default") or not _deferred_clip(model, "default").is_empty():
		return "default"
	return ""

func _play_garments(id: int, entry: Dictionary, animated: Array, animation: int, name: String,
		speed: float, loop: bool, start_time: float, restart: bool, immediate: bool) -> void:
	if animation in SKIP_GARMENT_ANIMATIONS:
		return
	# Parts sends the robe (18), then the worn cloak (243), before Wield
	# and the primary body. Their skip list and signed body rate are specific to garments.
	for scope in [18, 243]:
		for index in animated:
			if index == 0: continue
			var model: Dictionary = entry.models[index]
			if not _follows_playback(model) or _playback_scope(model) != scope: continue
			var chosen := _auxiliary_clip(model, name)
			if chosen.is_empty(): continue
			var rate := _body_playback_speed(entry, model, animation, speed)
			if rate == 0.0: rate = 1.0
			if not _play_stock_body(id, index, animation, chosen, rate, loop, start_time, immediate):
				_play(model, chosen, loop, rate, start_time, restart, true, immediate)
			if not is_same(entities.get(id), entry): return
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
	if animation == 0 and loop and clip == "pause1" and (int(entry.get("context", {}).get("fieldDD", 0)) & 0xff) in [7, 8]:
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
		if model.play_animation.call(desired, model.speed, flags, _alloy_animation(model.alloy_piece, clip)[0]):
			model.pole_idle = desired
	elif owner.play(desired, owner.speed, flags, owner.time): model.pole_idle = desired

func _play_stock_body(id: int, model_index: int, animation: int, name: String, rate: float, loop: bool, start_time: float, immediate: bool) -> bool:
	var entry: Dictionary = entities[id]
	var model: Dictionary = entry.models[model_index]
	if _actor_events_bound and id == _alloy_object:
		if model.play_animation.call(name, rate, (0 if loop else 1) | (2 if immediate else 0), start_time) and _cue_actor_is_live(id, entry):
			_sync_pole_idle(entry, model, null, animation, immediate)
		return true
	if model.has("play_animation") and not model.has("stock_body_owner"): return false
	if model.has("stock_body_rejected") or model.has("native_owner") or not model.has("asset_source") or model.part_source.has("skeleton_target"):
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
	if not stock_creature_pose or not entry.get("creature_playback", false):
		return
	var primary: CreatureBodyPlayback = entry.models[0].get("stock_body_owner")
	var bound := _actor_events_bound and id == _alloy_object
	if not bound and (primary == null or not primary.active):
		return
	# The stock overlay query requires a positive primary Gob phase. The
	# Parts wrapper removes the same named run from its members first.
	for original in ["xbowr", "plpause1"]:
		var name := _remapped_animation_name(entry, original)
		var phase := _alloy_animation(0, name)[0] if _alloy_generation >= 0 and id == _alloy_object else primary.retained_clip_time(name)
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
	if not stock_creature_pose or not entry.get("creature_playback", false):
		return false
	var primary: CreatureBodyPlayback = entry.models[0].get("stock_body_owner")
	var bound := _actor_events_bound and id == _alloy_object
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
	var start := maxf(0.0, _alloy_animation(0, name)[0]) if _alloy_generation >= 0 and id == _alloy_object else primary.retained_clip_time(name)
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
			return maxf(0.0, _alloy_animation(index, name)[0])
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

func _play_tail_and_wing(id: int, entry: Dictionary, animated: Array, animation: int, name: String,
		speed: float, loop: bool, start_time: float, restart: bool, immediate: bool) -> void:
	# 0x14099a300 visits +1f0 (FD), then +1f8 (FC), then the primary.
	# Each attachment keeps the incoming rate, even on a reversed gait.
	var rate := 1.0 if speed == 0.0 else speed
	for scope in [253, 252]:
		for index in animated:
			if index == 0: continue
			var model: Dictionary = entry.models[index]
			if not _follows_playback(model) or _playback_scope(model) != scope: continue
			var chosen := _auxiliary_clip(model, name)
			if chosen.is_empty():
				# Both lookups failed. Leave this player's prior run untouched.
				if not model.names.is_empty():
					_report_missing_clip(id, animation, name)
					model.missing_tw_clip = name
				continue
			model.erase("missing_tw_clip")
			_play(model, chosen, loop, rate, start_time, restart, true, immediate)
			if not is_same(entities.get(id), entry): return

func set_playback(id: int, animation: int, speed: float = 1.0, loop_override: Variant = null, restart: bool = false, side: int = -1, start_time: float = 0.0, immediate: bool = false) -> void:
	_dispatch_playback(id, animation, speed, loop_override, restart, side, start_time, immediate, speed)

# Parts (0x14099F9A4-C5) reverses before zero substitution. Wield
# (0x14099CC7E) substitutes first, before the primary reverses at 0x140966CD5.
func set_reverse_zero_base(id: int, animation: int, loop: bool, side: int, start_time: float, immediate: bool) -> void:
	_dispatch_playback(id, animation, 1.0, loop, false, side, start_time, immediate, 0.0)

func _dispatch_playback(id: int, animation: int, speed: float, loop_override: Variant, restart: bool, side: int, start_time: float, immediate: bool, garment_speed: float) -> void:
	if not entities.has(id):
		return
	var entry: Dictionary = entities[id]
	if side >= 0:
		entry.side = side
	var name := clip_name(id, animation)
	if name in ["", "null"]:
		if has_animation_stop_replacement(id, animation, side):
			# Ordinary Parts playback clears robe and cloak before the body.
			for index in _attack_overlay_models(entry):
				_stop_model_playback(entry.models[index])
			entry.animation = animation
			_refresh_processing()
		return
	var loop: bool = entry.loop_map.get(str(animation), animation not in [5, 6, 7, 8, 9]) if loop_override == null else bool(loop_override)
	var bound := _alloy_generation >= 0 and id == _alloy_object
	# CX models can resolve add-ins even when they have no Godot player.
	var animated: Array = entry.animated_models if not bound and entry.has("animated_models") else range(entry.models.size())
	var parts: bool = stock_creature_pose and entry.get("creature_playback", false)
	var followers: bool = parts and (animated.size() > 1 or (animated.size() == 1 and animated[0] != 0))
	if followers:
		_play_garments(id, entry, animated, animation, name, garment_speed, loop, start_time, restart, immediate)
		if not is_same(entities.get(id), entry): return
	# Stock Wield requests the selected clip on the separate item Gobs
	# before the body. An absent item clip leaves its current run alone.
	for model_index in animated if bound else entry.get("compound_item_models",[]):
		if bound and not entry.models[model_index].part_source.get("compound_item_playback", false): continue
		_play(entry.models[model_index], name, loop, speed, start_time, restart, true, immediate)
	if followers:
		_play_tail_and_wing(id, entry, animated, animation, name, speed, loop, start_time, restart, immediate)
		if not is_same(entities.get(id), entry): return
	var replacement_completions: Variant = null
	var replaced_serial := 0
	for model_index in animated:
		var model: Dictionary=entry.models[int(model_index)]
		if not _follows_playback(model):
			continue
		if parts and model_index != 0 and _playback_scope(model) in [18, 243, 253, 252]:
			continue
		if not bound and not model.names.has(name) and _deferred_clip(model, name).is_empty():
			if not model.names.is_empty():
				_report_missing_clip(id, animation, name)
			# A missing clip on a follower leaves that Gob's current run intact.
			continue
		var rate := _body_playback_speed(entry, model, animation, speed)
		if stock_creature_pose and entry.get("creature_playback", false):
			# The independent Wield and wing/tail players keep their own owners.
			if model.get("part_source", {}).get("body_playback_rate", model.get("event_source", false)):
				var previous_serial := int(model.get("play_serial", 0))
				if _play_stock_body(id, int(model_index), animation, name, rate, loop, start_time, immediate):
					if not is_same(entities.get(id), entry):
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
func _alloy_animation(index: int, name: String) -> Array[float]:
	var times: Array[float] = [-1.0, -1.0]
	if not alloy_error.is_empty(): return times
	alloy_error = ClassDB.class_call_static(&"NwnAlloy", &"get_animation", _alloy_generation,
		_alloy_object, index, name, times)
	if not alloy_error.is_empty() and _alloy_failure.is_valid(): _alloy_failure.call(alloy_error)
	return times

func clip_length(id: int, animation: int, side: int = -1) -> float:
	if not entities.has(id):
		return 0.0
	var entry: Dictionary = entities[id]
	var name := clip_name(id, animation, side)
	for index in entry.models.size():
		var length := _model_clip_length(id, index, entry.models[index], name)
		if length > 0.0:
			return length
	return 0.0

func primary_clip_length(id: int, animation: int) -> float:
	var models: Array = entities.get(id, {}).get("models", [])
	if models.is_empty():
		return 0.0
	# Stock gait lengths come from the primary Gob, even with animated equipment.
	return _model_clip_length(id, 0, models[0], clip_name(id, animation))

func _model_clip_length(id: int, index: int, model: Dictionary, name: String) -> float:
	if not _follows_playback(model):
		return 0.0
	if _alloy_generation >= 0 and _alloy_object == id:
		return maxf(0.0, _alloy_animation(index, name)[1])
	var deferred_clip := _deferred_clip(model, name)
	if not deferred_clip.is_empty():
		return maxf(0.001, float(deferred_clip.length))
	if model.names.has(name):
		return model.player.get_animation(model.names[name]).length
	return 0.0

func _skin(mesh: MeshInstance3D, source: Dictionary, parts: Array) -> Dictionary:
	var skeleton := Skeleton3D.new()
	mesh.get_parent().add_child(skeleton)
	var bind := Skin.new()
	var bones: Array[int] = []
	var inverses: Array[Transform3D] = []
	var accumulated: Dictionary = {}
	var root_seen := false
	var stopped := false
	for slot in 64:
		var part := int(source.slots[slot]) if slot < source.slots.size() else -1
		if stopped:
			part = -1
		if part == 0:
			if root_seen:
				part = -1
				stopped = true
			else:
				root_seen = true
		var inverse := Transform3D.IDENTITY
		if part >= 0 and part < parts.size():
			if part >= source.inverseQuaternions.size() or part >= source.inversePositions.size():
				_fail("Native skin part is missing an inverse transform")
				return {}
			var q: Array = source.inverseQuaternions[part]
			var p: Array = source.inversePositions[part]
			var step := Transform3D(Basis(Quaternion(float(q[1]), float(q[3]), -float(q[2]), float(q[0]))), Vector3(float(p[0]), float(p[2]), -float(p[1])))
			inverse = accumulated.get(part, Transform3D.IDENTITY) * step
			accumulated[part] = inverse
		bones.append(int(parts[part]) if part >= 0 and part < parts.size() else -1)
		inverses.append(inverse)
	# ExecuteSkinGPU (1400deb90) skips missing palette entries. Preserve all
	# authored slots for CPU consumers. The renderer needs one bind per real
	# slot, including repeated parts, and the final unweighted identity.
	var compact := use_native_skin_publisher and compact_skin_palette and not construction_skeletal()
	var dense := compact and compact_render_binds
	var published_bones: Array[int] = []
	var slot_to_bone := PackedInt32Array()
	for slot in bones.size():
		if compact and bones[slot] < 0:
			slot_to_bone.append(-1)
			continue
		var bone := published_bones.size()
		slot_to_bone.append(bone)
		published_bones.append(bones[slot])
		skeleton.add_bone("slot_%s" % slot)
		skeleton.set_bone_rest(bone, Transform3D.IDENTITY)
	var identity := published_bones.size()
	skeleton.add_bone("unweighted")
	skeleton.set_bone_rest(identity, Transform3D.IDENTITY)
	var render_binds := PackedInt32Array()
	render_binds.resize(65)
	for slot in bones.size():
		var mapped := slot_to_bone[slot]
		render_binds[slot] = (mapped if mapped >= 0 else identity) if dense else slot
		if dense and mapped < 0:
			continue
		bind.add_bind(mapped if mapped >= 0 else identity, inverses[slot])
	render_binds[64] = identity if dense else 64
	bind.add_bind(identity, Transform3D.IDENTITY)
	var rebuilt := ArrayMesh.new()
	var groups: Array = source.groups if not source.groups.is_empty() else [{"start": 0, "count": source.position.size() / 3, "materialIndex": 0}]
	var vertex_count := int(source.position.size() / 3)
	var prepared: Dictionary=source.get("native_upload",{})
	var use_prepared: bool=source.groups.is_empty() and str(prepared.get("revision",""))==SkinPreparation.REVISION
	if use_prepared:
		var invalid: bool=prepared.invalid_weights
		for slot in prepared.used_slots:
			if int(slot)<0 or int(slot)>=bones.size() or bones[int(slot)]<0: invalid=true
		if invalid:
			_fail("A native skin weight/slot needs an explicit nonstandard-weight adapter"); return {}
		stats.skin_prepared_meshes+=1
	else: stats.skin_main_meshes+=1
	for surface in groups.size():
		var group: Dictionary = groups[surface]
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var uv := PackedVector2Array()
		var indices := PackedInt32Array()
		var weights := PackedFloat32Array()
		if use_prepared:
			positions=prepared.positions; normals=prepared.normals; uv=prepared.uv; indices=prepared.bones; weights=prepared.weights
			if dense and identity < 64:
				# Upload a private, translated index stream. Prepared meshes
				# are immutable and may be reused with different skeletons.
				if native_bind_remap:
					indices = ClassDB.class_call_static(&"NwnRigSkinPublisher", &"remap_skin_indices", indices, render_binds)
					if indices.size() != positions.size() * 4:
						_fail("Invalid prepared skin slot stream")
						return {}
				else:
					indices = indices.duplicate()
					for i in indices.size():
						var slot := indices[i]
						if slot < 0 or slot > 64:
							_fail("Invalid prepared skin slot")
							return {}
						indices[i] = render_binds[slot]
		for vertex in ([] if use_prepared else range(int(group.start), int(group.start + group.count))):
			positions.append(Vector3(float(source.position[vertex * 3]), float(source.position[vertex * 3 + 1]), float(source.position[vertex * 3 + 2])))
			normals.append(Vector3(float(source.normal[vertex * 3]), float(source.normal[vertex * 3 + 1]), float(source.normal[vertex * 3 + 2])))
			uv.append(Vector2(float(source.uv[vertex * 2]), float(source.uv[vertex * 2 + 1])))
			var total := 0.0
			for component in 4:
				total += maxf(0, float(source.weights[vertex * 4 + component]))
			for component in 4:
				var weight := maxf(0, float(source.weights[vertex * 4 + component]))
				var index := int(source.bones[vertex * 4 + component])
				if weight > 1.0 or weight > 0.0 and (index < 0 or index >= bones.size() or bones[index] < 0):
					_fail("A native skin weight/slot needs an explicit nonstandard-weight adapter")
					return {}
				indices.append(render_binds[64 if total == 0.0 or weight == 0.0 else index])
				weights.append((1.0 if component == 0 else 0.0) if total == 0.0 else weight)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_BONES] = indices
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		rebuilt.surface_set_material(surface, mesh.get_active_material(surface))
	mesh.mesh = rebuilt
	mesh.skin = bind
	mesh.skeleton = mesh.get_path_to(skeleton)
	preload("res://systems/native_render/actor_shadow_mesh.gd").invalidate(mesh)
	mesh.custom_aabb = rebuilt.get_aabb().grow(maxf(1.0, rebuilt.get_aabb().size.length()))
	stats.skin_meshes += 1
	stats.skin_vertices += vertex_count
	# bones is indexed by the publisher's physical bone. slot_bones and
	# inverse retain the authored 64-slot table, including holes and repeats.
	return {"mesh": mesh, "skeleton": skeleton, "bones": published_bones, "slot_bones": bones, "render_binds": render_binds,
		"inverse": inverses, "part": int(parts[int(source.part)]), "source": source}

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
	set_foot_placement(null)
	cancel_configure()
	_event_batches.clear()
	native_skin_publishers.clear()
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
	if not is_same(entities.get(id), entry) or is_queued_for_deletion():
		return false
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
	if _foot_placement != null:
		_foot_placement.restore()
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
		# animate. Apply saved manual fields before events/attachments/skin work.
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
		if _foot_placement != null and not entry.models.is_empty():
			var primary: Dictionary = entry.models[0]
			var body: CreatureBodyPlayback = primary.get("stock_body_owner")
			# The staff idle leaves the legs on the looping base. Other overlays
			# and custom replacement clips retain the usual placement gate.
			if (body == null and primary.loop) or (body != null and body.base_active and body.loop and (
					not body.overlay_active or (primary.get("pole_idle") == "plpause1" and body.has_only_overlay("plpause1")))):
				var step_began := Time.get_ticks_usec() if phase_began > 0 else 0
				_foot_placement.apply(delta)
				if step_began > 0: FrameProfile.finish("actor_animation_feet_ms", step_began)
		if stock_gob_bounds_after_pose.is_valid():
			var step_began := Time.get_ticks_usec() if phase_began > 0 else 0
			stock_gob_bounds_after_pose.call(int(id))
			if step_began > 0: FrameProfile.finish("actor_animation_bounds_ms", step_began)
		if phase_began>0: _finish_animation(entry, phase_began)
		if not entry.attachments.is_empty():
			phase_began=FrameProfile.begin() if FrameProfile.enabled else 0
			sync_attachments(int(id))
			if phase_began>0:FrameProfile.finish("actor_attachments",phase_began)
		# Gameplay owns cues, hit anchors, bounds and attachments above.
		# An admitted Alloy actor is skinned by CX on its own part tree.
		if entry.skins.is_empty() or (_alloy_generation >= 0 and id == _alloy_object):
			continue
		phase_began=FrameProfile.begin() if FrameProfile.enabled else 0
		var skin_start_usec := Time.get_ticks_usec() if sample_skin_boundary else -1
		var native_skin_result: Variant=_publish_skin_native(int(id),entry)
		if skin_start_usec >= 0: last_skin_usec = Time.get_ticks_usec() - skin_start_usec
		if native_skin_result is int and int(native_skin_result)!=1:
			if phase_began>0:FrameProfile.finish("actor_skin",phase_began)
			if int(native_skin_result)>1:return
			continue
		var rigid: Array[Transform3D] = []
		var skin_rows: Array=entry.skins
		var skin_start: int=0
		if native_skin_result is Dictionary:
			rigid.assign(native_skin_result.rigid);skin_rows=native_skin_result.skins;skin_start=int(native_skin_result.start)
		else:
			for index in entry.nodes.size():
				# A listener may retire a node before the owner replaces its
				# entry. Partial transforms cannot be used to build a palette.
				if not is_instance_valid(entry.nodes[index]):
					rigid.clear()
					break
				var node: Node3D = entry.nodes[index]
				var local := Transform3D(Basis(node.quaternion), node.position)
				var parent := int(entry.parents[index])
				rigid.append(local if parent == -1 else rigid[parent] * local)
			if rigid.size() != entry.nodes.size():
				if phase_began>0:FrameProfile.finish("actor_skin",phase_began)
				continue
		var skin_cursor: int=0
		for skin in skin_rows:
			if skin_cursor<skin_start:
				skin_cursor+=1;continue
			skin_cursor+=1
			# A force callback can free a later target in the same live list.
			# Continue with later skins using the original pose snapshot.
			if not is_instance_valid(skin.skeleton): continue
			var inverse: Transform3D = rigid[skin.part].affine_inverse()
			var skeleton: Skeleton3D = skin.skeleton
			for slot in skin.bones.size():
				var index := int(skin.bones[slot])
				if use_skip_identity_skin_setter and index<0:
					# Read the stored components, not the composed transform: a
					# negative identity quaternion can compose to an identity basis.
					if skeleton.get_bone_pose_position(slot)==Vector3.ZERO and skeleton.get_bone_pose_rotation(slot)==Quaternion.IDENTITY and skeleton.get_bone_pose_scale(slot)==Vector3.ONE:
						continue
					skeleton.set_bone_pose(slot,Transform3D.IDENTITY)
					continue
				if use_identity_skin_setter and index<0:
					# Empty authored slots still need a pose write each frame to
					# overwrite external edits. One setter restores all components.
					skeleton.set_bone_pose(slot,Transform3D.IDENTITY)
					continue
				var transform: Transform3D = Transform3D.IDENTITY if index < 0 else inverse * rigid[index]
				# Retain the actual Skeleton3D state as authority. Static bones in an
				# otherwise active rig need no repeated setter/dirty propagation, but
				# an external pose edit is restored on this same frame.
				if use_skip_unchanged_skin_setter:
					var expected_rotation:=transform.basis.get_rotation_quaternion()
					if skeleton.get_bone_pose_position(slot)==transform.origin and skeleton.get_bone_pose_rotation(slot)==expected_rotation and skeleton.get_bone_pose_scale(slot)==Vector3.ONE:
						skin_unchanged_setter_skips+=1
						continue
				if use_combined_skin_setter:
					# The combined setter writes the same origin and basis-derived
					# quaternion. Authored skin publication still forces unit scale.
					skeleton.set_bone_pose(slot, transform)
				else:
					skeleton.set_bone_pose_position(slot, transform.origin)
					skeleton.set_bone_pose_rotation(slot, transform.basis.get_rotation_quaternion())
				skeleton.set_bone_pose_scale(slot, Vector3.ONE)
			skeleton.force_update_all_bone_transforms()
		if phase_began>0:FrameProfile.finish("actor_skin",phase_began)
	stats.pose_frames += 1

func _vec(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

func diagnostic_sample(ids: Array = [],include_skins: bool=true) -> Dictionary:
	# Explicit regression probe only. Production animation never reads GPU
	# geometry back; these arrays stay in memory and only deltas enter reports.
	var sample := {"nodes": {}, "skins": {}, "clocks": {}}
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
		if not include_skins: continue
		for index in entry.skins.size():
			var mesh: MeshInstance3D = entry.skins[index].mesh
			var baked := mesh.bake_mesh_from_current_skeleton_pose()
			var vertices := PackedVector3Array()
			for surface in baked.get_surface_count():
				vertices.append_array(baked.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX])
			sample.skins[str(id) + ":" + str(index)] = vertices
	return sample

func compare_samples(before: Dictionary, after: Dictionary) -> Dictionary:
	var changed_nodes := 0
	var changed_clocks := 0
	var vertex_delta := 0.0
	for key in before.get("nodes", {}):
		if after.nodes.has(key) and not before.nodes[key].is_equal_approx(after.nodes[key]):
			changed_nodes += 1
	for key in before.get("clocks", {}):
		if after.clocks.has(key) and (before.clocks[key].clip != after.clocks[key].clip or absf(float(before.clocks[key].time) - float(after.clocks[key].time)) > 0.0001):
			changed_clocks += 1
	for key in before.get("skins", {}):
		if not after.skins.has(key):
			continue
		var a: PackedVector3Array = before.skins[key]
		var b: PackedVector3Array = after.skins[key]
		for index in mini(a.size(), b.size()):
			vertex_delta = maxf(vertex_delta, a[index].distance_to(b[index]))
	var active_clips: Array = []
	for key in after.clocks:
		active_clips.append({"model": key, "clip": after.clocks[key].clip, "time": after.clocks[key].time})
	var requested: Array = []
	for id in entities:
		requested.append({"id": id, "animation": entities[id].animation, "clip": entities[id].clip_map.get(str(entities[id].animation), "")})
	return {"changed_local_parts": changed_nodes, "advanced_model_clocks": changed_clocks, "maximum_local_skin_vertex_delta": vertex_delta, "skin_meshes_sampled": before.get("skins", {}).size(), "pose_frames": stats.pose_frames, "active_clips": active_clips, "requested": requested, "missing_requested_clips": stats.missing_requested_clips}

func _quat(value: Array) -> Quaternion:
	return Quaternion(float(value[0]), float(value[1]), float(value[2]), float(value[3]))

func _fail(message: String) -> void:
	stats.failures.append(message)
	push_error(message)
