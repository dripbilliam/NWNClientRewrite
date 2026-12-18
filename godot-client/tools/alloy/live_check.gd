extends Node
## Local integration check using the normal browser, character chooser and
## disconnect controls. The only terrain input comes from the live area.
const ENDPOINT := "127.0.0.1:5123"
const CHARACTER := "installed:wizard.bic"
var session
var result := {"success": false, "visits": []}
var step := ""
var deadline := 0
var prior_view := -1
var previous_connection := -1
var filter_connection := -1
var profile_submitted := false
var _first_axis := Vector3.ZERO
var _peak := 0.0
var _start_frames := 0
var _ready_at := 0

func _ready() -> void:
	session = get_tree()
	session.report.alloy_live_check = result
	if not OS.get_cmdline_user_args().has("--alloy-live-check") or DisplayServer.get_name() == "headless":
		_fail("Expected explicit Alloy live check")
		return
	result.screen = session.root.current_screen
	_advance("main menu")

func _advance(next: String, seconds := 75) -> void:
	step = next
	result.step = step
	deadline = Time.get_ticks_msec() + seconds * 1000
	_record()
	print("ALLOY live • ", step)

func _record() -> void:
	var path := str(session.args.report).trim_suffix(".json") + ".alloy.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(result))
		file.close()

func _fail(reason: String) -> void:
	set_process(false)
	result.failure = reason
	_record()
	session.fail("Alloy live check • " + step + " • " + reason)

func _process(_delta: float) -> void:
	if session.closing: return
	if Time.get_ticks_msec() >= deadline:
		_fail("Timed out")
		return
	if session.root.current_screen == DisplayServer.get_primary_screen():
		_fail("Lost the secondary display")
		return
	var renderer = session._alloy_renderer
	if not session.root.disable_3d or not is_instance_valid(renderer) or is_instance_valid(session._custom_renderer):
		_fail("Renderer ownership changed")
		return
	var menu = session.render_menu
	var browser = session.server_browser
	var lobby = session.character_lobby
	match step:
		"main menu":
			if not session.report.get("startup_menu", {}).get("ready", false) or not is_instance_valid(menu) or not is_instance_valid(menu.pregame):
				return
			if not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree():
				return
			prior_view = browser.view_id
			profile_submitted = false
			_advance("multiplayer")
			menu.pregame.main.buttons.multibutton.pressed.emit()
		"multiplayer":
			if browser.view_id <= prior_view or browser.state.get("busy", true):
				return
			if browser.profile_first:
				var dialog = browser.profile_dialog
				if not profile_submitted and is_instance_valid(dialog) and dialog.layout_ready and dialog.is_visible_in_tree() and not dialog.pending:
					profile_submitted = true
					dialog.edits.pnameeditbox.text = "AlloyLiveCheck"
					dialog.buttons.passwordcheck.set_pressed_no_signal(false)
					dialog.invoke("okbutton")
				return
			if not is_instance_valid(browser.entry_menu) or not browser.entry_menu.layout_ready or not browser.entry_menu.is_visible_in_tree():
				return
			if not browser.state.get("localOnly", false) or browser.state.get("canDiscover", true):
				_fail("Expected an isolated local browser")
				return
			if browser.entry_menu.buttons.dirconnectbutton.disabled:
				return
			_advance("direct connect")
			browser.entry_menu.buttons.dirconnectbutton.pressed.emit()
		"direct connect":
			if not is_instance_valid(browser.direct_dialog) or not browser.direct_dialog.is_visible_in_tree() or browser.state.get("busy", true):
				return
			_advance("character chooser", 75)
			browser.direct_dialog.edits.ipeditbox.text = ENDPOINT
			browser.direct_dialog.invoke("okbutton")
		"character chooser":
			if not lobby.state.get("connected", false) and not lobby.state.get("busy", false) and not str(lobby.state.get("error", "")).is_empty():
				_fail("The local server connection was rejected")
				return
			if lobby.connection != session.session_connection or not lobby.can_select():
				return
			var chooser = lobby.native_chooser
			if not is_instance_valid(chooser) or not chooser.layout_ready or not chooser.is_visible_in_tree():
				return
			if not lobby.state.get("choices", []).any(func(row): return row.get("key") == CHARACTER):
				_fail("Installed test wizard is unavailable")
				return
			if not chooser.row_keys.has(CHARACTER):
				if not chooser.show_pregenerated and not chooser.pregen.disabled and filter_connection != lobby.connection:
					filter_connection = lobby.connection
					session.expose_local_fixture(chooser, lobby.connection)
				return
			if not chooser.automatic_selection.is_empty() or not lobby.native_selection.is_empty():
				return
			if lobby.connection == previous_connection:
				_fail("Reused the previous connection")
				return
			previous_connection = lobby.connection
			_advance("enter world", 100)
			lobby.choose_native(CHARACTER, true)

		"enter world":
			var world = session.world
			if not is_instance_valid(world) or world.retiring or world.closed or world.generation != session.epoch: return
			if not world.ready_for_control() or not world.terrain.done or not world.object_visuals_complete(): return
			if is_instance_valid(session.loading_screen) and session.loading_screen.blocks_input(): return
			var current: Dictionary = renderer.stats()
			if int(current.get("frames", 0)) < 8: return
			if int(current.generation) != session.epoch or int(current.tiles) != world.terrain.definition.tiles.size() or int(current.tiles) != 100:
				_fail("Alloy did not consume the complete live DensePerf grid")
				return
			if not session.root.transparent or not session.root.transparent_bg or not is_instance_valid(session.gameplay_ui):
				_fail("The normal UI is not active over the Alloy view")
				return
			_start_frames = int(current.frames)
			_first_axis = session.camera.global_basis.z
			_peak = 0
			_ready_at = Time.get_ticks_msec()
			_advance("camera")
		"camera":
			if not is_instance_valid(session.world) or not is_instance_valid(session.camera):
				_fail("Lost the active area")
				return
			var current: Dictionary = renderer.stats()
			var samples := int(current.frames) - _start_frames
			_peak = maxf(_peak, _first_axis.angle_to(session.camera.global_basis.z))
			if samples < 45:
				session.controller.orbit(Vector2(3.0, 0.0))
			if samples < 120 or Time.get_ticks_msec() - _ready_at < 1500: return
			if _peak < 0.025 or int(current.faults) != 0 or int(current.skipped) != 0 or int(current.draws) <= 0 or int(current.presents) != int(current.frames):
				_fail("Camera motion or Vulkan presentation check failed")
				return
			current.published = renderer.prop_count()
			if int(current.props) <= 0 or int(current.propParts) <= 0 or int(current.props) != current.published:
				_fail("The live object set has no resident parts or disagrees with the session")
				return
			current.camera_degrees = rad_to_deg(_peak)
			current.connection = session.session_connection
			current.area_id = session.world.area_id
			result.visits.append(current)
			_advance("disconnect")
		"disconnect":
			if not menu.modal_lease.admits() or lobby.state.get("phase") != "playing": return
			_advance("return to menu")
			menu.choose("disconnect", false)
		"return to menu":
			if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false): return
			if is_instance_valid(session.world) or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree(): return
			var current: Dictionary = renderer.stats()
			if int(current.props) != 0 or int(current.propParts) != 0 or renderer.prop_count() != 0:
				_fail("Alloy retained objects from the previous visit")
				return
			if session.root.transparent_bg or int(current.generation) != -1 or int(current.retired) != result.visits.size():
				_fail("Previous area was not retired")
				return
			if result.visits.size() < 2:
				_advance("main menu")
				return
			result.final = current
			result.success = true
			_advance("disconnected")
			set_process(false)
			session.shutdown()
