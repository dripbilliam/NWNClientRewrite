extends SceneTree

const CombatBridge = preload("res://systems/native_render/combat_presentation.gd")
const ACTOR := 11

class WitnessRigs:
	extends "res://systems/model_rigs.gd"
	var validations := 0
	var dispatches := 0
	var plays := 0
	func clip_length(id: int, animation: int, side: int = -1) -> float:
		validations += 1
		return super.clip_length(id, animation, side)
	func set_playback(id: int, animation: int, speed: float = 1.0, loop_override: Variant = null, restart: bool = false, side: int = -1) -> void:
		dispatches += 1
		super.set_playback(id, animation, speed, loop_override, restart, side)
	func _play(model: Dictionary, name: String, loop: bool, speed: float, time: float = 0.0, restart: bool = false) -> void:
		plays += 1
		super._play(model, name, loop, speed, time, restart)
	func counts() -> Vector3i:
		return Vector3i(validations, dispatches, plays)

var checks := 0
var failures: Array[String] = []
var clock := 1000

func _initialize() -> void:
	call_deferred("run")

func expect(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)

func make_model(host: Node3D, rigs: WitnessRigs) -> Dictionary:
	var target := Node3D.new()
	host.add_child(target, true)
	var nodes: Array[Node3D] = [target]
	var defaults := [{"position": [0, 0, 0], "scale": [1, 1, 1], "quaternion": [0, 0, 0, 1]}]
	var track := {"part": 0, "property": "position", "sourceInterpolation": "linear", "keys": [
		{"time": 0.0, "value": [0, 0, 0]}, {"time": 1.0, "value": [1, 0, 0]}]}
	var clips := [
		{"name": "idle", "length": 1.0, "tracks": [track], "events": [{"time": 0.35, "name": "witness"}]},
		{"name": "alternate", "length": 1.0, "tracks": [track]},
		{"name": "cast", "length": 1.0, "tracks": [track]},
		{"name": "release", "length": 1.0, "tracks": [track]}]
	return rigs._model(host, nodes, {"parts": [0], "follow": true}, {"defaults": defaults, "clips": clips})

func make_rig(parent: Node3D, child_count: int) -> WitnessRigs:
	var host := Node3D.new()
	parent.add_child(host)
	var rigs := WitnessRigs.new()
	host.add_child(rigs)
	var row := {"root": host, "context": {"fieldDE": 1, "fieldDD": 1, "fieldDF": 2, "fieldE0": 0},
		"side": 0, "clip_map": {"0": "idle", "17": "cast", "250": "release"},
		"side_maps": {"2": {"0": "alternate"}}, "loop_map": {"0": true},
		"models": [], "animated_models": [], "manual_poses": {}, "attachments": [], "skins": []}
	for index in child_count:
		row.models.append(make_model(host, rigs))
		row.animated_models.append(index)
	row.models[0].event_source = true
	rigs.entities[ACTOR] = row
	return rigs

func run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var combat := CombatBridge.new()
	host.add_child(combat)
	combat.engine.clock_ms = func(): return clock
	combat.engine.last_ms = clock
	var rigs := make_rig(host, 2)
	var row: Dictionary = rigs.entities[ACTOR]
	combat.rigs.attach(ACTOR, rigs)
	combat.pivots[ACTOR] = row.root
	combat.engine.actors[ACTOR] = {"id": ACTOR, "lifetime": 101, "objectType": 5, "animationSpeed": 1.0}
	var events := []
	rigs.animation_event.connect(func(id, name, serial): events.append([id, name, serial]))

	combat.base_frame(ACTOR, 0, 1.0, false)
	rigs._update(0.1)
	var playback := [rigs.playback_state(ACTOR, 0), rigs.playback_state(ACTOR, 1)]
	var before := rigs.counts()
	for index in 16:
		combat.base_frame(ACTOR, 0, 1.0, false)
	var repeat_calls := rigs.counts() - before
	expect(repeat_calls == Vector3i.ZERO, "16 stable inputs bypass validation, dispatch and both model playback calls")
	expect(playback == [rigs.playback_state(ACTOR, 0), rigs.playback_state(ACTOR, 1)], "Stable input preserves playheads and serials")
	rigs._update(0.3)
	expect(events == [[ACTOR, "witness", playback[0].serial]], "The independent rig clock delivers the authored event once")

	combat.base_frame(ACTOR, 0, 1.1, false)
	before = rigs.counts()
	combat.base_frame(ACTOR, 0, 1.1, false)
	expect(before == rigs.counts(), "A settled non-exact float32 speed takes the same guard")
	row.models[1].player.speed_scale = 0.5
	combat.base_frame(ACTOR, 0, 1.1, false)
	expect(rigs.counts() - before == Vector3i(1, 1, 2) and row.models[1].player.speed_scale == Color(1.1, 0, 0).r,
		"A live speed override restores the requested speed")

	row.loop_map["0"] = false
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(not row.models[0].loop and row.models[0].play_serial == playback[0].serial + 1, "Loop mode change restarts the clip")
	rigs._update(1.2)
	expect(row.models[0].dormant_finished and rigs.idle_suspended, "Finished one-shot suspends the idle owner")
	var finished := rigs.playback_state(ACTOR, 0)
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(not row.models[0].dormant_finished and rigs.is_processing() and not row.models[0].player.is_playing()
		and rigs.playback_state(ACTOR, 0) == finished, "Same-clip request wakes the finished owner without restarting it")
	row.loop_map["0"] = true
	combat.base_frame(ACTOR, 0, 1.0, false)
	var before_restart := rigs.playback_state(ACTOR, 0)
	expect(combat.engine.play(ACTOR, 0, 1.0, true, true)
		and row.models[0].play_serial == before_restart.serial + 1, "Explicit same-clip restart remains live")

	var state: Dictionary = combat.engine.states[ACTOR]
	combat.engine.insert(ACTOR, {"animation": 17, "duration": 500, "speed": 2.0, "record": null, "delay": 50})
	before = rigs.counts()
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(rigs.counts() == before and state.queue.entries.size() == 1, "Underlying base request leaves a pending cue in the queue")
	clock += 50
	combat.engine.update()
	expect(row.models[0].clip == "cast" and state.current.get("remaining") == 500, "Queue dispatch starts the cast on its own clock")
	before = rigs.counts()
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(rigs.counts() == before and row.models[0].clip == "cast", "Repeated base request leaves a current cast intact")
	clock += 501
	combat.engine.update()
	expect(state.current.is_empty() and row.models[0].clip == "idle", "Expiry restores the resting base through normal dispatch")

	state.context.fieldE0 = 2
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(row.models[0].clip == "alternate" and row.side == 2, "Same code and speed resolve a new clip when the side changes")
	row.models.append(make_model(row.root, rigs))
	row.animated_models.append(2)
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(row.models[2].clip == "alternate" and row.models[2].play_serial == 1, "New follower enrolls under the current clip")

	var replacement := make_rig(host, 1)
	combat.rigs.attach(ACTOR, replacement)
	combat.pivots[ACTOR] = replacement.entities[ACTOR].root
	combat.engine.actors[ACTOR].lifetime = 102
	combat.base_frame(ACTOR, 0, 1.0, false)
	expect(combat.engine.states[ACTOR].lifetime == 102 and replacement.entities[ACTOR].models[0].clip == "idle",
		"Replacement rig and actor lifetime cannot reuse prior playback")
	combat.close()
	host.free()
	print(JSON.stringify({"passed": failures.is_empty(), "checks": checks, "failures": failures,
		"repeatCalls": [repeat_calls.x, repeat_calls.y, repeat_calls.z]}))
	quit(0 if failures.is_empty() else 1)
