extends SceneTree

# Check the loading state machine without starting a renderer or session.
# window_world_check.gd supplies the same milestone from real CX presents.
const Loading := preload("res://systems/native_loading_screen.gd")
var _failed := false

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failed = true
		push_error(message)

func _covered(screen: Loading, generation: int, message: String) -> void:
	_check(screen.active and screen.blocks_input() and screen.has_opaque_loading_cover(generation)
		and not screen.compact and screen.get_child_count(true) == 0, message)

func _released(screen: Loading, message: String) -> void:
	_check(not screen.active and not screen.blocks_input() and not screen.has_opaque_loading_cover(screen.epoch), message)

func _run() -> void:
	if DisplayServer.get_name() != "headless":
		push_error("Run first_reveal_check.gd headless")
		quit(1)
		return
	var screen := Loading.new()
	root.add_child(screen)
	var ready := {"terrain":true, "player":true, "camera":true, "entities":true}
	var waiting := ready.merged({"presented":false})
	var shown := ready.merged({"presented":true})

	# Backend-only requests never claim a visible frame.
	screen.set_show_world_while_loading(true)
	screen.begin(10, "dense_a")
	_check(screen.blocks_input() and screen.compact and screen.visible_started < 0
		and not screen.has_opaque_loading_cover(10), "headless entry claimed a loading image")
	screen.advance(10, ready)
	_released(screen, "headless entry waited for a renderer")
	screen.begin(11, "dense_b")
	screen.dismiss_early()
	_check(not screen.blocks_input() and screen.dismissed, "headless dismissal delayed")
	screen.advance(11, ready)
	_released(screen, "headless dismissal never completed")
	screen.reset()

	screen.require_world_present(true)
	screen.begin(-2, "area")
	_check(screen.blocks_input() and not screen.has_opaque_loading_cover(-2)
		and screen.visible_started < 0, "provisional entry predated the first frame")
	screen.native_presented(true)
	_covered(screen, -2, "provisional entry lost the accepted image")
	var initial := screen.visible_started
	screen.begin(20, "dense_a")
	_check(screen.visible_started == initial and not screen.has_opaque_loading_cover(20),
		"provisional admission reset the timer or retained obsolete cover")
	screen.native_presented(true)
	screen.advance(20, ready)
	_check(screen.world_ready(), "CPU readiness incorrectly coupled to CX")
	_covered(screen, 20, "omitted present accepted")
	screen.set_show_world_while_loading(false)
	screen.advance(20, waiting)
	screen.set_show_world_while_loading(true)
	_covered(screen, 20, "compact preference exposed a pending surface")
	# Exercise the actual minimum display interval with a complete world.
	var deadline := Time.get_ticks_msec() + Loading.MINIMUM_VISIBLE_MS + 1000
	while not screen.minimum_visible_time_met() and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(screen.minimum_visible_time_met(), "minimum display interval never elapsed")
	screen.advance(20, waiting)
	_covered(screen, 20, "elapsed timer bypassed first present")
	screen.advance(19, shown)
	_covered(screen, 20, "retired generation released current entry")
	screen.advance(20, shown)
	_released(screen, "complete entry stayed covered")

	screen.begin(21, "dense_b")
	screen.native_presented(true)
	screen.dismiss_early()
	var partial := {"terrain":true, "player":true, "camera":true, "entities":false, "presented":false}
	screen.advance(21, partial)
	_covered(screen, 21, "early dismissal bypassed first present")
	screen.advance(21, partial.merged({"camera":false, "presented":true}, true))
	_check(screen.blocks_input() and not screen.world_ready(), "present bypassed camera readiness")
	screen.advance(21, partial.merged({"presented":true}, true))
	_released(screen, "deferred dismissal lost after present")

	screen.begin(22, "dense_a")
	screen.dismiss_early()
	screen.advance(22, waiting)
	screen.begin(23, "dense_b")
	screen.native_presented(true)
	screen.advance(22, shown)
	_covered(screen, 23, "previous area exposed the replacement")
	screen.advance(23, partial.merged({"presented":true}, true))
	_check(screen.blocks_input(), "previous dismissal leaked into replacement")
	screen.dismiss_early()
	screen.reset()
	_check(not screen.world_ready() and not screen.blocks_input() and not screen.has_opaque_loading_cover(23),
		"disconnect retained readiness")
	# A new connection may reuse a generation. The previous state cannot
	# count as a frame, a pending dismissal, or a valid camera.
	screen.begin(23, "dense_b")
	_check(screen.visible_started < 0 and not screen.has_opaque_loading_cover(23), "rejoin inherited old coverage")
	screen.native_presented(true)
	screen.advance(23, waiting)
	_covered(screen, 23, "rejoin inherited old reveal")
	screen.advance(23, partial.merged({"presented":true}, true))
	_check(screen.blocks_input(), "disconnect retained dismissal")
	screen.advance(23, shown.merged({"errors":["area failed"]}))
	_check(screen.blocks_input() and not screen.compact and not screen.has_opaque_loading_cover(23)
		and not screen.error.is_empty(), "failed area released input")
	screen.advance(23, shown)
	_released(screen, "rejoin unable to reveal")
	screen.free()
	# A compact status keeps the modal lease until gameplay can be admitted.
	var native := Loading.new()
	root.add_child(native)
	native.require_world_present(true)
	native.set_show_world_while_loading(true)
	native.begin(24, "dense_a")
	native.advance(24, waiting)
	native.native_presented(false)
	_check(native.get_class() == "Node" and native.get_child_count(true) == 0 and native.visible_started < 0
		and not native.has_opaque_loading_cover(24), "pending artwork counted as an opaque CX panel")
	native.native_presented(true)
	_check(native.has_opaque_loading_cover(24) and not native.compact and native.blocks_input(),
		"full CX cover lost while awaiting first present")
	native.advance(24, partial.merged({"presented":true}, true))
	native.native_presented(true)
	_check(native.compact and not native.has_opaque_loading_cover(24) and native.blocks_input(),
		"compact CX status granted control before admission")
	native.advance(24, shown.merged({"errors":["area failed"]}))
	_check(not native.compact and native.blocks_input() and "area failed" in native.native_description,
		"failed area lost the native loading error or input gate")
	native.advance(24, shown)
	_check(not native.blocks_input() and not native.has_opaque_loading_cover(24),
		"native load retained the cover after release")
	native.reset()
	native.free()
	if not _failed: print("Alloy first reveal loading checks passed")
	quit(1 if _failed else 0)
