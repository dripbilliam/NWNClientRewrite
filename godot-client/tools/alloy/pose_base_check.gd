extends SceneTree

# Run unchanged against each source tree. Pass -- --expected=<baseline sha256>
# on the candidate. Only the native animation query and request are test doubles.
const Combat := preload("res://systems/combat_animation.gd")
const Facade := preload("res://systems/native_render/combat_rigs.gd")
const Rigs := preload("res://systems/model_rigs.gd")
const ID := 761

class Probe extends "res://systems/model_rigs.gd":
	var trace := []
	var on_query: Callable
	var on_eligible: Callable

	# Existing clock providers can override the two-argument method.
	func playback_state(id: int, model_index: int) -> Dictionary:
		return super.playback_state(id, model_index)

	func has_current_playback(id: int, animation: int, speed: float, loop: bool, side: int, zero_base: bool = false) -> bool:
		trace.append(["eligible", animation, speed, loop, side, zero_base])
		if on_eligible.is_valid():
			var change := on_eligible
			on_eligible = Callable()
			change.call()
		return super.has_current_playback(id, animation, speed, loop, side, zero_base)

	func _alloy_animation(index: int, name: String, _site: String = "model_rigs.gd:_alloy_animation") -> Vector2:
		trace.append(["times", index, name])
		if on_query.is_valid():
			var change := on_query
			on_query = Callable()
			change.call()
		return Vector2(0.25, 1.25)

var engine := Combat.new()
var proxy := Facade.new()
var rig := Probe.new()
var actor := {"id":ID, "lifetime":1, "objectType":5, "animationSpeed":1.0}
var body := {"part_source":{"follow":true, "body_playback_rate":true}, "event_source":true,
	"alloy_piece":0, "loop":true, "speed":1.0, "clip":"pause1"}
var entry := {"side":0, "side_maps":{}, "loop_map":{"0":true, "2":true, "3":true},
	"clip_map":{"0":"pause1", "1":"ready", "2":"walk", "3":"back", "4":"run", "78":"side"},
	"animation":0, "context":{"fieldE0":0, "fieldDD":0}}
var on_start: Callable
var failures := []

func _check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func _request(clip: String, speed: float, flags: int, start: float) -> bool:
	var state: Dictionary = engine.states[ID]
	rig.trace.append(["start", clip, speed, flags, start, state.visual, state.speed])
	if on_start.is_valid():
		var change := on_start
		on_start = Callable()
		change.call()
	return true

func _frame(animation: int, rate := 1.0, mode: Variant = null) -> void:
	engine.base_frame(ID, animation, rate, animation >= 2, true, mode)
	var state: Dictionary = engine.states[ID]
	rig.trace.append(["state", state.base, state.observed, state.visual, state.speed,
		state.lifetime, entry.animation, entry.side, body.get("pole_idle"), engine.stats.plays])

func _initialize() -> void:
	entry.root = Node3D.new()
	body.play_animation = _request
	entry.models = [body]
	rig.entities[ID] = entry
	rig._actor_events_bound = true
	rig._alloy_generation = 1
	rig._alloy_object = ID
	rig._bound_parts = Rigs.PlaybackParts.new(entry.models)
	proxy.attach(ID, rig)
	var clock := rig.playback_state(ID, 0)
	_check(clock == {"clip":"pause1", "time":0.25, "serial":0}, "ordinary clock shape")
	_check(rig.sample_playback(ID, 0, true).get("primary_length") == 1.25, "bound primary length")
	body.event_source = false
	_check(not rig.sample_playback(ID, 0, true).has("primary_length"), "different clock owner")
	body.event_source = true
	rig._binding_initial_runs = true
	_check(not rig.sample_playback(ID, 0, true).has("primary_length"), "initial binding")
	rig._binding_initial_runs = false
	_check(rig.trace.size() == 4, "one fresh query per clock sample")
	rig.trace.clear()
	# Every query observes the live side map and current replacements.
	# Keep the string conversion for non-string values in a clip map.
	_check(rig.clip_name(ID, 2) == "walk", "default side fallback")
	entry.side_maps["1"] = {"2":"walk1", "78":78}
	_check(rig.clip_name(ID, 2, 1) == "walk1" and rig.clip_name(ID, 78, 1) == "78",
		"side map and numeric name")
	entry.side = 1
	entry.animation_replacements = {"walk1":"changed"}
	_check(rig.clip_name(ID, 2) == "changed", "late replacement")
	entry.side_maps["1"]["2"] = "live"
	_check(rig.clip_name(ID, 2) == "live" and rig.clip_name(ID, 1).is_empty(),
		"in-place side edit and missing clip")
	entry.animation_replacements["live"] = ""
	_check(rig.clip_name(ID, 2).is_empty(), "explicit stop")
	entry.erase("animation_replacements")
	entry.side_maps.clear()
	entry.side = 0
	_check(rig.clip_name(ID, 2) == "walk", "released side map and replacements")
	engine.clock_ms = func(): return 1000
	engine.configure(proxy, {}, true)
	engine.actors[ID] = actor
	engine.presentation_event.connect(func(row): rig.trace.append(["event", row.duplicate(true)]))
	_frame(0)
	actor.stock_admission = {"appearance_cue":-1, "word":0, "immediate_set":false, "appearance_applied":false}
	var first := rig.trace.size()
	for repeat in 5:
		_frame(0, 1.0, 0)
	_check(rig.trace.size() == first + 20, "each repeated idle checks eligibility, queries, requests and publishes")
	for value in [-1, 0, 2, 3, 14, 255, 256, 2.0, 2.5, NAN, INF, true, null, "2"]:
		rig.trace.append(["stance", Combat.resting_stance(0, value), Combat.resting_stance(1, value)])
	_frame(0, 1.0, 2)
	_frame(0, 1.0, 0.0)
	for weapon in [7, 8, 263]:
		entry.context.fieldDD = weapon
		_frame(0)
		_check(body.get("pole_idle") == "plpause1", "pole idle for weapon %s" % weapon)
	body.clip = "walk"
	_frame(2)
	_check(not body.has("pole_idle"), "leaving idle releases the pole")
	_frame(2)
	entry.loop_map["2"] = false
	_frame(2)
	entry.loop_map["2"] = null
	_frame(2)
	_frame(3, 1.75)
	_frame(3, 1.75)
	_frame(78)
	_frame(78)
	_frame(2)
	rig.on_query = func():
		entry.animation_replacements = {"walk":"other"}
		actor.stock_admission = {"appearance_cue":-1, "word":1, "immediate_set":false, "appearance_applied":true}
	_frame(2)
	_check(rig.trace[-2] == ["start", "other", 1.0, 2, 0.0, 2, 1.0], "re-read map and admission after query")
	entry.erase("animation_replacements")
	actor.stock_admission.appearance_numeric = {"observed":4}
	_frame(2)
	_check(not actor.stock_admission.has("appearance_numeric"), "consume replaced appearance")
	rig.on_eligible = func(): actor.lifetime = 2
	_frame(2)
	_check(engine.states[ID].lifetime == 2, "revalidate lifetime after eligibility")
	_frame(2)
	on_start = func():
		rig._bound_parts = Rigs.PlaybackParts.new(entry.models)
		entry.animation = 78
	_frame(2)
	_check(entry.animation == 78, "old binding cannot write over a new one")
	on_start = func(): _frame(4, 1.25)
	_frame(2)
	_check(engine.states[ID].visual == 4, "nested start retains selected numeric animation")
	body.clip = "pause1"
	on_start = func(): rig.entities.erase(ID)
	_frame(0)
	_check(not body.has("pole_idle") and not rig.entities.has(ID), "retired owner cannot start an overlay")
	_check(engine.failures.is_empty(), "all ordinary clip requests accepted")
	var hash_context := HashingContext.new()
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(var_to_bytes(rig.trace))
	var digest := hash_context.finish().hex_encode()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--expected="):
			_check(arg.trim_prefix("--expected=") == digest, "baseline callback and state trace")
	print("POSE_BASE_TRACE rows=", rig.trace.size(), " sha256=", digest, " failures=", failures)
	engine.reset()
	proxy.close()
	proxy.free()
	rig._actor_events_bound = false
	rig._alloy_generation = -1
	rig._alloy_object = -1
	rig._bound_parts = null
	rig.free()
	entry.root.free()
	quit(0 if failures.is_empty() else 1)
