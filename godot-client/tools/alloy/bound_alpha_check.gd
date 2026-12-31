extends "res://tools/alloy/retained_duration_check.gd"

# Real client clock and alpha publication, including unchanged writes.
const Layer := preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")
const Alpha := preload("res://systems/native_render/visibility/alpha_program.gd")

class Body extends "res://systems/native_render/actor_instance.gd":
	var publications := 0
	var on_write: Callable
	var on_snapshot: Callable
	func renderer_alpha_model_indices() -> Array[int]:
		if on_snapshot.is_valid(): on_snapshot.call()
		return super.renderer_alpha_model_indices()
	func set_renderer_alpha(value: float, indices: Array = [0], flags: bool = false, shift: bool = true) -> bool:
		publications += 1
		if on_write.is_valid(): on_write.call()
		return super.set_renderer_alpha(value, indices, flags, shift)

func _case(period: int):
	return alpha_fixture(root, period, _publish)

static func alpha_fixture(tree_root: Node, period: int, publish: Callable):
	var fx = duration_fixture(tree_root, true, publish)
	fx.tables.progfx.orderedRows[0] = {"Type":"5", "param1":"0.25", "param2":"-1",
		"param5":str(period), "param6":"0.75"}
	fx.world.instances[1].free()
	var body := Body.new()
	body.actor_alpha = Layer.new()
	for i in 17:
		body.actor_alpha.begin_model(i)
		body.renderer_alpha_primary_models.append(i)
	fx.world.add_child(body)
	fx.world.instances[1] = body
	for i in 4: fx.advance(0.016)
	return fx

func _exercise_alpha(period: int) -> void:
	var fx = _case(period)
	var body: Body = fx.world.instances[1]
	var live = fx.entries[3].runtime
	var row: Dictionary = live.definition.programs["0"]
	_check(live._alpha_parameters.get("period") == period, "retained Type 5 parameters")
	for alpha in [0.0, -0.0, 0.25, 0.75, 0.1, 1.0, 1]:
		for counter in [0, 110, 111, 222, 0xffffffff, -1, 2.0]:
			live.state.programRemainingCc = counter
			live.state.alphaPhaseFb = 0
			live.state.field100 = alpha
			live.state.field104 = 0.25 if counter != 222 else 0.1
			var before := body.publications
			var expected := Alpha.update(live._alpha_state(), row, 17, true)
			live.update_bound_alpha(17)
			var after: Dictionary = Alpha.complete_update(expected.state, 17) if period else expected.state
			_check(body.publications == before + 1, "exactly one publication")
			_check(live._alpha_state() == after and live.state.field100 is float and live.state.field104 is float
				and live.state.programRemainingCc is int, "native state and types after publication")
			for index in 17:
				_check(body.actor_alpha.models[index].alpha_word == expected.state.alpha_word, "body part word")
	body.on_write = func():
		live.state.programRemainingCc = 201
		live.state.field100 = 0.125
	live.state.programRemainingCc = 0
	live.update_bound_alpha(17)
	_check(live.state.programRemainingCc == (218 if period else 201) and live.state.field100 == 0.125,
		"publish before live counter update")
	body.on_write = Callable()
	if period == 0:
		# Reenter before the outer call reads its command. The nested
		# publication must never replace the outer scalar or reset live state.
		live.state.field100 = -0.0
		live.state.field104 = 0.25
		live.state.alphaPhaseFb = 0
		var start := body.publications
		body.on_snapshot = func():
			body.on_snapshot = Callable()
			live.state.field100 = 0.75
			live.update_bound_alpha(17)
			_check(body.actor_alpha.models[0].alpha_word == Alpha.word(0.75), "inner alpha")
		live.update_bound_alpha(17)
		_check(body.publications == start + 2 and live.state.field100 == 0.75, "nested alpha publication")
		for index in 17:
			_check(body.actor_alpha.models[index].alpha_word == Alpha.word(-0.0), "outer signed zero")
	var scene: Node = fx.world
	fx.close()
	scene.free()

func _run() -> void:
	_exercise_alpha(0)
	_exercise_alpha(111)
	await process_frame
	if failures.is_empty(): print("Bound alpha checks passed")
	else: printerr(failures.slice(0, 8))
	quit(0 if failures.is_empty() else 1)
