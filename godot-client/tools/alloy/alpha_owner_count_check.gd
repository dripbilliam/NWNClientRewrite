extends RefCounted

const Recorder := preload("res://tools/alloy/work_trace.gd")
const Fixture := preload("res://tools/alloy/bound_alpha_check.gd")
const World := preload("res://systems/native_render/live_world.gd")
const LiveWorld := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Actor := preload("res://systems/native_render/actor_instance.gd")

# Even an otherwise identical subclass must retain selection and lease checks.
class CustomWorld extends LiveWorld:
	pass

class CustomLayer extends "res://systems/native_render/actor_alpha/actor-alpha-owner.gd":
	func set_alpha(value: float, model_indices: Array = [0], gob_flag18 := false, colour_shift := true) -> bool:
		var accepted := super.set_alpha(value, model_indices, gob_flag18, colour_shift)
		model_indices.clear()
		return accepted

static func _install(world: World, body: Actor) -> void:
	body.object_id = 1
	body.actor_alpha = Fixture.Layer.new()
	for index in 17:
		body.actor_alpha.begin_model(index)
		body.renderer_alpha_primary_models.append(index)
	world.add_child(body)
	world.instances[1] = body

static func _matches(body: Actor, value: float) -> bool:
	var word := Fixture.Alpha.word(value)
	for index in 17:
		if body.actor_alpha.models[index].alpha_word != word: return false
	return true

static func run_counts(tree_root: Node, stage: Callable) -> bool:
	if not _world_counts(tree_root, stage, World.new(), "alpha-"): return false
	if not _world_counts(tree_root, stage, LiveWorld.new(), "alpha-live-"): return false
	return _world_counts(tree_root, stage, CustomWorld.new(), "alpha-subclass-")

static func _world_counts(tree_root: Node, stage: Callable, world: World, prefix: String) -> bool:
	# Keep the four real duration clocks and their audio fixture, but use
	# the actual world, actor, model owner and selection methods.
	var fx = Fixture.duration_fixture(tree_root, true, func(_id, _pivot, _rgb, _world): return false)
	var scene: Node = fx.world
	scene.add_child(world)
	world.set_process(false)
	world.desired = fx.world.desired
	world.installed = fx.world.installed
	world.controlled_id = 1
	fx.world = world
	var body := Actor.new()
	_install(world, body)
	fx.tables.progfx.orderedRows[0] = {"Type":"5", "param1":"0.25", "param2":"-1",
			"param5":"0", "param6":"0.75"}
	for tick in 4: fx.advance(0.016)
	var runtime = fx.entries[3].runtime
	var start: int = runtime.clock.frames
	var token: int = stage.call(prefix + "owner")
	var ok := true
	for tick in 32:
		fx.advance(0.016)
		if runtime.clock.frames != start + tick + 1 or not _matches(body, runtime.state.field100): ok = false
	Recorder.end(token, "checked" if ok else "failed")

	# Changing the selection in the first callback affects the nested
	# write immediately. The outer write must finish on its own snapshot.
	token = stage.call(prefix + "nested")
	var nested := []
	var original := body.renderer_alpha_primary_models.duplicate()
	body.actor_alpha.models[0].highlight_state_changed.connect(func():
		body.renderer_alpha_primary_models.assign([1])
		nested.append(fx.update_constant_alpha(3, 1, 0, 0.75).available)
		nested.append(body.actor_alpha.models[1].alpha_word == Fixture.Alpha.word(0.75))
		, CONNECT_ONE_SHOT)
	var outer: Dictionary = fx.update_constant_alpha(3, 1, 0, -0.0)
	body.renderer_alpha_primary_models.assign(original)
	ok = ok and outer.available and nested == [true, true] and _matches(body, -0.0)
	Recorder.end(token, "checked" if ok else "failed")

	# The first touch can emit metadata notifications before publication.
	token = stage.call(prefix + "first-touch")
	body.remove_meta(fx.ACTOR_PROGRAM_TOUCHED)
	var touched: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.625)
	ok = ok and touched.available and body.has_meta(fx.ACTOR_PROGRAM_TOUCHED) and _matches(body, 0.625)
	Recorder.end(token, "checked" if ok else "failed")

	# A custom model owner may mutate the selection it receives.
	token = stage.call(prefix + "custom-layer")
	var saved = body.actor_alpha
	body.actor_alpha = CustomLayer.new()
	for index in 17: body.actor_alpha.begin_model(index)
	var custom_layer: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.375)
	ok = ok and custom_layer.available and body.renderer_alpha_primary_models == original and _matches(body, 0.375)
	body.actor_alpha = saved
	Recorder.end(token, "checked" if ok else "failed")

	# A proven predecessor is writable until its binding changes, including
	# when that change occurs inside a publication. Recheck the actual lease.
	token = stage.call(prefix + "changed")
	world.desired[1].key = "replacement"
	var first: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.5)
	body.actor_alpha.models[0].highlight_state_changed.connect(func():
		world.installed[1] = "replacement"
		, CONNECT_ONE_SHOT)
	var changed: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.25)
	world.desired[1].object.clientKnownLifetime = 2
	var retired: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.75)
	world.desired[1].object.clientKnownLifetime = 1
	ok = ok and first.available and not changed.available and not retired.available and _matches(body, 0.25)
	Recorder.end(token, "checked" if ok else "failed")

	# A custom selector can invalidate the owner before the first write.
	token = stage.call(prefix + "custom")
	var custom := Fixture.Body.new()
	_install(world, custom)
	var initial: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.5)
	custom.on_snapshot = func(): world.desired[1].object.clientKnownLifetime = 2
	var stale: Dictionary = fx.update_constant_alpha(3, 1, 0, 0.75)
	custom.on_snapshot = Callable()
	ok = ok and initial.available and not stale.available and custom.publications == 1 and _matches(custom, 0.5)
	Recorder.end(token, "checked" if ok else "failed")
	world.instances[1] = body
	world.desired[1].object.clientKnownLifetime = 1
	world.desired[1].key = "actor"
	world.installed[1] = "actor"
	fx.close()
	world.instances.clear()
	scene.free()
	return ok
