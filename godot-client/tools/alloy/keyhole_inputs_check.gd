extends "res://native_session_world.gd"

# Exercise the real session profile path with an installed archive. Run
# each startup selection in a fresh process so shader globals cannot leak.
func _initialize() -> void:
	call_deferred("_check_keyhole_owner")

func _check_keyhole_owner() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var archive := preload("res://systems/native_data/resource_catalog.gd").new()
	if not archive.mount_key(install.path_join("data/nwn_base.key"), install, 1):
		push_error("Missing installed keyhole archive")
		quit(1)
		return
	var godot := "--godot" in OS.get_cmdline_user_args()
	if not godot: _alloy_renderer = preload("res://tools/alloy/live_world.gd").new()
	render_settings = RenderSettings.new()
	render_pool.native_lighting = true
	configure_keyhole_profile(archive)
	apply_keyhole_preferences()
	var ok := KeyholeShader.loaded() == godot and KeyholeShader._registered == godot
	if not godot:
		ok = ok and KeyholeShader.profile.is_empty() and render_settings.keyhole_available
		var before := keyhole_policy.active()
		keyhole_policy.toggle()
		apply_keyhole_preferences()
		ok = ok and keyhole_policy.active() != before and not KeyholeShader.draw_active()
	else:
		ok = ok and render_settings.keyhole_available
	print("Keyhole ownership godot=", godot, " profile=", KeyholeShader.loaded(),
			" globals=", KeyholeShader._registered)
	if is_instance_valid(_alloy_renderer): _alloy_renderer.free()
	render_settings.free()
	if ok: print("Keyhole shader ownership verified")
	else: push_error("Wrong keyhole shader owner")
	quit(0 if ok else 1)
