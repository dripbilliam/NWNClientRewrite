extends "res://native_session_world.gd"

# Check the session's live settings and collision inputs. The companion
# world check exercises the installed camera and CX dissolve pass.
func _initialize() -> void:
	call_deferred("_check_keyhole_owner")

func _check_keyhole_owner() -> void:
	render_settings = RenderSettings.new()
	configure_keyhole_profile()
	var ok: bool = not render_settings.keyhole_available and not native_camera_obstruction_inputs().keyhole_active
	_alloy_renderer = preload("res://tools/alloy/live_world.gd").new()
	configure_keyhole_profile()
	apply_keyhole_preferences()
	render_settings.keyhole_preferences_changed.connect(apply_keyhole_preferences)
	render_settings.begin_stock_edit()
	ok = ok and render_settings.keyhole_available and keyhole_policy.active()
	render_settings.set_keyhole_preference(0.9, "min-diameter")
	render_settings.set_keyhole_preference(0.3, "max-diameter")
	render_settings.set_keyhole_preference(1.75, "min-z-offset")
	render_settings.set_keyhole_preference(false, "disables-camera-collisions")
	render_settings.set_keyhole_preference(true, "with-tooltip")
	var inputs := native_camera_obstruction_inputs()
	ok = ok and not inputs.keyhole_active and not inputs.disable_with_keyhole \
		and keyhole_policy.values["min-diameter"] == 0.9 and keyhole_policy.values["max-diameter"] == 0.3 \
		and keyhole_policy.values["min-z-offset"] == 1.75
	keyhole_policy.tooltip_edge(true)
	ok = ok and native_camera_obstruction_inputs().keyhole_active
	keyhole_policy.tooltip_edge(false)
	ok = ok and not keyhole_policy.active()
	keyhole_policy.toggle()
	ok = ok and keyhole_policy.active()
	render_settings.set_keyhole_preference(false, "enabled")
	ok = ok and not keyhole_policy.active()
	render_settings.set_keyhole_preference(true, "enabled")
	_alloy_renderer.free()
	_alloy_renderer = null
	configure_keyhole_profile()
	ok = ok and not render_settings.keyhole_available and not native_camera_obstruction_inputs().keyhole_active
	render_settings.free()
	if ok: print("Alloy keyhole preferences verified")
	else: push_error("Wrong keyhole settings or camera inputs")
	quit(0 if ok else 1)
