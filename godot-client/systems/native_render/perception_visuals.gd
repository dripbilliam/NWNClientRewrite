extends RefCounted
# Observer-specific presentation latch. Canonical entity/PlayerInfo data stays
# in World. Only one small latch and owned visual ID per observed lifetime.
const Controller=preload("res://systems/native_render/visibility/perception_controller.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
var _world: WeakRef
var _apply: Callable
var _remove: Callable
var _entries: Dictionary={}
var _controlled:=-1
var _closed:=false
var stats:={"observations":0,"applied":0,"removed":0,"unavailable":0,"retired":0}
var _received: Dictionary={}
var _reused_observations:=0

func begin_received(objects: Array,controlled: int) -> void:
	var world: Node=_world.get_ref() if _world!=null else null
	_received={}
	if _closed or not is_instance_valid(world):return
	_received={"world":world,"objects":objects,"controlled":controlled,"phase":"observer","index":0,"keys":_entries.keys(),"candidates":{},"visibility":{}}

func received_step() -> bool:
	if _received.is_empty():return true
	var state: Dictionary=_received;var world: Node=state.world
	if _closed or not is_instance_valid(world):_received={};return true
	var controlled:=int(state.controlled);var index:=int(state.index)
	match str(state.phase):
		"observer":
			if controlled!=_controlled and index<state.keys.size():_retire(int(state.keys[index]));state.index=index+1;return false
			_controlled=controlled;state.phase="retire";state.keys=_entries.keys();state.index=0
		"retire":
			if index<state.keys.size():
				var id:=int(state.keys[index]);state.index=index+1
				if not world.desired.has(id) or not Lifetime.matches(world.desired[id].object,_entries[id].lifetime):_retire(id)
				return false
			var observer: Dictionary=world.desired.get(controlled,{}).get("object",{})
			var visibility: Variant=observer.get("playerState",{}).get("visibility")
			if not visibility is Dictionary:_received={};return true
			if Trace.active: state.trace_observer_life = Lifetime.native_life(observer)
			state.visibility=visibility;state.phase="candidates";state.index=0
		"candidates":
			if index>=state.objects.size():state.phase="apply";state.keys=state.candidates.keys();state.index=0;return false
			var object: Dictionary=state.objects[index];state.index=index+1
			if int(object.get("objectType",-1))==5:state.candidates[int(object.id)]=true
			if int(object.id)==controlled:
				state.phase="visibility";state.visibility_keys=state.visibility.keys();state.visibility_index=0
				if Trace.active: state.trace_expanded = true
		"visibility":
			var offset:=int(state.visibility_index)
			if offset>=state.visibility_keys.size():state.phase="candidates";return false
			state.visibility_index=offset+1
			var text:=str(state.visibility_keys[offset])
			if text.is_valid_int():state.candidates[text.to_int()]=true
		"apply":
			if index>=state.keys.size():_received={};return true
			var id:=int(state.keys[index]);state.index=index+1
			var trace := _trace_candidate(world, controlled, id, state.visibility, state.get("trace_expanded", false),
				state.get("trace_observer_life", -1)) if Trace.active else 0
			_observe_candidate(world,controlled,id,state.visibility)
			if trace: Trace.end(trace, "checked")
	return false

func cancel_received() -> void:_received={}
func configure(world: Node,apply_visual: Callable,remove_visual: Callable) -> void:
	_world=weakref(world);_apply=apply_visual;_remove=remove_visual
func _retire(id: int) -> void:
	var entry: Dictionary=_entries[id]
	if int(entry.effect)>0 and _remove.is_valid():_remove.call(id,int(entry.effect))
	entry.controller.retire();_entries.erase(id);stats.retired+=1
func receive(objects: Array,controlled: int) -> void:
	var world: Node=_world.get_ref() if _world!=null else null
	if _closed or not is_instance_valid(world):return
	if controlled!=_controlled:
		for id in _entries.keys():_retire(int(id))
		_controlled=controlled
	for id in _entries.keys():
		if not world.desired.has(id):
			_retire(int(id))
			continue
		# A removal callback may have changed any later owner, even when
		# this ID is absent from the delta. Always read the live row here.
		var source: Dictionary = world.desired[id].object
		var entry: Dictionary = _entries[id]
		if entry.has("numeric_known") and is_same(entry.numeric_native, source.get("nativeLifetime")) \
				and is_same(entry.numeric_known, source.get("clientKnownLifetime")):
			continue
		if not Lifetime.matches(source, entry.lifetime): _retire(int(id))
	var observer: Dictionary=world.desired.get(controlled,{}).get("object",{})
	var visibility: Variant=observer.get("playerState",{}).get("visibility")
	if not visibility is Dictionary:return # Absent state is not a draw command.
	var candidates: Dictionary={}
	var trace_expanded := false
	var observer_life := Lifetime.native_life(observer) if Trace.active else -1
	for object in objects:
		if int(object.get("objectType",-1))==5:candidates[int(object.id)]=true
		if int(object.id)==controlled:
			if Trace.active: trace_expanded = true
			for key in visibility:
				var text:=str(key)
				if text.is_valid_int():candidates[text.to_int()]=true
	for id in candidates:
		var trace := _trace_candidate(world, controlled, id, visibility, trace_expanded, observer_life) if Trace.active else 0
		_observe_candidate(world,controlled,id,visibility)
		if trace: Trace.end(trace, "checked")

# The observer row expands into checks on other creatures. Retain the
# observer's original identity across callbacks, but resolve each recipient
# when actually visited. An ordinary creature delta may arrive by itself.
func _trace_candidate(world: Node, controlled: int, id: int, visibility: Dictionary, expanded: bool, observer_life: int) -> int:
	var life := Lifetime.native_life(world.desired.get(id, {}).get("object", {}))
	var listed: bool = expanded and (visibility.has(str(id)) or visibility.has(id))
	return Trace.begin("visibility.candidate", id, life, controlled if listed else id, observer_life if listed else life,
		"observer" if listed else "creature", "perception_visuals.gd:_observe_candidate")

func _observe_candidate(world: Node,controlled: int,id: int,visibility: Dictionary) -> void:
	if not world.desired.has(id):return
	var source: Dictionary=world.desired[id].object
	if int(source.get("objectType",-1))!=5:return
	var lifetime: Variant=source.get("nativeLifetime")
	if not (lifetime is int or lifetime is float) or not is_finite(float(lifetime)) or lifetime<0 or lifetime>4294967295 or float(lifetime)!=floor(float(lifetime)):stats.unavailable+=1;return
	# The JSON key takes precedence even when its value is null. This
	# observer cannot be a wire value, so it marks only an absent key.
	if Trace.active:
		Trace.event("visibility.lookup", id, int(lifetime), -1, -1, "", "perception_visuals.gd:_observe_candidate", "string")
	var flags: Variant = visibility.get(str(id), self)
	if is_same(flags, self):
		if Trace.active:
			Trace.event("visibility.lookup", id, int(lifetime), -1, -1, "", "perception_visuals.gd:_observe_candidate", "number")
		flags = visibility.get(id)
	if flags==null:return
	if not _entries.has(id):
		var token:=Lifetime.token(source)
		var created := {"controller":Controller.new(),"lifetime":token,"scope_lifetime":str(token),"effect":0}
		# Only record exact numeric carriers already validated by token().
		# Aliases, missing/invalid values and any type change retain the
		# original normalized lifetime comparison on every subsequent scan.
		if token[0][1] and token[1][1] and source.has("clientKnownLifetime") and source.clientKnownLifetime <= 9007199254740991:
			created.numeric_native = lifetime
			created.numeric_known = source.clientKnownLifetime
		_entries[id] = created
	var entry: Dictionary=_entries[id]
	var world_id:=world.get_instance_id()
	var generation: Variant=world.generation
	var area: Variant=world.area_id
	var accepted: Variant=entry.get("accepted")
	# Matching validated flags on the same controller scope are idempotent.
	# Test scalar values because the input Array can be changed in place.
	if (accepted!=null and accepted.world==world_id and accepted.controlled==controlled
			and is_same(accepted.generation,generation) and is_same(accepted.area,area)
			and flags is Array and flags.size()==3
			and is_same(accepted.flags[0],flags[0]) and is_same(accepted.flags[1],flags[1]) and is_same(accepted.flags[2],flags[2])):
		stats.observations+=1
		_reused_observations+=1
		if Trace.active: Trace.event("visibility.flags", id, int(lifetime), -1, -1, "", "perception_visuals.gd:_observe_candidate", "unchanged")
		return
	var scope:={"connection_epoch":"%s/observer/%s"%[world_id,controlled],"area_generation":generation,"area_id":area,"object_id":id,"entity_lifetime":entry.scope_lifetime}
	var transition: Dictionary=entry.controller.observe(scope,flags);stats.observations+=1
	if Trace.active:
		Trace.event("visibility.flags", id, int(lifetime), -1, -1, str(transition.action.kind) if transition.available else "",
			"perception_visuals.gd:_observe_candidate", "changed" if transition.available else "rejected")
	if not transition.available:stats.unavailable+=1;return
	# The controller has already committed its latch. Publish this witness
	# before invoking effect callbacks, which can re-enter observation.
	entry.accepted={"world":world_id,"controlled":controlled,"generation":generation,"area":area,"flags":flags.duplicate()}
	match str(transition.action.kind):
		"apply6":
			entry.effect=int(_apply.call(id,int(lifetime),6)) if _apply.is_valid() else 0
			stats.applied+=1
		"remove6":
			if entry.effect>0 and _remove.is_valid():_remove.call(id,int(entry.effect))
			entry.effect=0;stats.removed+=1
func snapshot() -> Dictionary:
	return {"closed":_closed,"observer":_controlled,"entries":_entries.size(),"stats":stats.duplicate(),"reused_observations":_reused_observations,"input":"received PlayerInfo.visibility only; creature-update triple has distinct packing","fade_policy":"No guessed reveal/LOS fade triggered"}
func close() -> void:
	if _closed:return
	cancel_received()
	for id in _entries.keys():_retire(int(id))
	_closed=true;_world=null;_apply=Callable();_remove=Callable()
