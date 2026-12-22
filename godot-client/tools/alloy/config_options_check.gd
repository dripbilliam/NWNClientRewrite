extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Config := preload("res://tools/alloy/cx_config.gd")
const GodotOptions := preload("res://systems/native_stock_options.gd")
var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> void:
	if ok: return
	_failed = true
	printerr(reason)

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-local-options")
	if scratch == null:
		quit(1)
		return
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("layout.cfg")
	var seed := ConfigFile.new()
	seed.set_value("graphics.water", "shiny", false)
	seed.set_value("graphics.stats", "enabled", true)
	seed.set_value("presentation", "show_server_ping", true)
	seed.set_value("presentation", "show_asset_streaming", true)
	seed.set_value("enhancements", "block_gameplay_input_in_options", true)
	if seed.save(path) != OK:
		quit(1)
		return
	var owner := Settings.new()
	root.add_child(owner)
	owner.native_config = true
	owner.alloy_spellbook = true
	owner.alloy_nameplates = true
	owner.alloy_interact = true
	owner.setup(path, layout)
	owner.use_alloy_shiny_water()
	var panel := Config.new()
	root.add_child(panel)
	panel.setup(owner, layout)
	var draft := panel._draft
	var requests: Array[Dictionary] = []
	draft.identity_request = func(request: Dictionary): requests.append(request)
	draft.open()
	_expect(owner.content == null and owner.client_option_nodes.is_empty(), "Legacy window still assembled")
	var snapshot := FileAccess.get_file_as_bytes(path)
	var fields := {}
	var settings: Dictionary = JSON.parse_string(panel._data())
	for row: Dictionary in settings.fields:
		_expect(not fields.has(row.id), "Duplicate settings ID " + row.id)
		fields[row.id] = row
		match row.kind:
			"choice": _expect(not row.choices.is_empty(), "No choices " + row.id)
			"check": _expect(row.value is bool, "Missing toggle " + row.id)
			"text", "status": _expect(row.value is String, "Missing editable value " + row.id)
			"number": _expect(row.value is float and row.step >= 0, "Invalid number " + row.id)
			"action": pass
			_: _expect(false, "Unknown setting " + row.id)
	_expect(not fields.stock_shiny_water.disabled and not fields.stock_shiny_water.value
			and fields["client/water_wave_quality"].disabled and fields["client/water_reflection_quality"].disabled,
			"Incorrect water availability")
	_expect(fields.player_name.disabled and requests.size() == 1, "Missing identity read")
	for key in ["drawer_context_menu", "backpack_search_enabled", "chat_settings", "chat_enhancements_enabled",
			"radial_hide_icons", "nui_smooth_scroll"]:
		_expect(not fields.has("client/" + key), "Legacy preference registered " + key)
	_expect(not fields.has("graphics_statistics") and not fields.has("client/show_server_ping")
			and not draft.defaults.has("graphics_statistics") and not draft.setters.has("graphics_statistics")
			and not draft.values().has("graphics_statistics") and not owner.stock_edit_originals.has("graphics_statistics")
			and not panel._client._actions.has("show_server_ping") and not fields.has("client/show_asset_streaming")
			and not panel._client._actions.has("show_asset_streaming"),
			"Wrong owner for FPS, ping or streaming controls")
	var notifications := []
	owner.graphics_statistics_changed.connect(func(enabled): notifications.append(enabled))
	owner.performance_indicators_changed.connect(func(ping, _streaming): notifications.append(ping))
	_expect(not owner.graphics_statistics_enabled and not owner.show_server_ping and not owner.show_asset_streaming, "Alloy loaded Godot HUD readouts")
	owner.set_graphics_statistics(true)
	owner._set_client_feature_toggle(true, "show_server_ping")
	owner._set_client_feature_toggle(false, "show_server_ping")
	owner._set_client_feature_toggle(true, "show_asset_streaming")
	owner._set_client_feature_toggle(false, "show_asset_streaming")
	_expect(not owner.graphics_statistics_enabled and not owner.show_server_ping and not owner.show_asset_streaming and notifications.is_empty(),
			"Alloy accepted a retired HUD readout callback")
	var before: Dictionary = owner.window_appearance.duplicate(true)
	panel._action("client/window_appearance", true)
	_expect(JSON.parse_string(panel._data()).auxiliary, "Window preset is missing")
	panel._action("appearance/enabled", not before.enabled)
	panel._action("@cancel", null)
	_expect(before == owner.window_appearance and draft.can_cancel(), "Closing utility appearance changed parent")
	var old: int = requests[0].requestId
	panel._action("stock_shiny_water", true)
	panel._action("client/block_gameplay_input_in_options", false)
	_expect(owner.stock_shiny_water and not owner.block_gameplay_input_in_options, "Missing live draft")
	draft.request_cancel()
	_expect(owner.stock_edit_originals.is_empty() and not owner.stock_shiny_water and owner.block_gameplay_input_in_options
			and FileAccess.get_file_as_bytes(path) == snapshot, "Cancelled options leaked")
	draft.open()
	draft.receive_player_name({"requestId":old, "accepted":true, "name":"Previous"})
	_expect(draft.identity_loading and not draft.identity_ready, "Late name reached the reopened editor")
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":true, "name":"Current"})
	_expect(draft.identity_ready and draft.values().player_name == "Current", "Missing new player name")
	panel._action("stock_shiny_water", true)
	panel._action("player_name", "New")
	draft.save()
	_expect(draft.identity_saving and not draft.can_cancel() and requests.back().operation == "save"
			and FileAccess.get_file_as_bytes(path) == snapshot, "Commit outran identity acceptance")
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":false, "text":"Name rejected"})
	_expect(draft.can_save() and draft.error == "Name rejected" and FileAccess.get_file_as_bytes(path) == snapshot,
			"A rejected save changed preferences")
	draft.save()
	draft.receive_player_name({"requestId":requests.back().requestId, "accepted":true, "name":"New"})
	_expect(owner.stock_edit_originals.is_empty() and seed.load(path) == OK and seed.get_value("graphics.water", "shiny"),
			"Accepted save did not commit the setting")
	draft.open()
	panel._action("client/window_appearance", true)
	panel._action("appearance/enabled", not before.enabled)
	panel._action("@save", null)
	_expect(owner.window_appearance.enabled != before.enabled and draft.can_cancel(), "Missing applied utility preset")
	draft.request_cancel()
	panel.free()
	owner.free()
	var godot := Settings.new()
	root.add_child(godot)
	godot.setup(path, layout)
	var options := GodotOptions.new()
	root.add_child(options)
	options.setup(godot, layout)
	options.open()
	_expect(options.controls.graphics_statistics.button_pressed and godot.client_option_nodes.show_server_ping_toggle.button_pressed
			and godot.client_option_nodes.show_asset_streaming_toggle.button_pressed,
			"Alloy changed an independent Godot status preference")
	options.request_cancel()
	options.free()
	godot.free()
	if not _failed: print("Local settings verified ", fields.size(), " declarations, cancel, stale identity, reject and commit")
	quit(1 if _failed else 0)
