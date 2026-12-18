extends SceneTree
const Actor := preload("res://systems/native_render/actor_instance.gd")

const Assets = preload("res://systems/native_data/asset_service.gd")
const ModelRuns = preload("res://systems/model_runs.gd")
const Phases = preload("res://tools/alloy/live_phases.gd")

class PlaybackCheck extends "res://systems/model_rigs.gd":
	var calls := []
	func _send_animation(clip: String, speed: float, flags: int, start: float, index: int) -> String:
		calls.append([_alloy_generation, _alloy_actor, index, clip, speed, flags, start])
		return ""

func _check_item_slots() -> bool:
	var mesh := {"render":true, "uv":[[Vector2.ZERO]], "textures":[""]}
	var named := mesh.duplicate(true)
	named.material_name = "silver"
	var textured := mesh.duplicate(true)
	textured.textures[0] = "leather"
	var parts := [{"name":"blade","mesh":named}, {"name":"grip","mesh":textured}]
	var targets := []
	var authored := {"nodes":parts}
	if not is_same(Assets.bind_item_palette(authored, "paint", targets), authored) or not targets.is_empty(): return false
	parts.append({"name":"guard","mesh":mesh})
	var prepared := Assets.bind_item_palette(authored, "paint", targets)
	return targets == [{"node":2,"name":"guard"}] and prepared.nodes[2].mesh.textures == ["paint"] \
		and mesh.textures == [""] and is_same(prepared.nodes[0], parts[0]) and is_same(prepared.nodes[1], parts[1])

func _check_runs() -> bool:
	var rigs := PlaybackCheck.new()
	root.add_child(rigs)
	var player := AnimationPlayer.new()
	rigs.add_child(player)
	var library := AnimationLibrary.new()
	library.add_animation("cast", Animation.new())
	player.add_animation_library("", library)
	var body := {"names":{"cast":"cast"}, "player":player, "loop":false, "clip":"", "speed":1.0}
	var item := {"clip":""}
	var models := [body, {}, item]
	rigs._play(body, "cast", false, 1.0, 0.25, false, false, true)
	rigs.entities[42] = {"models":models}
	var ok := not rigs.bind_alloy_actor(7, 42, 2).is_empty()
	ok = ok and rigs.bind_alloy_actor(7, 42, 3).is_empty()
	ok = ok and rigs.calls == [[7,42,0,"cast",1.0,3,0.25]]
	rigs.calls.clear()
	rigs._play(body, "cast", false, -1.0)
	rigs._play(body, "cast", false, -1.0, 0.125, true)
	rigs._play(body, "cast", false, -1.0)
	rigs._stop_model_playback(body)
	ok = ok and rigs.calls == [[7,42,0,"cast",-1.0,3,0.0], [7,42,0,"cast",-1.0,65,0.125], [7,42,0,"",1.0,0,0.0]]
	rigs.calls.clear()
	rigs._play(body, "cast", false, 1.0, 0.0, true)
	player.advance(1.1)
	rigs.calls.clear()
	rigs._play(body, "cast", false, 1.5)
	ok = ok and not player.is_playing() and rigs.calls.is_empty()
	var events := []
	var gob := {"model68":{}, "runsE0":[], "play_animation":item.play_animation}
	var p := {
		"findAnimation":func(_m, name): return null if name == "absent" else {"name":name,"length90":1.0,"transition94":0.2},
		"createRun":func(_clip): return {},
		"animationScale":func(_m,_clip): return 1.0,
		"playbackScale":func(_gob): return 1.0,
		"event":func(name,_unused): events.append([name,rigs.calls.size()]),
		"destroyRun":func(_run,_size): pass
	}
	ok = ok and ModelRuns.play(gob, "absent", 1.0, 0, 0.0, p) == 0
	ok = ok and ModelRuns.play(gob, "walk", 1.0, 2, 0.0, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", -1.0, 9, 0.125, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", 1.0, 128, 0.0, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", 1.0, 128, 0.0, p) == 0
	ok = ok and ModelRuns.play(gob, null, 1.0, 0, 0.0, p) == 1
	ok = ok and events == [["startwalk",1],["donestrike",3]] and rigs.calls == [
		[7,42,2,"walk",1.0,2,0.0], [7,42,2,"strike",-1.0,9,0.125],
		[7,42,2,"strike",1.0,128,0.0], [7,42,2,"",1.0,0,0.0]]
	rigs.unbind_alloy_actor(6, 42)
	ok = ok and item.has("play_animation")
	rigs.unbind_alloy_actor(7, 42)
	ok = ok and not item.has("play_animation") and not body.has("play_animation")
	ok = ok and rigs.bind_alloy_actor(8, 42, 3).is_empty()
	rigs.calls.clear()
	gob.play_animation.call("stale", 1.0, 0, 0.0)
	ok = ok and rigs.calls.is_empty()
	rigs.unbind_alloy_actor(8, 42)
	rigs.free()
	return ok

func _check_pose() -> bool:
	var a := {"generation":2, "frame":17, "id":3, "x":1, "y":2, "z":3, "forwardX":0.5, "forwardY":0}
	var p := Vector3(1,2,3)
	return Phases.pose_error(a,2,17,3,p,Vector2.RIGHT) == Vector2.ZERO \
		and Phases.pose_error(a,2,17,3,p,Vector2.UP).y > 89.0 \
		and Phases.pose_error(a,2,17,3,p+Vector3.UP,Vector2.RIGHT).x == 1.0 \
		and not Phases.pose_error(a,2,18,3,p,Vector2.RIGHT).is_finite() \
		and not Phases.pose_error(a,3,17,3,p,Vector2.RIGHT).is_finite()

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
	passed = _check_item_slots() and _check_playback() and _check_runs() and _check_pose() and passed
	if passed: print("Alloy actor inputs verified")
	else: push_error("Alloy model admission, wearer scale or playback failed")
	quit(0 if passed else 1)
