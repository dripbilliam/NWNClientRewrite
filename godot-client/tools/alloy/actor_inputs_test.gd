extends SceneTree
const Actor := preload("res://systems/native_render/actor_instance.gd")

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
	if passed: print("Alloy actor inputs verified")
	else: push_error("Alloy model admission or wearer scale failed")
	quit(0 if passed else 1)
