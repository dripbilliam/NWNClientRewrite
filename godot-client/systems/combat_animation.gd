extends RefCounted

signal presentation_event(value: Dictionary)
signal attack_sound_requested(id: int, record: Dictionary, phase: int, source_animation: int, target_animation: int)
signal whirlwind_cue(row: Dictionary)
const Queue = preload("res://systems/animation_queue.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const AnimationLookup = preload("res://systems/native_data/animation_lookup.gd")
const Selector = preload("res://systems/attack_animation.gd")
const MovementCue=preload("res://systems/native_data/movement_cue.gd")
const RELEASE = {17: 250, 18: 251, 19: 252, 20: 253, 61: 261}
const APPEARANCE_CUES := {63: 267, 95: 273}
const NO_GAIT := {}
const BASE_LOOP_KEYS := ["0", "1", "2", "3", "4"]
const EMPTY_MODELS := []
const GAITS = [2, 3, 4, 78, 79, 84, 85, 86, 87]
const MOVING_MELEE_CLIPS := {
	1: "nwslasho", 2: "nwslasho", 3: "1hslasho", 4: "1hslasho",
	5: "2wslasho", 6: "2hslasho", 7: "plslasho", 8: "plslasho",
}
const INVALID_TARGET := 0x7f000000
const OWNED_PIVOT_YAW := &"_owned_combat_pivot_yaw"
var rigs
var _can_check_playback := false
# Only the presentation facade installs this optional frame recorder.
var base_profile
var _owns_actor_metadata := false
var _direct_base := false
var pivots: Dictionary = {}
var actors: Dictionary = {}
var states: Dictionary = {}
var selector = Selector.new()
var last_ms := 0
var record_identity := 0
var pending: Array = []
var events: Array = []
var failures: Array = []
var failed: Dictionary = {}
var stats := {"casts": 0, "attacks": 0, "hits": 0, "plays": 0, "reactions": 0, "retired": 0,"movement_cues":0}
var clock_ms: Callable

func now() -> int:
	return int(clock_ms.call()) if clock_ms.is_valid() else Time.get_ticks_msec()

static func category(type: int, animation: int) -> int:
	type &= 255
	animation &= 65535
	if type == 5:
		return int(animation <= 33 and (0x3400181e3 >> animation) & 1 or animation >= 36 and animation <= 98 and (0x6e0000000de1083d >> (animation - 36)) & 1 or animation >= 101 and animation <= 170 or animation >= 250 and animation <= 253 or animation == 261)
	if type == 10:
		return int(animation <= 51 and (0xc000000400001 >> animation) & 1 or animation == 72)
	if type == 9:
		return int(animation >= 72 and animation <= 76 or animation == 0)
	return 0

static func base_loop(type: int,animation: int) -> bool:
	# Animation category is an action-queue classification, not a loop flag.
	# A repeated locomotion observation must retain its initial looping gait.
	if type == 5 and (animation == 0 or animation == 1): return true
	return type==5 and (animation&65535) in GAITS or category(type,animation)==1

static func clock(ms: int) -> Dictionary:
	# Leave a whole day before this engine's epoch for deferred loading cues.
	return {"day": 1 + int(ms / 7200000), "time": posmod(ms, 7200000)}

func configure(value, roots: Dictionary, owns_actor_metadata: bool = false) -> void:
	reset()
	rigs = value
	_can_check_playback = is_instance_valid(rigs) and rigs.has_method("has_current_playback")
	_owns_actor_metadata = owns_actor_metadata
	const Facade := preload("res://systems/native_render/combat_rigs.gd")
	_direct_base = owns_actor_metadata and get_script().get_base_script() == null \
			and is_instance_valid(rigs) and rigs.get_script() == Facade
	pivots = roots
	last_ms = now()
	if is_instance_valid(rigs) and not rigs.animation_event.is_connected(model_event):
		rigs.animation_event.connect(model_event)
	selector.actors = actors
	selector.state = states

func reset() -> void:
	if is_instance_valid(rigs) and rigs.animation_event.is_connected(model_event):
		rigs.animation_event.disconnect(model_event)
	rigs = null
	_can_check_playback = false
	_owns_actor_metadata = false
	_direct_base = false
	pivots = {}
	actors.clear()
	states.clear()
	pending.clear()
	failed.clear()
	events.clear()
	failures.clear()
	record_identity = 0
	selector.random_state = 1
	selector.draws = 0
	for key in stats:
		stats[key] = 0

func event(kind: String, id: int, values: Dictionary = {}) -> void:
	var row := {"kind": kind, "id": id, "atMs": now()}
	row.merge(values)
	events.append(row)
	if events.size() > 180:
		events.pop_front()
	presentation_event.emit(row)

func failure(id: int, reason: String) -> void:
	var key := "%s:%s" % [id, reason]
	if not failed.has(key):
		failed[key] = true
		failures.append(key)
		if failures.size() > 100:
			failures.pop_front()

const EMPTY_ACTOR := {}
func ensure(id: int) -> Dictionary:
	var actor: Dictionary = actors.get(id, EMPTY_ACTOR)
	if is_same(actor, EMPTY_ACTOR) or not is_instance_valid(rigs):
		return {}
	var rig_entries: Dictionary = rigs.entities
	var model: Dictionary = rig_entries.get(id, EMPTY_ACTOR)
	if is_same(model, EMPTY_ACTOR):
		return {}
	var root: Variant = model.root
	if not is_instance_valid(root):
		return {}
	var identity: int = root.get_instance_id()
	var lifetime: Variant = actor.lifetime
	var state: Variant = states.get(id)
	if state != null and (int(state.model_identity) != identity or int(state.lifetime) != int(lifetime)):
		states.erase(id)
		stats.retired += 1
		state = null
	if state == null:
		var context: Dictionary = model.context.duplicate(true)
		if int(actor.objectType) == 5 and context.is_empty():
			failure(id, "Original animation context is unavailable")
			return {}
		state = {"model_identity": identity, "lifetime": lifetime, "context": context, "side": 0, "observed": -1, "base": 0, "visual": 0, "speed": 1.0, "queue": Queue.new(), "current": {}, "pending": null, "action": null}
		states[id] = state
	# Each received actor row can replace the old Dictionary. Keep the
	# selector and queue on the exact live context, including later cue edits.
	if not is_same(actor.get("context"), state.context):
		actor["context"] = state.context
	return state

func receive(message: Dictionary) -> void:
	if message.kind == "combat-actors":
		var alive := {}
		for row in message.actors:
			var id := int(row.id)
			if actors.has(id) and int(actors[id].lifetime) != int(row.lifetime):
				states.erase(id)
			actors[id] = row.duplicate(true)
			alive[id] = true
		for id in actors.keys():
			if not alive.has(id):
				actors.erase(id)
				states.erase(id)
	else:
		for row in message.events:
			if pending.size() < 512:
				pending.append({"row": row, "received": now()})

func _publish_pivot_pose(id: Variant) -> void:
	if not pivots.has(id):
		return
	var pivot: Variant = pivots[id]
	var actor: Dictionary = actors[id]
	actor.position = pivot.global_position
	var yaw: float = pivot.rotation.y
	# Retain both live reads at their existing cue boundaries. The canonical
	# presentation owns this actor Dictionary and replaces it on sync.
	if _owns_actor_metadata and yaw != 0.0 and actor.get(OWNED_PIVOT_YAW) == yaw:
		return
	actor.orientation = Vector3(-yaw, 0, -1.0) if yaw == 0.0 else Vector3(-sin(yaw), 0, -cos(yaw))
	if _owns_actor_metadata:
		# Recompute zero in either sign, and never admit a nonfinite cache hit.
		actor[OWNED_PIVOT_YAW] = yaw if is_finite(yaw) else NAN

func base_frame(id: int, animation: int, speed: float = 1.0, remaining_path: Variant = null, observes_motion: bool = false, combat_mode: Variant = null, gait: Dictionary = NO_GAIT, path_tick_finished: bool = false, idle_source: Variant = null, revision: int = -1) -> void:
	var work := Trace.begin("animation.ensure", id, -1, -1, -1, "", "combat_animation.gd:base_frame") if Trace.active else 0
	var s := ensure(id)
	if work: Trace.end(work, "missing" if s.is_empty() else "ready")
	if s.is_empty():
		if is_instance_valid(rigs):
			if animation != 9:
				rigs.set_animation(id, int(RELEASE.get(animation, animation)), speed)
		return
	if observes_motion:
		_record_motion_path(s, remaining_path)
		if path_tick_finished:
			s.pathTickFinished = true
	if (animation == 0 or animation == 1 or animation == 9) and remaining_path is bool and not remaining_path:
		if combat_mode != null and int(actors[id].objectType) == 5 and _valid_combat_mode(combat_mode):
			var base := int(s.base) if animation == 9 else animation
			var stance := _resting_stance_validated(base, int(combat_mode))
			if s.pending == null and s.queue.entries.is_empty():
				s.erase("resting_stance_recheck")
				# The wire can retain the attack marker after its cues drain.
				if animation != 9 or stance != base: animation = stance
			elif stance in [0, 1] and (int(s.visual) != stance or int(s.base) != stance):
				# A future queued record cannot keep the current idle Gob in
				# combat-ready. Reconcile after the due-cue decision instead.
				s.resting_stance_recheck = stance
			else:
				s.erase("resting_stance_recheck")
	elif s.has("resting_stance_recheck"):
		s.erase("resting_stance_recheck")
	# Only the built-in actor has a plain transform read. A substitute
	# pivot, rate provider or admission cue may reenter before playback.
	const Actor := preload("res://systems/native_render/actor_instance.gd")
	var pivot: Variant = pivots.get(id)
	var direct: bool = _direct_base and speed > 0.0 and base_profile == null and pivot is Node3D and pivot.get_script() == Actor
	work = Trace.begin("animation.pivot", id, -1, -1, -1, "", "combat_animation.gd:base_frame") if Trace.active else 0
	_publish_pivot_pose(id)
	if work: Trace.end(work, "checked")
	# Read the current admission after pivot publication. Ordinary observations
	# carry a spent receipt, with no appearance cue or numeric pose to replay.
	var receipt: Dictionary = actors[id].get("stock_admission", EMPTY_ACTOR)
	if not is_same(receipt, EMPTY_ACTOR):
		var cue := int(receipt.appearance_cue)
		if cue >= 0 or receipt.has("appearance_numeric"):
			direct = false
			if _prime_appearance(id, s, animation, speed, gait, receipt, cue):
				return
	var gait_animation := animation
	var gait_start := 0.0
	if not gait.is_empty():
		gait_animation = int(gait.get("animation", animation))
		gait_start = float(gait.get("start_seconds", 0.0))
		# Retain the incoming rate for Parts, which reverses garments
		# before zero substitution. Other gait providers expect unit speed.
		if speed == 0.0 and not _uses_body_rate(id): speed = 1.0
	if int(s.observed) == animation:
		if animation >= 2 and gait.is_empty() and animation in GAITS and s.has("motionPathActive") and not s.motionPathActive:
			return
		if s.current.is_empty() and s.queue.entries.is_empty() and animation != 9 and not RELEASE.has(animation):
			var kind := int(actors[id].objectType)
			var loop := true if kind == 5 and animation >= 0 and animation <= 4 else base_loop(kind, animation)
			var loop_map: Dictionary = rigs.entities[id].loop_map
			if not loop_map.is_empty():
				var key: String = BASE_LOOP_KEYS[animation] if animation >= 0 and animation < BASE_LOOP_KEYS.size() else str(animation)
				var rule: Variant = loop_map.get(key)
				# A null rule uses the base behavior, like an absent rule.
				if rule != null:
					loop = bool(rule)
			# A bound ModelRigs always defers repeat eligibility to CX. No
			# callback separated this request from the initial ensure().
			const Facade := preload("res://systems/native_render/combat_rigs.gd")
			if direct and rigs.get_script() == Facade:
				var target: Variant = rigs.targets.get(id)
				if is_instance_valid(target) and target.get_script() == Facade.ModelRigs and target.alloy_actor_bound(id):
					# The live gait already resolved this following primary on its
					# current side. Only the direct path has had no intervening
					# callbacks. Do not reuse a result on a side or owner change.
					var measured: bool = not gait.is_empty() and gait.get("primary_binding", -1) == target.gait_binding(id) \
							and target.entities[id].side == int(s.context.get("fieldE0", 0))
					if measured and Trace.active:
						Trace.event("animation.clip_reuse", id, int(s.lifetime), -1, -1, str(gait_animation),
								"combat_animation.gd:base_frame", "primary")
					# The original creature tick can finish steady idle without a new
					# SetBaseAnimation. Never cancel an explicit playback or cue.
					if idle_source != null and animation == 0 and gait.is_empty() and loop and speed == 1.0 \
							and remaining_path is bool and not remaining_path and not path_tick_finished \
							and s.base == 0 and s.visual == 0 and s.speed == speed and s.pending == null \
							and s.action == null and pending.is_empty() and not s.has("resting_stance_recheck") \
							and int(receipt.get("word", 0)) == 0 and not receipt.get("immediate_set", false):
						var side := int(s.context.get("fieldE0", 0))
						if target.retains_idle(id, idle_source, revision, side):
							if Trace.active: Trace.event("animation.idle_retained", id, int(s.lifetime), -1, -1, "pause1",
									"combat_animation.gd:base_frame", "active")
							return
						var writer: int = target.playback_writer
						if _play_ensured(s, id, animation, speed, loop, false, 0.0, false, false):
							target.remember_idle(id, idle_source, revision, side, writer)
						return
					_play_ensured(s, id, gait_animation, speed, loop, false, gait_start, false, false, measured)
					return
			# CNWCAnimBase::PlayAnimation 0x140966bfa–c01 resolves either
			# sign of zero to 1. Compare the rate the active body will receive.
			# An outstanding immediate admission still needs the actual call.
			var effective_speed := speed
			if speed == 0.0 and _uses_body_rate(id):
				var admission: Variant = actors[id].get("stock_admission")
				if admission == null or int(admission.word) <= 0 or APPEARANCE_CUES.has(int(admission.word)):
					effective_speed = 1.0
			# The playback owner can prove this request would have no effect
			# even after an external player write or a follower replacement.
			if _can_check_playback and int(s.visual) == gait_animation and float(s.speed) == effective_speed and rigs.has_current_playback(id, gait_animation, speed, loop, int(s.context.get("fieldE0", 0))):
				if Trace.active: Trace.event("animation.playback", id, int(s.lifetime), -1, -1, str(gait_animation), "combat_animation.gd:base_frame", "skipped")
				if base_profile != null: base_profile.count("count_rig_base_reused", 1)
				return
			if base_profile == null:
				play(id, gait_animation, speed, loop, false, gait_start)
			else:
				var began: int = base_profile.begin()
				var accepted := play(id, gait_animation, speed, loop, false, gait_start)
				base_profile.finish("rig_base_repeat_play_ms", began)
				base_profile.count("count_rig_base_repeat_plays", 1)
				if accepted: base_profile.count("count_rig_base_repeat_accepted", 1)
		return
	var previous_base := int(s.base)
	var had_base: bool = int(s.observed) >= 0
	s.observed = animation
	if RELEASE.has(animation):
		cast_base(id,s,animation)
		return
	if animation == 9:
		return
	# SetBaseAnimation764300 retains its independent+64 resting owner for
	# locomotion. The current gait is visual+5c, never a replacement rest base.
	if animation not in GAITS:
		s.base = animation
		if had_base and previous_base != animation and int(actors[id].objectType) == 5:
			# Stock clears pending finite requests for a new looping base.
			# Idle and ready changes retain the queued action.
			if category(5, animation) == 1 and not (previous_base in [0, 1] and animation in [0, 1]):
				s.queue.clear()
			if _queue_base_pose_transition(id, s, previous_base, animation, speed):
				# Stock latches the new looping base but leaves an active
				# finite clip and its timer in charge until it completes.
				if s.current.is_empty() or int(s.current.remaining) <= 0:
					s.current = {}
					play(id, animation, speed if speed > 0.0 else 1.0, true, false)
				return
			s.queue.discard_base_pose_transition()
	if animation in GAITS or animation in [5, 6, 7, 8, 24, 25]:
		s.queue.clear()
		s.current = {}
		play(id, gait_animation, speed, bool(rigs.entities[id].loop_map.get(str(animation), true)), false, gait_start)
		return
	if s.pending != null and animation in [0, 1]:
		s.visual = animation
		_resume_deferred_attack(id,s)
		return
	if s.current.is_empty() and s.queue.entries.is_empty():
		play(id, animation, speed, base_loop(int(actors[id].objectType),animation), false)

func _prime_appearance(id: int, state: Dictionary, animation: int, speed: float, gait: Dictionary,
		admission: Dictionary, code: int) -> bool:
	var actor: Dictionary = actors[id]
	# A rebuilt body can carry a numeric pose even without an appearance cue.
	var prior: Dictionary = admission.get("appearance_numeric", {})
	admission.erase("appearance_numeric")
	var same_observation := not prior.is_empty() and animation == int(prior.observed) and int(gait.get("animation", animation)) == animation and float(gait.get("start_seconds", 0.0)) == 0.0
	if code < 0:
		if same_observation and _reprime_body_animation(id, state, admission, prior, animation, speed):
			return true
		if not prior.is_empty() and admission.immediate_set:
			# Any newer motion request still owns the new body.
			admission.word = 0
			admission.immediate_set = false
		return false
	admission.appearance_cue = -1
	var rate := float(actor.get("animationSpeed", 1.0))
	if not is_finite(rate) or rate <= 0.0:
		return false
	var side := int(state.context.get("fieldE0", 0))
	var length: float = rigs.clip_length(id, code, side)
	var cue := MovementCue.build({"animation": code}, length, rate)
	if length <= 0.0 or cue.has("error"):
		return false
	cue.side = side
	# SetAppearance first requests 267/273 at full weight, then puts that
	# same authored clip in the finite queue. The next tick restores the
	# saved base before taking the queued appearance clip.
	if not state.queue.insert(cue, clock(now())):
		return false
	if same_observation:
		state.base = int(prior.base)
	elif animation != 9 and animation not in GAITS:
		state.base = int(RELEASE.get(animation, animation))
	state.observed = animation
	play(id, code, rate, true, false, 0.0, true)
	state.current = {"remaining": -1}
	return true

func _reprime_body_animation(id: int, state: Dictionary, admission: Dictionary, prior: Dictionary, animation: int, speed: float) -> bool:
	var rate := 1.0 if speed == 0.0 and not _uses_body_rate(id) else speed
	var base := int(prior.base)
	var current := int(prior.current)
	var selected := current if category(5, current) == 1 or current in GAITS else base
	var immediate := int(admission.word) > 0 and not APPEARANCE_CUES.has(int(admission.word))
	# SetAppearance restores +0x64, requests that base first, then chooses
	# the saved +0x5c or base for the final request. Both start at time zero.
	var base_played := play(id, base, rate, base_loop(5, base), false, 0.0, immediate)
	var selected_played := play(id, selected, rate, base_loop(5, selected), false, 0.0, immediate)
	# The native +0x440/+0x444 latch is cleared at the appearance tail.
	if admission.immediate_set or immediate and (base_played or selected_played):
		admission.word = 0
		admission.immediate_set = false
	if not selected_played:
		return false
	state.base = base
	state.observed = animation
	return true

static func base_pose_transition(previous: int, requested: int) -> int:
	if previous == requested or category(5, requested) == 0:
		return -1
	# SetBaseAnimation 0x140765013–0x140765209 can select a later
	# special action. Leave those requests with their presentation owner.
	if previous in [5, 6, 7, 8, 22, 73, 75] or requested in [5, 6, 7, 8, 22, 30, 38, 39, 40, 41, 62, 63, 73, 75, 94, 95]:
		return -1
	# The last seating writes at 0x140764ff4–0x140765011 cover both
	# meditation and worship. The outgoing kneel wins when both match.
	if previous in [32, 33]:
		return 238
	if requested in [32, 33]:
		return 237
	# SetBaseAnimation writes the custom-loop requests after chair/floor
	# and in ascending base order. The later base wins when both apply.
	var enter := _custom_loop_start(requested)
	var leave := _custom_loop_start(previous)
	if leave > enter:
		return leave + 1
	if enter >= 0:
		return enter
	# Floor follows chair in stock, while an outgoing pose wins within
	# each pair of writes at 0x1407647a3–0x1407647d5.
	if previous == 47:
		return 212
	if requested == 47:
		return 211
	if previous == 36:
		return 240
	if requested == 36:
		return 239
	# Get Low and Get Mid are the first authored writes in SetBaseAnimation.
	if previous == 60:
		return 258
	if requested == 60:
		return 257
	if previous == 59:
		return 256
	if requested == 59:
		return 255
	return -1

static func _custom_loop_start(base: int) -> int:
	if base in [97, 98]:
		return 282 + 2 * (base - 97)
	if base >= 101 and base <= 170:
		return 286 + 2 * (base - 101)
	return -1

func _queue_base_pose_transition(id: int, state: Dictionary, previous: int, requested: int, speed: float) -> bool:
	var code := base_pose_transition(previous, requested)
	if code < 0 or not is_finite(speed): return false
	var side := int(state.context.get("fieldE0", 0))
	var clip_ms := Queue.f(Queue.f(rigs.clip_length(id, code, side)) * 1000.0)
	if not is_finite(clip_ms) or clip_ms < 0.0: return false
	# 0x1407fcbb0 uses authored length for a zero rate and otherwise
	# divides by its absolute value before narrowing to integer milliseconds.
	# The body renderer applies the direction for the specific clip code.
	var magnitude := absf(Queue.f(speed))
	if not is_finite(magnitude): return false
	var duration := Queue.f(clip_ms / magnitude) if magnitude > 0.0 else clip_ms
	if not is_finite(duration) or duration >= 4294967296.0: return false
	# The stock length wrapper returns zero for an absent clip. Keep the
	# numeric request queued so the logical transition still occurs.
	return state.queue.insert({"animation": code, "duration": int(duration),
		"speed": magnitude if magnitude > 0.0 else 1.0, "record": null, "side": side,
		"base_pose_transition": true}, clock(now()))

static func resting_stance(animation: int, combat_mode: Variant) -> int:
	# Stock creature tick 1407fcd70 reads +0x37e, the field8D6 update byte.
	# An omitted or malformed byte provides no authority to change stance.
	if not _valid_combat_mode(combat_mode):
		return animation
	return _resting_stance_validated(animation, int(combat_mode))

static func _resting_stance_validated(animation: int, combat_mode: int) -> int:
	if animation != 0 and animation != 1: return animation
	return 1 if combat_mode == 2 or combat_mode == 3 or combat_mode == 14 else 0

static func _valid_combat_mode(value: Variant) -> bool:
	if value is int: return value >= 0 and value <= 255
	return value is float and value >= 0 and value <= 255 and value == floorf(float(value))

func motion_frame(id: int,remaining_path: Variant) -> void:
	var s:=ensure(id)
	if s.is_empty(): return
	_record_motion_path(s, remaining_path)

func _record_motion_path(s: Dictionary, remaining_path: Variant) -> void:
	if remaining_path is bool:
		if not is_same(s.get("motionPathActive"), remaining_path):
			s.motionPathActive = remaining_path
	else:
		s.erase("motionPathActive")

func finish_locomotion(id: int,s: Dictionary) -> void:
	# Original7fcd70 restores GetBaseAnimation before queue lookup when the
	# current visual is a gait with no remaining path. Received attack handling
	# happens first, so deferred moving-melee records retain their owner.
	if not s.has("motionPathActive") or s.motionPathActive or int(s.visual) not in GAITS: return
	var base:=int(s.base)
	if not play(id,base,float(actors[id].get("animationSpeed",1.0)),bool(rigs.entities[id].loop_map.get(str(base),base_loop(int(actors[id].objectType),base))),false): return
	_resume_deferred_attack(id,s)

func _resume_deferred_attack(id: int,s: Dictionary) -> void:
	if s.pending==null: return
	var record: Dictionary=s.pending
	s.pending=null
	attack(id,record)

func cast_base(id: int,s: Dictionary,animation: int) -> void:
	# Original receiver781e80 sets250..253/261 before queuing the cast.
	# SetBaseAnimation764300 immediately replaces a looping/current gait or an
	# expired cue, while a positive-duration one-shot keeps its visual owner.
	s.queue.discard_base_pose_transition()
	s.base = int(RELEASE[animation])
	var visual:=int(s.visual)
	if category(int(actors[id].objectType),visual)==1 or visual in GAITS or int(s.current.get("remaining",0))<1:
		play(id,int(s.base),float(actors[id].get("animationSpeed",1.0)),bool(rigs.entities[id].loop_map.get(str(s.base),base_loop(int(actors[id].objectType),int(s.base)))),false)

func _uses_body_rate(id: int) -> bool:
	if int(actors[id].objectType) != 5: return false
	var models: Array = rigs.entities[id].get("models", EMPTY_MODELS)
	if models.is_empty(): return false
	if models[0].has("stock_body_owner"): return true
	# SetBaseAnimation (0x14076543B) can be the first call to the
	# primary Gob. The facade initially owns a player awaiting adoption.
	return rigs.has_method("can_adopt_body") and rigs.can_adopt_body(id)

func play(id: int, animation: int, speed: float, loop: bool, restart: bool = true, start_time: float = 0.0, immediate: bool = false, queued_base_pose: bool = false) -> bool:
	var s := ensure(id)
	if s.is_empty():
		return false
	return _play_ensured(s, id, animation, speed, loop, restart, start_time, immediate, queued_base_pose)

func _play_ensured(s: Dictionary, id: int, animation: int, speed: float, loop: bool, restart: bool, start_time: float, immediate: bool, queued_base_pose: bool, primary_checked := false) -> bool:
	var side := int(s.context.get("fieldE0", 0))
	# The ordinary stock base setter substitutes 1.0 for an exact zero rate.
	# Leave queued one-shots and other playback owners on their own rate rules.
	if queued_base_pose and speed == 0.0:
		speed = 1.0
	var zero_base := speed == 0.0 and not restart and _uses_body_rate(id)
	if zero_base: speed = 1.0
	var valid_speed := is_finite(speed) and speed > 0
	var validation := Trace.begin("animation.validate", id, int(s.lifetime), -1, -1, "", "combat_animation.gd:_play_ensured") if Trace.active else 0
	var can_play: bool = valid_speed and (
		queued_base_pose or primary_checked or rigs.clip_length(id, animation, side) > 0 or
		(rigs.has_method("has_animation_stop_replacement") and rigs.has_animation_stop_replacement(id, animation, side)))
	if validation: Trace.end(validation, ("gait" if primary_checked else ("queue" if queued_base_pose else "lookup")) if can_play else "rejected")
	if not can_play:
		if Trace.active: Trace.event("animation.playback", id, int(s.lifetime), -1, -1, str(animation), "combat_animation.gd:_play_ensured", "rejected")
		failure(id, "Original clip/speed unavailable for animation %s" % animation)
		return false
	var changed := int(s.visual) != animation or restart
	# Stock SetBaseAnimation clears active blur before publishing a changed
	# gait or resting base. Same-clip updates leave the effect owner alone.
	if s.get("weapon_effect_active", false) and int(s.visual) != animation and (animation in GAITS or animation in [0, 1]):
		_publish_weapon_effect(id, s, false)
		if not is_same(states.get(id), s):
			return false
	if not immediate and not restart and start_time == 0.0:
		# Clip lookup and weapon callbacks may have replaced the admission.
		var admission: Dictionary = actors[id].get("stock_admission", EMPTY_ACTOR)
		if not is_same(admission, EMPTY_ACTOR) and int(admission.word) > 0 and not APPEARANCE_CUES.has(int(admission.word)):
			# The normal base setter uses flags 2 while its Add latch is live.
			immediate = true
			admission.immediate_set = true
			if admission.appearance_applied:
				admission.word = 0
				admission.immediate_set = false
	# Stock publishes the numeric pose before calling the model. That call can
	# synchronously finish a weapon effect or admit a different animation.
	var trace := 0
	if Trace.active:
		var reason := "restart" if restart else ("clip" if changed else ("repeat" if s.speed == speed else "rate"))
		trace = Trace.begin("animation.playback", id, int(s.lifetime), -1, -1, "%d:%s" % [animation, reason],
			"combat_animation.gd:_play_ensured")
	s.visual = animation
	s.speed = speed
	if zero_base and rigs.has_method("set_zero_base"):
		rigs.set_zero_base(id, animation, loop or start_time > 0.0, side, start_time, immediate)
	elif immediate:
		rigs.set_admission_playback(id, animation, speed, loop, side)
	elif start_time > 0.0:
		rigs.set_path_gait(id, animation, speed, side, start_time)
	else:
		rigs.set_playback(id, animation, speed, loop, restart, side)
	if not is_same(states.get(id), s) or int(s.visual) != animation or float(s.speed) != speed:
		if trace: Trace.end(trace, "invalidated")
		return false
	if trace: Trace.end(trace, "applied")
	if changed:
		stats.plays += 1
		event("play", id, {"animation": animation, "clip": rigs.clip_name(id, animation), "speed": speed, "loop": loop})
		return is_same(states.get(id), s) and int(s.visual) == animation and float(s.speed) == speed
	return true

func movement_cue(id: int,request: Dictionary) -> bool:
	var s:=ensure(id)
	if s.is_empty(): return false
	var code := int(request.get("animation", -1))
	if code not in [24, 25, 26, 27, 80, 81, 82, 83]: return false
	var visual := int(s.visual)
	if code in [80, 81, 82, 83] and int(request.get("type", 0)) == 0:
		# Stock queues facing requests from idle, ready, and finite turns.
		# The playback category gate decides when the cue can take over.
		if visual not in [0, 1, 53, 54]: return false
	elif not s.current.is_empty() or not s.queue.entries.is_empty() or visual not in [0, 1]:
		return false
	var length: float=rigs.clip_length(id,code,int(s.context.get("fieldE0",0)))
	if length<=0:
		failure(id,"Original movement clip unavailable for animation %s"%code); return false
	var cue:=MovementCue.build(request,length,float(actors[id].get("animationSpeed",1.0)))
	if cue.has("error"): failure(id,str(cue.error)); return false
	insert(id,cue); stats.movement_cues+=1
	event("movement-cue",id,{"animation":code,"type":int(request.get("type",0)),"duration":cue.duration,"speed":cue.speed})
	return true
func insert(id: int, cue: Dictionary, age: int = 0, source: int = -1, source_life: int = -1) -> void:
	var s := ensure(id)
	if s.is_empty():
		return
	cue.side = int(s.context.get("fieldE0", 0))
	var trace := Trace.begin("animation.cue", id, int(s.lifetime), source, source_life, str(cue.animation),
		"combat_animation.gd:insert") if Trace.active else 0
	var accepted: bool = s.queue.insert(cue, clock(now() - age))
	if trace:
		if accepted: s.queue.trace_sources[s.queue.next_identity] = [source, source_life, trace]
		Trace.end(trace, "queued" if accepted else "rejected")
	if not accepted and s.queue.entries.size() >= 255:
		failure(id, "Native animation queue rejected a cue")

func attack(id: int, record: Dictionary, age: int = 0) -> void:
	var s := ensure(id)
	if s.is_empty() or int(record.get("type", 0)) != 1:
		return
	if rigs.has_method("clear_attack_overlays"):
		rigs.clear_attack_overlays(id)
		if not is_same(states.get(id), s):
			return
	if int(s.visual) in [2, 4, 24, 25] and int(record.ranged) == 0 and int(rigs.entities[id].body_type) == 1:
		var clip_name: String = MOVING_MELEE_CLIPS.get(int(s.context.get("fieldDD", 0)) & 0xff, "")
		if rigs.has_method("request_moving_melee") and rigs.request_moving_melee(id, clip_name):
			# The Gob's authored hit callback uses the latest record, even when
			# its named overlay was absent or the style selects no new clip.
			s.action = record
			s.pending = null
		else:
			s.pending = record
		event("prepare-moving-melee", id)
		return
	var animation: int = selector.select(actors[id], record)
	if animation < 0:
		failure(id, "Replicated attack selector metadata is unavailable")
		return
	var length: float = Queue.f(rigs.clip_length(id, animation, int(s.context.get("fieldE0", 0))) * 1000)
	if length <= 0 or int(record.duration) <= 0:
		failure(id, "Attack model clip or duration is unavailable")
		return
	insert(id, {"animation": animation, "duration": int(record.duration), "speed": Queue.f(length / float(record.duration)), "record": record, "delay": 0}, age)
	stats.attacks += 1
	if selector.random() % 3 == 0:
		event("bark", id, {"code": 11 + selector.random() % 3})
	queue_attack_reaction(record, age, id, int(s.lifetime) if Trace.active else -1)

func queue_attack_reaction(record: Dictionary, age: int, source: int = -1, source_life: int = -1) -> void:
	var target := int(record.targetId)
	var ts := ensure(target)
	if ts.is_empty() or bit(0x4ab, int(record.result)) or int(ts.visual) not in [0, 1] or int(record.reaction) < 2:
		return
	var trace := Trace.begin("combat.reaction", target, int(ts.lifetime), source, source_life,
		str(record.reaction), "combat_animation.gd:queue_attack_reaction") if Trace.active else 0
	var reaction_length: float = Queue.f(rigs.clip_length(target, int(record.reaction)) * 1000)
	var divisor := Queue.f(float(record.reactionDuration) + (Queue.f(float(record.reactionDelay)) if int(record.reaction) == 262 else 0.0))
	if reaction_length > 0 and divisor > 0:
		insert(target, {"animation": int(record.reaction), "duration": int(record.reactionDuration), "speed": Queue.f(reaction_length / divisor), "record": null, "delay": 0}, age, source, source_life)
		stats.reactions += 1
	if trace: Trace.end(trace, "checked" if is_same(states.get(target), ts) else "invalidated")

func whirlwind_reaction(row: Dictionary, age: int) -> void:
	var source_id := int(row.sourceId)
	var source: Dictionary = actors.get(source_id, {})
	var record: Dictionary = row.record.duplicate()
	record.merge({"type":1,"duration":3000,"reactionDelay":0,"attackType":65535,"ranged":0})
	if row.sourceLifetime != null and source.get("lifetime") == row.sourceLifetime and not ensure(source_id).is_empty():
		# Stock mode 0x5c runs the same melee selection and reaction remapping.
		# This message discards its attacker clip and only queues the victim.
		selector.select(source, record)
	queue_attack_reaction(record, age, source_id, int(row.sourceLifetime) if Trace.active and row.sourceLifetime != null else -1)

static func bit(mask: int, result: int) -> bool:
	return result < 11 and result >= 0 and bool((mask >> result) & 1)

func end(id: int) -> void:
	var s := ensure(id)
	if s.is_empty():
		return
	s.current = {}
	var base := int(s.base)
	if int(actors[id].objectType) == 5:
		# The original resets the finite timer, then requests the saved pose
		# before it selects any linked attack from the Hit callback.
		var loop := bool(rigs.entities[id].loop_map.get(str(base), base_loop(5, base)))
		play(id, base, float(actors[id].get("animationSpeed", 1.0)), loop, false)
	s.visual = base

func reaction(id: int, animation: int, source: int = -1, source_life: int = -1) -> void:
	var s := ensure(id)
	if s.is_empty():
		return
	var speed := 1.0 if int(actors[id].objectType) == 9 else float(actors[id].get("animationSpeed", 1.0))
	var length: float = Queue.f(rigs.clip_length(id, animation) * 1000)
	if length > 0:
		insert(id, {"animation": animation, "duration": int(length if speed == 0 else length / absf(speed)), "speed": speed, "record": null, "delay": 0}, 0, source, source_life)
		stats.reactions += 1

func _publish_weapon_effect(id: int, state: Dictionary, enabled: bool, values: Dictionary = {}) -> void:
	state.weapon_effect_active = enabled
	event("weapon-start" if enabled else "weapon-end", id, values)

func _publish_attack_sound(id: int, record: Dictionary, phase: int) -> void:
	event("sound", id, {"phase": phase})
	var target_id := int(record.get("targetId", -1))
	var source_animation := int(states.get(id, {}).get("visual", actors.get(id, {}).get("base", 0)))
	var target_animation := int(states.get(target_id, {}).get("visual", actors.get(target_id, {}).get("base", 0)))
	attack_sound_requested.emit(id, record, phase, source_animation, target_animation)

func model_event(id: int, name: String, _serial: int) -> void:
	var original_event:=name.to_lower()
	if original_event in ["blur_start","blur_end","doneattack01","doneattack02"]:
		var state:=ensure(id)
		if not state.is_empty(): _publish_weapon_effect(id, state, original_event=="blur_start", {"animation":state.visual,"attackType":int(state.get("attackType",0)),"modelEvent":original_event})
		return
	if name.to_lower() != "hit":
		return
	var s := ensure(id)
	if s.is_empty() or s.action == null or int(s.action.type) != 1:
		return
	var record: Dictionary = s.action
	var target := int(record.targetId)
	if not actors.has(target):
		return
	stats.hits += 1
	event("hit", id, {"animation": s.visual, "targetId": target})
	if not is_same(states.get(id), s) or not actors.has(target):
		return
	var ts := ensure(target)
	if int(record.ranged) == 0:
		if bit(0x4aa, int(record.result)):
			_publish_attack_sound(id, record, 0)
			if int(actors[target].objectType) != 5 or ts.is_empty() or int(ts.visual) not in [0, 1]:
				if int(actors[target].objectType) in [9, 10] and int(record.reaction) > 1:
					reaction(target, int(record.reaction), id, int(s.lifetime) if Trace.active else -1)
			elif record.get("next") == null and int(record.reaction) > 1:
				reaction(target, int(record.reaction), id, int(s.lifetime) if Trace.active else -1)
			if int(actors[target].objectType) == 5:
				var hp: Variant = actors[target].get("hitPoints")
				if hp == null:
					failure(target, "Native target HP for damage bark is unavailable")
				if hp != null and int(hp) > 0 and int(record.killingBlow) == 0 and (int(record.damage) & 65535) != 0 and selector.random() % 3 == 0:
					event("bark", target, {"code": 14 + selector.random() % 3})
		elif not ts.is_empty() and int(ts.visual) in [206, 207, 208, 262] and int(record.result) in [2, 4]:
			_publish_attack_sound(id, record, 0)
			if actors[id].get("abortOnParry") != null and int(actors[id].abortOnParry) != 0:
				_publish_weapon_effect(id, s, false)
				if rigs.entities[id].get("model18_unavailable", false):
					failure(id, "Native robe model18 for parry abort is unavailable")
					return
				if not rigs.entities[id].get("model18", false):
					end(id)
			if record.get("next") != null:
				end(target)
			if int(actors[target].objectType) == 5 and int(record.weaponAttackType) != 7:
				for slot in [16, 16384, 32768, 65536]:
					if actors[target].get("equipment", {}).has(str(slot)):
						event("parry", id, {"targetId":target,"record":record.duplicate(true)})
						break
		var signed_damage := int(record.damage) & 65535
		if signed_damage & 32768:
			signed_damage -= 65536
		if bit(0x4aa, int(record.result)) and signed_damage > 0 and int(actors[target].objectType) == 5:
			var trace := Trace.begin("combat.impact", target, int(actors[target].lifetime), id, int(s.lifetime),
				"", "combat_animation.gd:model_event") if Trace.active else 0
			event("impact", target, {"sourceId": id, "record": record.duplicate(true)})
			if trace: Trace.end(trace, "consumed")
	if record.get("next") != null and is_same(states.get(id), s):
		end(id)
		if not is_same(states.get(id), s):
			return
		if s.get("weapon_effect_active", false):
			_publish_weapon_effect(id, s, false)
		if is_same(states.get(id), s):
			attack(id, record.next)
			# The saved attack slot still owns the previous record for a queued
			# successor, and moving melee can replace it during dispatch.
			if is_same(states.get(id), s) and s.action is Dictionary:
				_publish_attack_sound(id, s.action, 1)

func _apply_received_cue(id: int, state: Dictionary, row: Dictionary, age: int) -> void:
	var entry: Dictionary = rigs.entities[id]
	var rows: Variant = row.get("animationReplacements")
	var previous: Variant = entry.get("animation_replacements")
	var scoped: Variant = null
	# A world snapshot can already hold a later U. Use this cue's received
	# names for its immediate requests, then restore the world-owned table.
	if rows is Array and (not rows.is_empty() or previous != null):
		scoped = AnimationLookup.replacement_names(rows)
		entry.animation_replacements = scoped
	_dispatch_received_cue(id, state, row, age)
	if scoped != null and is_same(entry.get("animation_replacements"), scoped):
		if previous == null:
			entry.erase("animation_replacements")
		else:
			entry.animation_replacements = previous

func _dispatch_received_cue(id: int, state: Dictionary, row: Dictionary, age: int) -> void:
	if row.action == "whirlwind-reaction":
		whirlwind_reaction(row, age)
	elif row.action == "cast-animation":
		var animation := int(row.animation)
		if not RELEASE.has(animation):
			failure(id, "Invalid native cast animation")
			return
		cast_base(id, state, animation)
		var length := Queue.f(rigs.clip_length(id, animation) * 1000)
		insert(id, {"animation": animation, "duration": 500, "speed": Queue.f(length / 500), "record": row.record, "delay": 0}, age)
		stats.casts += 1
	else:
		var records: Array = row.records.duplicate(true)
		for index in records.size():
			record_identity += 1
			records[index]._identity = record_identity
			records[index]["next"] = records[index + 1] if index + 1 < records.size() else null
		if not records.is_empty():
			_publish_attack_sound(id, records[0], 1)
			attack(id, records[0], age)

func update(_delta: float = 0.0, now_ms: int = -1) -> void:
	if not is_instance_valid(rigs):
		return
	if now_ms < 0:
		now_ms = now()
	var elapsed := now_ms - last_ms
	last_ms = now_ms
	for id in actors:
		_publish_pivot_pose(id)
	if not pending.is_empty():
		var waiting: Array = []
		for item in pending:
			var row: Dictionary = item.row
			var id := int(row.id)
			if row.action == "whirlwind-cue":
				whirlwind_cue.emit(row)
				continue
			if not actors.has(id) or int(actors[id].lifetime) != int(row.lifetime):
				continue
			var s := ensure(id)
			if s.is_empty():
				waiting.append(item)
				continue
			var age := int(row.get("ageMs", 0)) + maxi(0, now_ms - int(item.received))
			var trace := Trace.begin("combat.receive", id, int(s.lifetime), -1, -1, str(row.action),
				"combat_animation.gd:_apply_received_cue") if Trace.active else 0
			_apply_received_cue(id, s, row, age)
			if trace: Trace.end(trace, "consumed" if is_same(states.get(id), s) else "invalidated")
		pending = waiting
	for id in states.keys():
		var s := ensure(id)
		if s.is_empty():
			states.erase(id)
			continue
		finish_locomotion(id,s)
		if not s.current.is_empty():
			s.current.remaining = Queue.signed(int(s.current.remaining) - elapsed)
			if int(s.current.remaining) < 0:
				# A finite turn can end while the replicated resting animation
				# remains unchanged. Hand off to its deferred melee record here.
				var resume_melee: bool=s.pending!=null and int(s.visual) in [24,25] and int(s.base) in [0,1]
				s.current = {}
				if play(id, int(s.base), float(actors[id].get("animationSpeed", 1.0)), category(int(actors[id].objectType), int(s.base)) == 1) and resume_melee:
					_resume_deferred_attack(id,s)
		# 0x1407fcdae exits the path branch after restoring its saved base.
		# A due cue remains queued until the first nonpath creature tick.
		if s.erase("pathTickFinished"):
			continue
		var queue_gate := category(int(actors[id].objectType), int(s.visual)) == 1
		if queue_gate and actors[id].has("stock_admission"):
			var admission: Dictionary = actors[id].stock_admission
			if int(admission.word) > 1:
				# The creature tick clears the Add WORD before a due cue.
				admission.word = 0
		if not s.queue.entries.is_empty() and queue_gate:
			var cue: Dictionary = s.queue.next(clock(now_ms))
			if not cue.is_empty():
				if cue.record != null and (int(cue.record.type) == 4 or int(cue.animation) in [200, 201, 202, 203, 204, 205, 263, 264, 265]):
					s.action = cue.record
				s.context.fieldE0 = int(cue.side)
				var trace := 0
				if Trace.active:
					var cause: Array = s.queue.trace_sources.get(cue.identity, [-1, -1, 0])
					trace = Trace.begin("animation.cue", id, int(s.lifetime), cause[0], cause[1], str(cue.animation),
						"combat_animation.gd:update", cause[2])
				var played := play(id, int(cue.animation), float(cue.speed), false, true, 0.0, false, cue.base_pose_transition)
				if not is_same(states.get(id), s):
					if trace: Trace.end(trace, "invalidated")
					continue
				if played:
					s.current = {"remaining": Queue.signed(int(cue.duration))}
				s.queue.remove(int(cue.identity))
				if trace: Trace.end(trace, "consumed" if played else "rejected")
		# Stock 0x1407fd04b checks for a due cue before 0x1407fd361 checks
		# the combat byte against the resulting current animation.
		if s.has("resting_stance_recheck") and s.current.is_empty() and int(s.visual) in [0, 1]:
			var next := int(s.resting_stance_recheck)
			s.erase("resting_stance_recheck")
			s.base = next
			if int(s.visual) != next:
				play(id, next, float(actors[id].get("animationSpeed", 1.0)), true, false)

func snapshot() -> Dictionary:
	var rows: Array = []
	for id in states:
		var s: Dictionary = states[id]
		rows.append({"id": id, "base": s.base, "visual": s.visual, "pending": s.queue.entries.size(), "remaining": s.current.get("remaining"), "deferred": s.pending != null})
	return {"stats": stats.duplicate(true), "actors": rows, "events": events.duplicate(true), "failures": failures.duplicate()}
