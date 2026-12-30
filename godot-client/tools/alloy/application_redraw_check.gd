extends SceneTree

const Redraw := preload("res://tools/alloy/application_redraw.gd")
const DropTrace := preload("res://tools/alloy/frame_drop.gd")
const CameraController := preload("res://systems/camera_controller.gd")
const CameraState := preload("res://systems/game_camera_state.gd")

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _listener() -> void:
	pass

func _run() -> void:
	var original := OS.low_processor_usage_mode
	var delay := OS.low_processor_usage_mode_sleep_usec
	OS.low_processor_usage_mode = false
	OS.low_processor_usage_mode_sleep_usec = 6900
	var app := Redraw.new()
	_check(Redraw.can_reuse(0) and not Redraw.can_reuse(120), "uncapped only")
	RenderingServer.frame_pre_draw.connect(DropTrace.before_draw)
	_check(Redraw.can_reuse(0), "passive draw observer")
	RenderingServer.frame_post_draw.connect(_listener)
	_check(not Redraw.can_reuse(0), "pending capture")
	RenderingServer.frame_post_draw.disconnect(_listener)
	RenderingServer.frame_pre_draw.connect(_listener)
	_check(not Redraw.can_reuse(0), "additional pre-draw listener")
	RenderingServer.frame_pre_draw.disconnect(DropTrace.before_draw)
	_check(not Redraw.can_reuse(0), "unrecognized pre-draw listener")
	RenderingServer.frame_pre_draw.disconnect(_listener)

	app._reuse(1000)
	_check(not OS.low_processor_usage_mode, "initial refresh")
	app._reuse(1001)
	_check(OS.low_processor_usage_mode and OS.low_processor_usage_mode_sleep_usec == 0, "no idle delay")
	app.restore()
	_check(not OS.low_processor_usage_mode and OS.low_processor_usage_mode_sleep_usec == 6900, "restored")
	app._reuse(1250)
	_check(not OS.low_processor_usage_mode, "periodic refresh")
	app._reuse(1251)
	app.cancel()
	app._reuse(1252)
	_check(not OS.low_processor_usage_mode and OS.low_processor_usage_mode_sleep_usec == 6900, "reset on cancel")
	OS.low_processor_usage_mode = true
	_check(not Redraw.can_reuse(0), "idle setting already active")
	app.cancel()
	_check(OS.low_processor_usage_mode and OS.low_processor_usage_mode_sleep_usec == 6900, "existing policy")
	OS.low_processor_usage_mode = false
	app._reuse(1253)
	app._reuse(1254)
	OS.low_processor_usage_mode_sleep_usec = 3000
	app.restore()
	_check(OS.low_processor_usage_mode and OS.low_processor_usage_mode_sleep_usec == 3000, "new policy")
	OS.low_processor_usage_mode = original
	OS.low_processor_usage_mode_sleep_usec = delay
	_camera()
	if failures == 0: print("Alloy application redraw and follow verified")
	quit(1 if failures else 0)

func _camera() -> void:
	var controller := CameraController.new()
	var cam := Camera3D.new()
	root.add_child(cam)
	controller.camera = cam
	controller.follow_state = CameraState.new()
	controller.follow_state.state = {"flags": 0}
	controller._follow_owner = cam.get_instance_id()
	for step in 3:
		var fov := 71.0 if step < 2 else 72.0
		controller._alloy_prepared = true
		controller.apply_alloy_follow([1,0,0,0,0,0,0, 1.0 + step,2.0,3.0,1.0,0.0,0.0,0.0,
				fov, 4.0,5.0 + step,6.0,0.0,30.0,7.0,0,0])
		_check(cam.fov == fov and cam.global_position == Vector3(1 + step,3,-2), "camera view")
		_check(controller.target == Vector3(4,6,-5 - step) and controller.alloy_follow_error.is_empty()
				and controller._alloy_solved and not controller._alloy_prepared, "follow step")
	cam.free()
	controller.free()
