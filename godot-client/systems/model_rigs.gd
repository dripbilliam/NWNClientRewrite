extends Node

const NativeAnimation = preload("res://systems/model_native_animation.gd")
const CreatureBodyPlayback := preload("res://systems/native_render/creature_body_playback.gd")
const FootPlacement := preload("res://systems/native_render/foot_placement.gd")
const REVERSE_BODY_ANIMATIONS := [3, 81, 83, 212, 238, 240, 256, 258]
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const SkinPreparation=preload("res://systems/native_data/skin_preparation.gd")
static var scalar_values:=preload("res://systems/native_data/scalar_representation.gd").configured()

signal animation_event(id: int, name: String, serial: int)
signal model_event(id: int, model_index: int, name: String, serial: int)

var entities: Dictionary = {}
var registry
# This table is separate from entities: a publisher retains its input entry,
# and putting the publisher inside that entry would create a reference cycle.
static func configured_native_skin_publisher() -> bool:
	return ClassDB.class_exists("NwnRigSkinPublisher") and OS.get_cmdline_user_args().has("--rig-skin-publisher=native")
var use_native_skin_publisher: bool=configured_native_skin_publisher()
var use_combined_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-combined=off")
var use_identity_skin_setter: bool=OS.get_cmdline_user_args().has("--rig-script-skin-identity=on")
var use_skip_identity_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-sparse-skip=off")
var use_skip_unchanged_skin_setter: bool=not OS.get_cmdline_user_args().has("--rig-script-skin-unchanged-skip=off")
var skin_unchanged_setter_skips: int=0
var native_skin_publishers: Dictionary={}
var native_skin_reentrant_fallbacks: int=0
var idle_suspended: bool=true
var _pose_advancement_suspended := false
var _foot_placement: FootPlacement
var stock_gob_bounds_after_pose := Callable()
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

func _refresh_processing() -> void:
	if _pose_advancement_suspended:
		set_process(false)
		idle_suspended = true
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
	var binding: Array=native_skin_publishers.get(id,[])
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

func sync_attachments(id: int) -> void:
	if not entities.has(id):return
	var entry: Dictionary = entities[id]
	var wearer_scale:=float(entry.get("wearer_visual_scale",1.0))
	for attachment in entry.attachments:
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
	if not entities.has(id) or model_index < 0 or model_index >= entities[id].model_parts.size():
		return null
	var entry: Dictionary = entities[id]
	var parts: Array = entry.model_parts[model_index]
	var chosen := -1
	for part in parts:
		var index := int(part)
		var matches: bool = not parts.has(int(entry.parents[index])) if part_name.to_lower() == "root" else str(entry.authored_names[index]).to_lower() == part_name.to_lower()
		if matches and (chosen < 0 or index < chosen):
			chosen = index
	return entry.nodes[chosen] if chosen >= 0 else null
func node_at(id: int,index: int) -> Node3D:
	return entities[id].nodes[index] if entities.has(id) and index>=0 and index<entities[id].nodes.size() else null

func playback_state(id: int,model_index: int) -> Dictionary:
	if not entities.has(id) or model_index<0 or model_index>=entities[id].models.size(): return {}
	var model: Dictionary=entities[id].models[model_index]
	return {"clip":str(model.get("clip","")),"time":float(model.get("last_time",0.0)),"serial":int(model.get("play_serial",0))}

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
	if model.has("stock_body_owner") or not model.asset_source.get("nativeAnimation") is Dictionary: return false
	if not model.has("native_owner"):
		var native_owner := NativeAnimation.new()
		native_owner.configure(model.asset_source, model.part_source, entry)
		model["native_owner"] = native_owner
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
	if model.has("indexed_asset"):
		var asset: Dictionary=model.indexed_asset
		return asset.clips[int(asset.clipIndex[name])] if asset.clipIndex.has(name) else {}
	return model.get("deferred",{}).get(name,{})

func _play(model: Dictionary, name: String, loop: bool, speed: float, time: float = 0.0, restart: bool = false, blend_clip_change: bool = false, immediate: bool = false, resume: bool = false) -> void:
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
	if not keep_cursor and (clip_changed or model.loop != loop or restart or (speed < 0.0 and not player.is_playing())):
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

static func _base_animation_name(entry: Dictionary, animation: int, side: int) -> String:
	var chosen := int(entry.side) if side < 0 else side
	return str(entry.side_maps.get(str(chosen), entry.clip_map).get(str(animation), ""))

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

func _play_stock_body(id: int, model_index: int, name: String, rate: float, loop: bool, start_time: float, immediate: bool) -> bool:
	var entry: Dictionary = entities[id]
	var model: Dictionary = entry.models[model_index]
	if model.has("stock_body_rejected") or model.has("native_owner") or not model.has("asset_source") or model.part_source.has("skeleton_target"):
		return false
	var player: AnimationPlayer = model.player
	var owner: CreatureBodyPlayback = model.get("stock_body_owner")
	var adopting := owner == null
	if adopting:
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
		model.stock_body_rejected = owner.failure
		if not adopting:
			model.erase("stock_body_owner")
			# The following compatibility request keeps the physical pose and
			# deliberately selects the requested clip in the ordinary player.
			model.clip = ""
		owner.close()
		return false
	if not is_same(entities.get(id), entry):
		return true
	if adopting:
		model.stock_body_owner = owner
		model.erase("stock_cue_window")
		model.erase("stock_cue_serial")
		owner.set_cue_sink(_deliver_stock_body_cue.bind(id, model_index, owner.get_instance_id()))
		player.stop(true)
	model.clip = owner.clip
	model.speed = rate
	model.loop = loop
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

func has_current_playback(id: int, animation: int, speed: float, loop: bool, side: int) -> bool:
	if not is_finite(speed) or speed <= 0.0 or not entities.has(id):
		return false
	var entry: Dictionary = entities[id]
	if (side >= 0 and int(entry.side) != side) or int(entry.get("animation", -1)) != animation:
		return false
	var name := clip_name(id, animation, side)
	if name in ["", "null"]:
		var primary: Dictionary = entry.models[0]
		return has_animation_stop_replacement(id, animation, side) and primary.get("dormant_finished", false) and primary.clip == ""
	if idle_suspended or not is_processing():
		return false
	var found := false
	for model_index in entry.animated_models if entry.has("animated_models") else range(entry.models.size()):
		var model: Dictionary = entry.models[int(model_index)]
		if not model.get("follow", false):
			continue
		var rate := _body_playback_speed(entry, model, animation, speed)
		if model.has("native_owner") or model.clip != name or model.loop != loop or model.speed != rate or model.get("dormant_finished", false):
			return false
		if model.has("stock_body_owner"):
			if not model.stock_body_owner.base_active: return false
			found = true
			continue
		# Compare at the precision used by the AnimationPlayer setter.
		var player_speed := Color(rate, 0.0, 0.0).r
		var player: AnimationPlayer = model.player
		# A currently playing, materialized clip also proves the clip-length
		# validation. Godot clamps authored Animation lengths above zero.
		if not is_instance_valid(player) or not player.is_playing() or player.current_animation != model.names.get(name, "") or player.speed_scale != player_speed:
			return false
		found = true
	return found

static func _stop_model_playback(model: Dictionary) -> void:
	if model.has("stock_body_owner"):
		model.stock_body_owner.cancel()
	elif model.has("native_owner"):
		model.native_owner.play(null, 1.0, 0, 0.0)
		model.native_owner.events.clear()
	else:
		var player: AnimationPlayer = model.player
		if is_instance_valid(player):
			player.stop(true)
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

func clear_attack_overlays(id: int) -> void:
	var entry: Dictionary = entities.get(id, {})
	if not stock_creature_pose or not entry.get("creature_playback", false):
		return
	var primary: CreatureBodyPlayback = entry.models[0].get("stock_body_owner")
	if primary == null or not primary.active:
		return
	# The stock overlay query requires a positive primary Gob phase. The
	# Parts wrapper removes the same named run from its members first.
	for original in ["xbowr", "plpause1"]:
		var name := _remapped_animation_name(entry, original)
		if primary.retained_clip_time(name) <= 0.0:
			continue
		for index in _attack_overlay_models(entry):
			if not entities.has(id) or not is_same(entities[id], entry):
				return
			var model: Dictionary = entry.models[index]
			var owner: CreatureBodyPlayback = model.get("stock_body_owner")
			if owner == null or not owner.end_named_run(name):
				continue
			var serial := int(model.get("play_serial", 0))
			if owner.base_active and model.clip != owner.clip:
				model.clip = owner.clip
				model.last_time = owner.time
				model.speed = owner.speed
				model.loop = owner.loop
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
	if primary == null or primary.failed:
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
	var start := primary.retained_clip_time(name)
	for index in _attack_overlay_models(entry):
		var member: CreatureBodyPlayback = entry.models[index].get("stock_body_owner")
		if member != null:
			member.play_overlay(name, 1.0, 0.0 if index == 0 else start)
	return true

func retained_animation_time(id: int, animation: int) -> float:
	var name := clip_name(id, animation)
	if name.is_empty(): return 0.0
	for model: Dictionary in entities[id].models:
		if not model.get("event_source", false): continue
		if model.has("stock_body_owner"):
			return model.stock_body_owner.retained_clip_time(name)
		if model.clip == name and is_instance_valid(model.player) and model.player.is_playing():
			return model.player.current_animation_position
		break
	return 0.0

func set_playback(id: int, animation: int, speed: float = 1.0, loop_override: Variant = null, restart: bool = false, side: int = -1, start_time: float = 0.0, immediate: bool = false) -> void:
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
	# Stock Wield requests the selected clip on the separate item Gobs
	# before the body. An absent item clip leaves its current run alone.
	for model_index in entry.get("compound_item_models",[]):
		_play(entry.models[model_index], name, loop, speed, start_time, restart, true, immediate)
	var replacement_completions: Variant = null
	var replaced_serial := 0
	for model_index in entry.animated_models if entry.has("animated_models") else range(entry.models.size()):
		var model: Dictionary=entry.models[int(model_index)]
		if not model.get("follow", false):
			continue
		if not model.names.has(name) and _deferred_clip(model, name).is_empty():
			if not model.names.is_empty():
				var missing := "%s/%s/%s" % [id, animation, name]
				if not stats.missing_requested_clips.has(missing):
					stats.missing_requested_clips.append(missing)
			# A missing clip on a follower leaves that Gob's current run intact.
			continue
		var rate := _body_playback_speed(entry, model, animation, speed)
		if stock_creature_pose and entry.get("creature_playback", false):
			# The independent Wield and wing/tail players keep their own owners.
			if model.get("part_source", {}).get("body_playback_rate", model.get("event_source", false)):
				var previous_serial := int(model.get("play_serial", 0))
				if _play_stock_body(id, int(model_index), name, rate, loop, start_time, immediate):
					if not is_same(entities.get(id), entry):
						return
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

func clip_length(id: int, animation: int, side: int = -1) -> float:
	if not entities.has(id):
		return 0.0
	var entry: Dictionary = entities[id]
	var name := clip_name(id, animation, side)
	for model in entry.models:
		var length := _model_clip_length(model, name)
		if length > 0.0:
			return length
	return 0.0

func primary_clip_length(id: int, animation: int) -> float:
	var models: Array = entities.get(id, {}).get("models", [])
	if models.is_empty():
		return 0.0
	# Stock gait lengths come from the primary Gob, even with animated equipment.
	return _model_clip_length(models[0], clip_name(id, animation))

func _model_clip_length(model: Dictionary, name: String) -> float:
	if not model.get("follow", false):
		return 0.0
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
		skeleton.add_bone("slot_%s" % slot)
		skeleton.set_bone_rest(slot, Transform3D.IDENTITY)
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
			var q: Array = source.inverseQuaternions[part]
			var p: Array = source.inversePositions[part]
			var step := Transform3D(Basis(Quaternion(float(q[1]), float(q[3]), -float(q[2]), float(q[0]))), Vector3(float(p[0]), float(p[2]), -float(p[1])))
			inverse = accumulated.get(part, Transform3D.IDENTITY) * step
			accumulated[part] = inverse
		bones.append(int(parts[part]) if part >= 0 and part < parts.size() else -1)
		inverses.append(inverse)
		bind.add_bind(slot, inverse)
	skeleton.add_bone("unweighted")
	skeleton.set_bone_rest(64, Transform3D.IDENTITY)
	bind.add_bind(64, Transform3D.IDENTITY)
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
				indices.append(64 if total == 0.0 or weight == 0.0 else index)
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
	return {"mesh": mesh, "skeleton": skeleton, "bones": bones, "inverse": inverses, "part": int(parts[int(source.part)]), "source": source}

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

func _update(delta: float) -> void:
	if _pose_advancement_suspended:
		return
	if _foot_placement != null:
		_foot_placement.restore()
	for id in entities.keys():
		var entry: Variant = entities.get(id)
		if entry == null:
			continue
		var phase_began:=FrameProfile.begin() if FrameProfile.enabled else 0
		var emitted: Variant=null
		for model_index in entry.animated_models if entry.has("animated_models") else range(entry.models.size()):
			var model: Dictionary = entry.models[model_index]
			if model.has("native_owner"):
				model.native_owner.advance(delta)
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
				owner.advance(delta)
				if not owner.active and not _cue_actor_is_live(int(id), entry):
					break
				if not is_same(model.get("stock_body_owner"), owner):
					continue
				if not owner.failed:
					model.last_time = owner.time
					model.dormant_finished = not owner.active
					owner.lifecycle_events.clear()
					continue
				if not _recover_stock_body(model, owner):
					continue
			if model.player != null:
				var player: AnimationPlayer = model.player
				if not player.is_playing() or player.current_animation.is_empty():
					player.advance(delta)
					continue
				var before: float = player.current_animation_position
				if delta > 0.0 and model.has("playback_event_origin"):
					before = float(model.playback_event_origin)
					model.erase("playback_event_origin")
				var length: float = player.current_animation_length
				var serial := int(model.get("play_serial", 0))
				player.advance(delta)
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
			if phase_began > 0: FrameProfile.finish("actor_animation", phase_began)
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
				if phase_began > 0: FrameProfile.finish("actor_animation", phase_began)
				continue
		if _foot_placement != null and not entry.models.is_empty():
			var primary: Dictionary = entry.models[0]
			var body: CreatureBodyPlayback = primary.get("stock_body_owner")
			if (body == null and primary.loop) or (body != null and body.base_active and body.loop and not body.overlay_active):
				_foot_placement.apply(delta)
		if stock_gob_bounds_after_pose.is_valid():
			stock_gob_bounds_after_pose.call(int(id))
		if phase_began>0:FrameProfile.finish("actor_animation",phase_began)
		if not entry.attachments.is_empty():
			phase_began=FrameProfile.begin() if FrameProfile.enabled else 0
			sync_attachments(int(id))
			if phase_began>0:FrameProfile.finish("actor_attachments",phase_began)
		if entry.skins.is_empty():
			continue
		phase_began=FrameProfile.begin() if FrameProfile.enabled else 0
		var native_skin_result: Variant=_publish_skin_native(int(id),entry)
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
				var node: Node3D = entry.nodes[index]
				var local := Transform3D(Basis(node.quaternion), node.position)
				var parent := int(entry.parents[index])
				rigid.append(local if parent == -1 else rigid[parent] * local)
		var skin_cursor: int=0
		for skin in skin_rows:
			if skin_cursor<skin_start:
				skin_cursor+=1;continue
			skin_cursor+=1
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
