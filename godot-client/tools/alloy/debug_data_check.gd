extends SceneTree

# Detached selector, isolated files, no server and no playback. Commands go
# through the ordinary data owner, including stale scope and source checks.
const DebugData = preload("res://systems/native_debug_data.gd")
const Selector = preload("res://tools/alloy/cx_debug_selector.gd")
const Settings = preload("res://systems/native_render_settings.gd")
const Identity = preload("res://systems/native_data/player_identity.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Streams = preload("res://systems/native_server_audio_streams.gd")

var _failed := false
var _folder := ""
var _admitted := false
var _scope := {}
var _streams
var _catalog
var _requests := 0
var _delivered := {}
var _received_sample := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> bool:
	if not ok:
		_failed = true
		printerr("Debug selector data: " + reason)
	return ok

func _capture(message: Dictionary) -> void:
	_requests += 1
	_received_sample = message.get("password") == "x".repeat(254)
	# Keep only the original reference so removal after synchronous delivery
	# can be verified without copying the temporary input.
	_delivered = message

func _scope_for_login() -> Dictionary:
	return {"connection":2, "generation":4, "areaId":71, "actorId":90, "gameMasterPermission":{
		"source":Identity.INITIAL_PERMISSION, "permission":0, "field114":null, "parameter":null}}

func _dm(data, scope: Array, allowed: bool, reason: String, length := 254) -> void:
	var before := _requests
	var event := {"kind":"dm", "scope":scope.duplicate(), "password":"x".repeat(length)}
	_expect(data.dispatch(event) == allowed and _requests == before + int(allowed), reason)
	_expect(not event.has("password") and not _delivered.has("password"), "DM input retained on " + reason)
	_delivered.erase("password")

func _roles(data) -> bool:
	_expect(data.snapshot(false, false, true).scope.is_empty(), "missing player offered DM actions")
	var login := [2, 4, 71, 90, false]
	_dm(data, login, false, "missing owner")
	_scope = _scope_for_login()
	_expect(data.snapshot(false, false, true).scope == login, "initial player scope")
	_dm(data, login, false, "oversized input", 255)
	_dm(data, login, true, "current player login")
	_expect(_received_sample and _delivered == {"kind":"native-player-dm-login", "connection":2,
		"generation":4, "areaId":71, "actorId":90}, "login envelope")
	for key in ["connection", "generation", "areaId", "actorId"]:
		_scope = _scope_for_login()
		data.snapshot(false, false, true)
		_scope[key] += 1
		_dm(data, login, false, "changed " + key)
	for key in ["areaId", "actorId"]:
		_scope = _scope_for_login()
		_scope[key] = Identity.INVALID
		_expect(data.snapshot(false, false, true).scope.is_empty(), "invalid " + key + " accepted")
		_dm(data, login, false, "invalid " + key)
	_scope = _scope_for_login()
	_scope.gameMasterPermission.permission = 1
	_expect(data.snapshot(false, false, true).scope.is_empty(), "unverified grant accepted")
	_dm(data, login, false, "malformed permission")
	_scope = _scope_for_login()
	data.snapshot(false, false, true)
	_scope.gameMasterPermission = {"source":Identity.RECEIVED_PERMISSION, "permission":1, "field114":1, "parameter":1}
	var logout := [2, 4, 71, 90, true]
	_dm(data, login, false, "changed role")
	_dm(data, logout, false, "unpublished role")
	_expect(data.snapshot(false, false, true).scope == logout, "received grant")
	_dm(data, logout, true, "granted player logout")
	_expect(not _received_sample and _delivered == {"kind":"native-player-dm-logout", "connection":2,
		"generation":4, "areaId":71, "actorId":90}, "logout leaked input")
	_expect(data.snapshot(false, false, false).scope.is_empty(), "hidden DM scope")
	_dm(data, logout, false, "hidden DM request")
	data.snapshot(false, false, true)
	data.reset()
	_dm(data, logout, false, "retired DM request")
	_scope.clear()
	return _requests == 2

func _resources(data) -> bool:
	var file := FileAccess.open(_folder.path_join("trial_table.2da"), FileAccess.WRITE)
	if not _expect(file != null, "isolated table fixture"): return false
	file.store_string("2DA V2.0\n\nValue\n0 1\n")
	file.close()
	_catalog = Catalog.new()
	if not _expect(_catalog.mount_directory(_folder, 37, [2017]), "mount disposable resource"): return false
	var state: Dictionary = data.snapshot(true, false, false)
	_expect(not state.metrics.is_empty() and state.sources == _catalog.debug_mounted_sources()
		and state.sources.size() == 1 and state.sources[0].entries == 1 and state.sources[0].priority == 37,
		"catalog source unavailable")
	_expect(data.snapshot(false, false, false).sources.is_empty(), "hidden catalog disclosure")
	_catalog = null
	return _expect(data.snapshot(true, false, false).sources.is_empty(), "retired source still listed")

func _silent() -> AudioStreamWAV:
	var clip := AudioStreamWAV.new()
	clip.mix_rate = 8000
	clip.format = AudioStreamWAV.FORMAT_8_BITS
	var bytes := PackedByteArray()
	bytes.resize(800)
	clip.data = bytes
	return clip

func _owner(clip: AudioStreamWAV):
	var owner := Streams.new()
	var slot := Streams.Slot.new()
	slot.name = "trial"
	slot.active = true
	slot.player = AudioStreamPlayer.new()
	owner.add_child(slot.player)
	slot.player.stream = clip
	owner.slots[3] = slot
	return owner

func _command(state: Dictionary, command: String, value: Variant = null) -> Dictionary:
	return {"kind":"stream", "source":state.source, "slot":3, "playback":state.streams[0].playback,
		"command":command, "value":value}

func _sound(data) -> bool:
	var clip := _silent()
	var first = _owner(clip)
	var second = _owner(clip)
	_streams = first
	var state: Dictionary = data.snapshot(false, true, false)
	if _expect(state.streams.size() == 1 and state.streams[0].slot == 3 and state.streams[0].playback == clip.get_instance_id()
			and state.maxGain == Streams.MAX_GAIN, "active stream slot"):
		var gain := _command(state, "gain", 24.0)
		_expect(data.dispatch(gain) and first.slots[3].current_gain == 24, "current stream gain")
		first.slots[3].fade = Streams.Fade.GAIN
		_expect(not data.dispatch(_command(state, "gain", 64.0)) and first.slots[3].current_gain == 24, "gain during fade")
		first.slots[3].fade = Streams.Fade.NONE
		_expect(not data.dispatch(_command(state, "seek", 2.0)), "seek outside clip")
		_streams = second
		_expect(not data.dispatch(gain) and second.slots[3].current_gain == Streams.MAX_GAIN, "stale stream owner")
		var after: Dictionary = data.snapshot(false, true, false)
		_expect(after.source != state.source and not data.dispatch(gain), "same slot and playback on different owner")
		var stale := _command(after, "reset")
		second.slots[3].player.stream = _silent()
		_expect(not data.dispatch(stale) and second.slots[3].active, "superseded playback")
		after = data.snapshot(false, true, false)
		var reset := _command(after, "reset")
		data.snapshot(false, false, false)
		_expect(not data.dispatch(reset), "hidden sound command")
		after = data.snapshot(false, true, false)
		reset = _command(after, "reset")
		data.reset()
		_expect(not data.dispatch(reset), "retired sound command")
		var current: Dictionary = data.snapshot(false, true, false)
		_expect(current.source != after.source and data.dispatch(_command(current, "reset"))
			and data.snapshot(false, true, false).streams.is_empty(), "replacement reset")
	_streams = null
	first.close()
	second.close()
	first.free()
	second.free()
	return true

func _runtime() -> bool:
	var layout := _folder.path_join("layout.cfg")
	var prefs := Settings.new()
	prefs.preference_path = _folder.path_join("options.cfg")
	var debug := Selector.new()
	debug.configure(layout, func(): return _admitted, prefs.toggle_debug_selector_shortcut,
		func(): return _catalog, func(): return _streams, func(): return _scope, _capture)
	prefs.debug_selector_visibility_changed.connect(debug.set_preference)
	debug.set_preference(false)
	var key := InputEventKey.new()
	key.keycode = KEY_F12
	key.pressed = true
	key.ctrl_pressed = true
	key.shift_pressed = true
	_expect(not debug.handle_input(key) and not debug.wanted, "shortcut outside admitted frame")
	_admitted = true
	key.echo = true
	_expect(not debug.handle_input(key), "repeated shortcut")
	key.echo = false
	key.pressed = false
	_expect(not debug.handle_input(key), "key release consumed")
	key.pressed = true
	key.shift_pressed = false
	_expect(not debug.handle_input(key), "one modifier accepted")
	key.shift_pressed = true
	key.physical_keycode = KEY_F11
	_expect(not debug.handle_input(key), "ignored physical key")
	key.physical_keycode = KEY_F12
	key.keycode = KEY_F11
	_expect(debug.handle_input(key) and prefs.debug_selector_visible and debug.wanted, "physical shortcut did not open")
	var saved := ConfigFile.new()
	_expect(saved.load(prefs.preference_path) == OK and saved.get_value("debug.panel", "visible", false) == true,
		"shortcut preference not stored")
	key.physical_keycode = 0
	key.keycode = KEY_F12
	_expect(debug.handle_input(key) and not prefs.debug_selector_visible and not debug.wanted, "logical shortcut did not close")
	debug.set_preference(true)
	debug.apply_event({"kind":"layout", "x":30, "y":40, "resman":false, "sound":true, "dm":false})
	# A playback ObjectID can exceed JSON's exact float range. Only the
	# original decimal token should reach the active playback.
	_streams = _owner(_silent())
	var state: Dictionary = debug._data.snapshot(false, true, false)
	var command := _command(state, "gain", 45.0)
	var rounded: Dictionary = JSON.parse_string(JSON.stringify(command))
	debug.apply_event(rounded)
	_expect(_streams.slots[3].current_gain == Streams.MAX_GAIN, "rounded playback accepted")
	command.playback = str(command.playback)
	var precise: Dictionary = JSON.parse_string(JSON.stringify(command))
	debug.apply_event(precise)
	_expect(_streams.slots[3].current_gain == 45, "exact playback lost across event boundary")
	_streams.close()
	_streams.free()
	_streams = null
	debug.apply_event({"kind":"layout", "x":30, "y":40, "resman":true, "sound":false, "dm":true})
	_expect(debug.position == Vector2(30, 40) and debug.children_state.get(&"ResMan", {}).get("enabled") == true
		and debug.children_state.get(&"Sound", {}).get("enabled") == false
		and debug.children_state.get(&"DM", {}).get("enabled") == true, "selector layout")
	debug.apply_event({"kind":"close"})
	_expect(not debug.wanted, "title close retained selector")
	var children: Dictionary = debug.children_state.duplicate(true)
	debug.free()
	var reopened := Selector.new()
	reopened.configure(layout, func(): return _admitted, prefs.toggle_debug_selector_shortcut,
		func(): return _catalog, func(): return _streams, func(): return _scope, _capture)
	_expect(reopened.position == Vector2(30, 40) and reopened.children_state == children, "layout not restored")
	reopened.free()
	prefs.free()
	return true

func _shortcut_focus(label: String, lost: int, gained: int) -> void:
	# Session admission remains valid across a focus change. A closed selector
	# has no renderer pump to clear its loss-of-focus guard on return.
	var prefs := Settings.new()
	prefs.preference_path = _folder.path_join("options.cfg")
	var selector := Selector.new()
	selector.configure("", func(): return true, prefs.toggle_debug_selector_shortcut,
		Callable(), Callable(), Callable(), Callable())
	prefs.debug_selector_visibility_changed.connect(selector.set_preference)
	var key := InputEventKey.new()
	key.keycode = KEY_F12
	key.pressed = true
	key.ctrl_pressed = true
	key.shift_pressed = true
	_expect(selector.handle_input(key) and selector.wanted and prefs.debug_selector_visible,
		label + " shortcut before focus loss")
	_expect(selector.handle_input(key) and not selector.wanted and not prefs.debug_selector_visible,
		label + " shortcut did not close")
	selector.notification(lost)
	var saved := ConfigFile.new()
	_expect(not selector.handle_input(key) and not selector.wanted and not prefs.debug_selector_visible,
		label + " shortcut while unfocused")
	_expect(saved.load(prefs.preference_path) == OK and saved.get_value("debug.panel", "visible", true) == false,
		label + " shortcut persisted while unfocused")
	selector.notification(gained)
	_expect(selector.handle_input(key) and selector.wanted and prefs.debug_selector_visible,
		label + " shortcut after focus return")
	_expect(saved.load(prefs.preference_path) == OK and saved.get_value("debug.panel", "visible", false) == true,
		label + " restored shortcut preference")
	selector.free()
	prefs.free()

class Underlying extends Node:
	var keys := 0
	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed: keys += 1

func _root_input() -> void:
	var owner := preload("res://tools/alloy/live_world.gd")
	if not GDExtensionManager.is_extension_loaded(owner.EXTENSION):
		_expect(GDExtensionManager.load_extension(owner.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "load extension")
	for method in [&"debug_sync", &"debug_event", &"debug_pointer", &"debug_close", &"debug_key", &"startup_draw", &"startup_close"]:
		_expect(ClassDB.class_has_method(owner.BACKEND, method), "missing native entry " + method)
	var under := Underlying.new()
	root.add_child(under)
	var selector := Selector.new()
	selector.configure("", func(): return true, selector.set_preference.bind(true),
		Callable(), Callable(), Callable(), Callable())
	root.add_child(selector)
	var key := InputEventKey.new()
	key.keycode = KEY_F12
	key.pressed = true
	root.push_input(key, true)
	_expect(under.keys == 1 and not selector.wanted, "unmodified F12 was swallowed")
	key = key.duplicate()
	key.ctrl_pressed = true
	key.shift_pressed = true
	root.push_input(key, true)
	_expect(under.keys == 1 and selector.wanted, "selector shortcut reached underlying input")
	_expect(selector.get_child_count() == 0 and not is_instance_of(selector, CanvasItem), "Godot selector created")
	selector.free()
	under.free()

func _secondary_input() -> void:
	var selector := Selector.new()
	for button in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]:
		_expect(not selector._secondary_button(button, true, false), "debug stole an outside press")
		_expect(not selector._secondary_button(button, false, true), "debug swallowed a foreign release")
		_expect(selector._secondary_button(button, true, true), "debug press leaked through")
		_expect(selector._secondary_button(button, false, false), "debug release leaked outside")
		_expect(not selector._secondary_button(button, false, true), "debug consumed the same release twice")
	_expect(selector._secondary_button(MOUSE_BUTTON_RIGHT, true, true), "debug press before close")
	selector._close()
	_expect(not selector._secondary_button(MOUSE_BUTTON_RIGHT, false, true), "debug retained press after close")
	selector.free()

func _run() -> void:
	var base := ProjectSettings.globalize_path("res://../.cache/alloy-host").simplify_path()
	_folder = base.path_join("debug-check-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DisplayServer.get_name() != "headless" or DirAccess.make_dir_recursive_absolute(base) != OK \
			or DirAccess.make_dir_absolute(_folder) != OK:
		printerr("Debug selector check requires headless mode and a new private cache directory")
		quit(1)
		return
	var data := DebugData.new()
	data.configure(func(): return _catalog, func(): return _streams, func(): return _scope, _capture)
	_expect(_resources(data), "resource proof incomplete")
	_expect(_roles(data), "DM request proof incomplete")
	_expect(_sound(data), "sound proof incomplete")
	data.reset()
	_expect(_runtime(), "selector proof incomplete")
	_shortcut_focus("window", Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_shortcut_focus("application", Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_root_input()
	_secondary_input()
	for name in ["trial_table.2da", "options.cfg", "layout.cfg"]:
		var path := _folder.path_join(name)
		if FileAccess.file_exists(path): _expect(DirAccess.remove_absolute(path) == OK, "test file cleanup")
	_expect(DirAccess.remove_absolute(_folder) == OK, "private directory cleanup")
	if not _failed: print("Alloy debug selector data verified")
	quit(1 if _failed else 0)
