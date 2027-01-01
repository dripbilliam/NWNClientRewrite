extends Node
const Combat=preload("res://systems/combat_animation.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")
static var profile_base := OS.get_cmdline_user_args().has("--rig-base-profile") or OS.get_cmdline_user_args().has("--rig-body-profile")
const AnimationLookup=preload("res://systems/native_data/animation_lookup.gd")
const Facade=preload("res://systems/native_render/combat_rigs.gd")
const Actor=preload("res://systems/native_data/combat_actor.gd")
const EntityLifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
var stock_admissions: Dictionary = {}
var engine:=Combat.new()
var rigs
var pivots: Dictionary={}
var pending: Array=[]
var last_serial:=-1
var attack_audio_ready: Callable
var closed:=false
var stats:={"received":0,"delivered":0,"stale":0,"overflow":0,"model_replacements":0}
func _ready() -> void:
	rigs=Facade.new(); add_child(rigs); engine.configure(rigs,pivots,true)
	if profile_base: engine.base_profile = FrameProfile
func sync(id: int,object: Dictionary,instance) -> void:
	if closed or not is_instance_valid(instance) or not instance.has_meta("native_combat_actor"): return
	var metadata: Dictionary=instance.get_meta("native_combat_actor").duplicate(true); Actor.refresh(metadata,object,engine.actors.get(id,{}))
	var model_changed: bool = rigs.targets.get(id) != instance.rigs
	if model_changed:
		_remember_stock_numeric_pose(id)
		if rigs.targets.has(id): stats.model_replacements+=1
		engine.states.erase(id); rigs.attach(id,instance.rigs)
	if engine.actors.has(id) and int(engine.actors[id].lifetime)!=int(metadata.lifetime): engine.states.erase(id)
	if instance.rigs.get("stock_creature_pose") == true:
		var admission := _stock_admission(id, object, model_changed, instance.rigs.get_instance_id())
		if not admission.is_empty(): metadata.stock_admission = admission
	sync_animation_replacements(id, object.get("replicated", {}))
	pivots[id]=instance; engine.actors[id]=metadata

func sync_animation_replacements(id: int, state: Dictionary) -> void:
	var rows: Variant = state.get("animationReplacements")
	if not rows is Array or not rigs.entities.has(id):
		return
	var entry: Dictionary = rigs.entities[id]
	if entry.get("animation_replacement_source") == rows:
		return
	entry.animation_replacement_source = rows.duplicate(true)
	var names := AnimationLookup.replacement_names(rows)
	if names.is_empty():
		entry.erase("animation_replacements")
	else:
		entry.animation_replacements = names

func _stock_admission(id: int, object: Dictionary, model_changed: bool, rig_identity: int) -> Dictionary:
	var row: Variant = object.get("nativeAddAnimation")
	if not row is Dictionary or int(object.objectType) != 5:
		return {}
	var word: Variant = row.get("word")
	var sequence: Variant = row.get("sequence")
	if not _unsigned_integer(word, 0xffff) or not _unsigned_integer(sequence, 0x1fffffffffffff) or sequence == 0:
		return {}
	var scope := EntityLifetime.token(object)
	if not scope[0][1] or not scope[1][1]:
		return {}
	var received: Dictionary = stock_admissions.get(id, {})
	if received.get("scope") != scope or int(received.get("sequence", 0)) < int(sequence):
		var admitted_word := int(word) if Combat.category(5, int(word)) != 0 else 0
		received = {"scope": scope, "sequence": int(sequence), "word": admitted_word,
			"appearance_sequence": 0, "appearance_applied": false, "appearance_cue": -1, "immediate_set": false}
		stock_admissions[id] = received
	if int(received.sequence) != int(sequence):
		return {}
	var appearance: Variant = row.get("fullBodyAppearance")
	if model_changed:
		var prior: Dictionary = received.get("numeric_before_rebuild", {})
		received.erase("numeric_before_rebuild")
		received.erase("appearance_numeric")
		received.appearance_cue = -1
		var appearance_sequence: Variant = appearance.get("sequence") if appearance is Dictionary else null
		# Only consume a new receipt at publication of the rebuilt physical actor.
		if _unsigned_integer(appearance_sequence, 0x1fffffffffffff) and int(appearance_sequence) > int(received.appearance_sequence):
			if not prior.is_empty() and int(appearance_sequence) == prior.appearance_sequence + 1 \
					and rig_identity != prior.rig_identity:
				received.appearance_numeric = prior
			received.appearance_sequence = int(appearance_sequence)
			received.appearance_applied = true
			if received.immediate_set and not received.has("appearance_numeric"):
				received.word = 0
				received.immediate_set = false
			else:
				received.appearance_cue = int(Combat.APPEARANCE_CUES.get(int(received.word), -1))
	return received

static func _unsigned_integer(value: Variant, maximum: int) -> bool:
	return (value is float or value is int) and value >= 0 and value <= maximum and value == floorf(float(value))
func sync_motion_fields(id: int, state: Dictionary) -> void:
	if closed or not engine.actors.has(id): return
	sync_animation_replacements(id, state)
	var actor: Dictionary = engine.actors[id]
	actor.facingTarget = state.get("facingTarget", 0x7f000000)
	actor.animationSpeed = state.get("animationSpeed", 1.0)
	actor.base = state.get("animation", 0)

func _remember_stock_numeric_pose(id: int) -> void:
	var admission: Dictionary = stock_admissions.get(id, {})
	var state: Dictionary = engine.states.get(id, {})
	var target: Variant = rigs.targets.get(id) if is_instance_valid(rigs) else null
	if admission.is_empty() or state.is_empty() or not is_instance_valid(target):
		return
	if int(state.observed) < 0 or Combat.category(5, int(state.base)) != 1:
		return
	# The model being replaced may be disconnected before its prepared
	# successor arrives. Keep only the two numeric words and their scope.
	admission.numeric_before_rebuild = {
		"rig_identity": target.get_instance_id(), "appearance_sequence": int(admission.appearance_sequence),
		"base": int(state.base), "current": int(state.visual), "observed": int(state.observed),
	}

func forget(id: int,removed: bool=false) -> void:
	if not removed: _remember_stock_numeric_pose(id)
	if is_instance_valid(rigs): rigs.forget(id)
	pivots.erase(id); engine.actors.erase(id); engine.states.erase(id)
	engine.pending=engine.pending.filter(func(entry):return int(entry.row.id)!=id)
	if removed:
		stock_admissions.erase(id)
		pending=pending.filter(func(entry):return int(entry.row.id)!=id)
func receive(message: Dictionary) -> void:
	if closed: return
	var serial:=int(message.get("serial",-1))
	if serial<=last_serial: stats.stale+=message.get("events",[]).size(); return
	last_serial=serial
	for row in message.get("events",[]):
		if row.get("action","") not in ["cast-animation","attack-animation","whirlwind-reaction","whirlwind-cue"]: continue
		if pending.size()>=512: stats.overflow+=1; continue
		pending.append({"row":row.duplicate(true),"received":Time.get_ticks_msec()}); stats.received+=1
func base_frame(id: int,animation: int,speed: float,remaining_path: Variant=null,combat_mode: Variant=null,gait: Dictionary=Combat.NO_GAIT,path_tick_finished: bool=false,idle_source: Variant=null,revision: int=-1) -> void:
	if closed: return
	var began := FrameProfile.begin() if profile_base else 0
	# A just-received cue is still owned here until update hands it off.
	if combat_mode!=null and not pending.is_empty() and (animation==9 or Combat.resting_stance(animation,combat_mode)!=animation):
		if pending.any(func(entry): return int(entry.row.id)==id): combat_mode=null
	engine.base_frame(id,animation,speed,remaining_path,true,combat_mode,gait,path_tick_finished,
			idle_source if pending.is_empty() else null,revision)
	if began > 0:
		FrameProfile.finish("rig_base_observe_ms", began)
		FrameProfile.count("count_rig_base_observations", 1)
		if speed == 0.0: FrameProfile.count("count_rig_base_zero_rates", 1)
func visual_animation(id: int,fallback: int) -> int:
	return int(engine.states[id].visual) if not closed and engine.states.has(id) else fallback
func movement_cue(id: int,request: Dictionary) -> bool:
	# Received server attack/cast work has priority over a local movement cue.
	if closed or pending.any(func(entry):return int(entry.row.id)==id) or engine.pending.any(func(entry):return int(entry.row.id)==id): return false
	return engine.movement_cue(id,request)
func update(delta: float,desired: Dictionary) -> void:
	if closed: return
	if not pending.is_empty():
		var waiting: Array=[]; var ready: Array=[]; var now:=Time.get_ticks_msec()
		for entry in pending:
			var row: Dictionary=entry.row; var id:=int(row.id); var lifetime:=int(row.lifetime)
			if not desired.has(id): waiting.append(entry); continue
			var current:=int(desired[id].object.get("nativeLifetime",0))
			if current<lifetime: waiting.append(entry); continue
			if current!=lifetime: stats.stale+=1; continue
			# Attack sound selection shares the attack's cosmetic random stream.
			# Admit both together once the area tables have completed.
			if row.action in ["attack-animation", "whirlwind-reaction"] \
					and attack_audio_ready.is_valid() and not attack_audio_ready.call():
				waiting.append(entry)
				continue
			# The sound and caption are attached to a live replicated source and do
			# not wait for the source's animation rig to finish publishing.
			if row.action!="whirlwind-cue" and (not engine.actors.has(id) or not rigs.targets.has(id) or int(engine.actors[id].lifetime)!=current): waiting.append(entry); continue
			row.ageMs=int(row.get("ageMs",0))+maxi(0,now-int(entry.received)); ready.append(row); stats.delivered+=1
		pending=waiting
		if not ready.is_empty(): engine.receive({"kind":"combat-events","events":ready})
	engine.update(delta)
func snapshot() -> Dictionary:
	var result:=engine.snapshot(); result.delivery=stats.duplicate(); result.pending_delivery=pending.size(); return result
func close() -> void:
	if closed: return
	closed=true; engine.reset(); pending.clear(); pivots.clear(); stock_admissions.clear()
	attack_audio_ready = Callable()
	if is_instance_valid(rigs): rigs.close()
func _exit_tree() -> void: close()
