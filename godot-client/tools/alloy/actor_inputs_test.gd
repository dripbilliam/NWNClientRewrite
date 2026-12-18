extends SceneTree
const Actor := preload("res://systems/native_render/actor_instance.gd")

class PlaybackCheck extends "res://tools/alloy/live_world.gd":
	var calls := []
	func _play_model(id: int, index: int, clip: String, flags: int, speed: float, start: float) -> bool:
		calls.append([id, index, clip, flags, speed, start])
		return true

func _check_runs() -> bool:
	var world := PlaybackCheck.new()
	var body := {"clip":"walk", "speed":-1.0, "base_run_flags":0, "play_serial":3}
	var item := {"clip":"default", "speed":1.0, "base_run_flags":65, "play_serial":1, "base_run_start":0.25}
	var entry := {"models":[body, {}, item], "animated_models":[0, 2]}
	var runs := [null, null, null]
	var ok := world._sync_runs(42, runs, entry) and world._sync_runs(42, runs, entry)
	ok = ok and world.calls == [[42,0,"walk",0,-1.0,0.0], [42,2,"default",65,1.0,0.25]]
	world.calls.clear()
	item.speed = -1.0
	ok = ok and world._sync_runs(42, runs, entry)
	item.play_serial += 1
	ok = ok and world._sync_runs(42, runs, entry)
	body.clip = ""
	ok = ok and world._sync_runs(42, runs, entry) and world._sync_runs(42, runs, entry)
	ok = ok and world.calls == [[42,2,"default",1,-1.0,0.0], [42,2,"default",65,-1.0,0.25], [42,0,"",0,-1.0,0.0]]
	world.free()
	return ok

func _check_playback() -> bool:
	var rigs := preload("res://systems/model_rigs.gd").new()
	root.add_child(rigs)
	var player := AnimationPlayer.new()
	rigs.add_child(player)
	var library := AnimationLibrary.new()
	library.add_animation("cast", Animation.new())
	player.add_animation_library("", library)
	var model := {"names":{"cast":"cast"}, "player":player, "loop":false, "clip":"", "speed":1.0}
	rigs._play(model, "cast", false, 1.0, 0.25, false, false, true)
	var passed: bool = model.base_run_flags == 3 and model.base_run_start == 0.25
	var serial: int = model.play_serial
	rigs._play(model, "cast", false, -1.0)
	passed = passed and model.play_serial == serial and model.speed == -1.0
	rigs._play(model, "cast", false, -1.0, 0.125, true)
	passed = passed and model.play_serial == serial + 1 and model.base_run_flags == 65 and model.base_run_start == 0.125
	rigs._play(model, "cast", true, -1.0)
	passed = passed and model.base_run_flags == 0
	rigs.free()
	return passed

# The right hand is absent. The cloak uses an anchor in an earlier body
# piece. Two held models share their resource name, so filtering by name
# would either admit a floating item or discard the equipped one.
func _initialize() -> void:
	var actor := Actor.new()
	var plan := [
		{"model":"body"}, {"model":"chest","anchor":"chest","partIndex":1},
		{"model":"blade","anchor":"right","attachment":"pq"},
		{"model":"blade","anchor":"left","attachment":"pq"},
		{"model":"cloak","anchor":"cape","optional_appearance_anchor":true},
		{"model":"wings","anchor":"wings","optional_appearance_anchor":true}
	]
	var pieces := plan.duplicate(true)
	pieces[0].bundle = {"value":{"nodes":[{"name":"chest"},{"name":"LEFT"}]}}
	pieces[1].bundle = {"value":{"nodes":[{"name":"Cape"}]}}
	actor.set_meta(Actor.MODEL_PLAN_META, plan)
	var accepted := actor.admitted_pieces(pieces)
	var original: Array = actor.get_meta(Actor.MODEL_PLAN_META)
	var passed: bool = accepted.size() == 4 and accepted[3].earlier_body_anchor == [1,0] \
		and original == [plan[0], plan[1], plan[3], plan[4]] and plan.size() == pieces.size() \
		and actor.unattached_equipment.size() == 1 and actor.unattached_appearance.size() == 1
	actor.sync_creature_visual_scale({"legacy":{"channels":[{"value":0.5}]}})
	passed = passed and actor.renderer_visual_scale() == 0.5
	actor.sync_creature_visual_scale(null)
	passed = passed and actor.renderer_visual_scale() == 1.0
	actor.free()
	passed = _check_playback() and _check_runs() and passed
	if passed: print("Alloy actor inputs verified")
	else: push_error("Alloy model admission, wearer scale or playback failed")
	quit(0 if passed else 1)
