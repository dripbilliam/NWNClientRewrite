extends RefCounted
const Timing=preload("res://systems/native_render/frame_profile.gd")

const Runs = preload("res://systems/model_runs.gd")
const Pose = preload("res://systems/model_native_pose.gd")
const ControllerPlan=preload("res://systems/native_data/model_control_plan.gd")
const CLIP_PLAN := &"native_controller_plan"
var pose := Pose.new()
var gob: Dictionary
var model: Dictionary
var entry: Dictionary
var descriptors: Dictionary = {}
var events: Array = []
var diagnostics: Array = []
var providers: Dictionary
var closed := false
var _retargeting := false
var rigid_bindings_prepared := 0

func configure(asset: Dictionary, source: Dictionary, entity: Dictionary) -> void:
	entry = entity
	pose.configure(asset.nativeAnimation, source, entity.nodes, entity.manual_poses)
	descriptors = _clip_descriptors(asset,{})
	gob = {"model68": descriptors, "model80": null, "runsE0": [], "root90": true, "period188": 0}
	providers = {"findAnimation": func(resource, name): return resource.get(Runs.lower(name)), "createRun": func(_clip): return {}, "destroyRun": func(_run, _bytes): pass,
		"animationScale": func(_resource, clip): return clip.get("tier_scale",1.0), "playbackScale": func(_gob): return 1.0, "event": _event,
		"applyClip": _apply, "animateEvents": _animate_events, "updateRoot": func(_root, _delta): pass, "periodicUpdate": func(_gob): pass}

static func _clip_descriptors(asset: Dictionary, scales: Dictionary) -> Dictionary:
	var resources := {}
	for clip: Dictionary in asset.clips:
		var name:=str(clip.name)
		resources[name]={"name":name,"length90":clip.length,"transition94":clip.transition,"events":clip.events,
			"native":asset.nativeAnimation.clips.get(name,{}),"tier_scale":Runs.f(float(scales.get(Runs.lower(name),1.0)))}
	return resources

# A tier's physical Parts and controller binding are prepared once, before
# publication. Preserve the existing binding for the already active tier.
func prepare_rigid_tier(asset: Dictionary, source: Dictionary, nodes: Array, scales: Dictionary, use_current: bool=false) -> Dictionary:
	if closed or gob.is_empty() or not entry.get("manual_poses",{}).is_empty():return {}
	if not _rigid_binding_ready(asset,source,nodes):
		return {}
	for value: Variant in scales.values():
		if not (value is int or value is float) or not is_finite(Runs.f(float(value))) or float(value)<0.0:return {}
	var rest := _rest_tree(asset.nativeAnimation)
	if rest.is_empty():return {}
	if use_current and (not is_same(pose.binding,source) or not is_same(pose.nodes,nodes)):return {}
	var binding:=pose if use_current else Pose.new()
	if not use_current:
		binding.colour_scopes=pose.colour_scopes
		binding.configure(asset.nativeAnimation,source,nodes,{})
	if closed or binding.native_failures>0 or binding.root_part.is_empty():
		if not use_current:binding.close()
		return {}
	var plan: Variant=null
	if (binding.prepared_plan and binding.bulk_evaluation and binding.compiled_controls) or binding.native_context!=null:
		var acquired:=ControllerPlan.acquire(rest)
		if acquired.has("error"):
			if not use_current:binding.close()
			return {}
		plan=acquired.value
	if not use_current:rigid_bindings_prepared+=1
	return {"presenter":get_instance_id(),"pose":binding,"descriptors":descriptors if use_current else _clip_descriptors(asset,scales),"rest":rest,"plan":plan}

# Gob::Reset 0x140053110 runs the new hierarchy at time zero and updates
# scale20 by looking up each retained clip name in the selected Model. It
# keeps all existing runs, their original clip pointer and queued cues.
func retarget_rigid(prepared: Dictionary) -> bool:
	if closed or _retargeting or prepared.get("presenter")!=get_instance_id() or not entry.get("manual_poses",{}).is_empty():return false
	var next_pose: Pose=prepared.get("pose")
	if next_pose==null or next_pose==pose or next_pose.binding.is_empty(): return false
	_retargeting=true
	var native_failures:=next_pose.native_failures
	var bulk_failures:=next_pose.bulk_failures
	var prepared_failures:=next_pose.prepared_failures
	next_pose.apply(prepared.rest,0.0,0.0,1.0,1.0,{},prepared.plan)
	if closed or next_pose.native_failures!=native_failures or next_pose.bulk_failures!=bulk_failures or next_pose.prepared_failures!=prepared_failures:
		_retargeting=false
		return false
	pose=next_pose
	descriptors=prepared.descriptors
	gob.model68=descriptors
	for run: Dictionary in gob.runsE0:
		var matching: Dictionary=descriptors.get(Runs.lower(str(run.clip0.name)),{})
		run.scale20=float(matching.get("tier_scale",1.0))
	_event("GobReset",0)
	_retargeting=false
	return true

static func _rest_tree(metadata: Dictionary) -> Dictionary:
	var parts: Array=metadata.parts
	var nodes: Array[Dictionary]=[]
	for part: Dictionary in parts:
		if not part.get("node") is Dictionary or not part.get("children") is Array:return {}
		var node: Dictionary=part.node.duplicate()
		node.children68=[]
		node.childCount70=part.children.size()
		nodes.append(node)
	for index in parts.size():
		for child: int in parts[index].children:
			if child<=index or child>=nodes.size():return {}
			nodes[index].children68.append(nodes[child])
	return nodes[int(metadata.root)]

static func _rigid_binding_ready(asset: Dictionary, source: Dictionary, nodes: Array) -> bool:
	if not asset.get("nativeAnimation") is Dictionary or not asset.get("clips") is Array:return false
	var metadata: Dictionary=asset.nativeAnimation
	if not metadata.get("parts") is Array or not metadata.get("clips") is Dictionary:return false
	var parts: Array=metadata.parts
	var mapping: Variant=source.get("parts")
	if not (mapping is Array or mapping is PackedInt32Array) or mapping.size()!=parts.size():return false
	if int(metadata.get("root",-1))<0 or int(metadata.root)>=parts.size():return false
	for index in parts.size():
		if not parts[index] is Dictionary or parts[index].get("type") not in ["dummy","trimesh"]:return false
		var bound:=int(mapping[index])
		if bound<0 or bound>=nodes.size() or not is_instance_valid(nodes[bound]) or not nodes[bound] is Node3D:return false
	return true

func diagnose(message: String) -> void:
	if not diagnostics.has(message): diagnostics.append(message)

func play(name: Variant, speed: float, flags: int, time: float) -> bool:
	var bound := gob.has("play_animation")
	if bound and not gob.play_animation.call("" if name == null else str(name), speed, flags, time): return false
	if flags & 256:
		if bound: return true
		diagnose("native motion-run controller provider unavailable")
		return false
	var key := Runs.lower(str(name)) if name != null else ""
	if descriptors.has(key) and not descriptors[key].native.has("root"):
		if bound: return true
		diagnose(str(descriptors[key].native.get("unavailable", "native clip storage unavailable")))
		return false
	return Runs.play(gob, name, speed, flags, time, providers) != 0 or bound

func advance(delta: float) -> void:
	if not _advance_single(delta):
		Runs.advance(gob, delta, providers)
	for message in pose.diagnostics: diagnose(message)

func _advance_single(delta: float) -> bool:
	# A native model's root and periodic hooks are empty. A single fully
	# blended loop has no queue transitions, but still publishes every pose
	# and advances its own period. Wraps stay on the full event path.
	var runs: Array = gob.runsE0
	if runs.size() > 1:
		return false
	if not runs.is_empty():
		var run: Dictionary = runs[0]
		if int(run.flagsC) & ~6 or run.weight18 != 1.0:
			return false
		var clip: Dictionary = run.clip0
		var previous: float = run.time14
		var rate: float = run.speed8
		var step := Runs.f(delta)
		var current := Runs.f(previous + (step if rate == 1.0 else Runs.f(rate * step)))
		if current < 0.0 or current > Runs.f(clip.length90):
			return false
		run.previous10 = previous
		run.time14 = current
		var reverse := int(rate < 0.0)
		_apply(clip, previous, current, 1.0, run.scale20, null, reverse)
		if not clip.events.is_empty():
			_animate_events(clip, previous, current, reverse)
	if gob.get("root90") != null:
		var old := (int(gob.period188) + 32768) % 65536 - 32768
		gob.period188 = (old + 1) % 5
	return true

func _event(name: String, _data: Variant) -> void:
	events.append(name)

func _animate_events(clip: Dictionary, previous: float, time: float, reverse: int) -> void:
	# Same interval/sentinel owner already used by ordinary creature animation.
	for name in event_names(clip.events, previous, time, reverse): _event(name, null)

static func event_names(source: Array, from: float, to: float, flags: int = 0) -> Array:
	from = Runs.f(from); to = Runs.f(to)
	var result: Array = []
	if flags & 2: from = -1e9; to = 1e9; flags &= ~2
	if flags & 1:
		if to > from:
			result.append_array(event_names(source, from, -1e9, flags))
			from = 1e9
		for index in range(source.size() - 1, -1, -1):
			var at := Runs.f(source[index].time)
			if at >= to and from > at: result.append(str(source[index].name))
	else:
		if from > to:
			result.append_array(event_names(source, from, 1e9, flags))
			from = -1e9
		for event in source:
			var at := Runs.f(event.time)
			if to >= at and at > from: result.append(str(event.name))
	return result

func _apply(clip: Dictionary, previous: float, time: float, weight: float, scale_value: float, _motion: Variant, _reverse: int) -> void:
	if clip.native.has("root"):
		var plan: Variant=null
		if pose.prepared_plan and pose.bulk_evaluation and pose.compiled_controls:
			# A pre-switch run can keep the original clip by name while a
			# later run selects a different tier's same-named descriptor.
			if not clip.has(CLIP_PLAN):
				var began:=Time.get_ticks_usec();var acquired:=ControllerPlan.acquire(clip.native.root);var elapsed:=(Time.get_ticks_usec()-began)/1000.0
				pose.plan_requests+=1;pose.plan_prepare_ms+=elapsed;pose.plan_prepare_peak_ms=maxf(pose.plan_prepare_peak_ms,elapsed)
				if Timing.enabled: Timing.record("model_plan_prepare_ms",elapsed);Timing.count("count_model_plan_requests",1)
				if acquired.has("error"):
					pose.plan_prepare_failures+=1;pose.diagnose("model plan preparation failed: "+str(acquired.error));clip[CLIP_PLAN]=null
				else:
					clip[CLIP_PLAN]=acquired.value
					if acquired.hit: pose.plan_hits+=1
					else: pose.plan_builds+=1
			plan=clip[CLIP_PLAN]
		pose.apply(clip.native.root, previous, time, weight, scale_value, entry.manual_poses,plan)
	else:
		diagnose("active native clip has no controller storage")

func close() -> void:
	if closed: return
	closed = true
	var began:=Timing.begin()
	Runs.play(gob, null, 1, 0, 0, providers)
	Timing.finish("rig_close_stop_ms",began); began=Timing.begin()
	events.clear()
	# Parts retain physical dictionaries with child arrays, never parent cycles.
	pose.close()
	entry = {}
	model = {}
	descriptors.clear()
	providers.clear()
	Timing.finish("rig_close_data_ms",began)
