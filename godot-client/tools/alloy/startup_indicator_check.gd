extends SceneTree

# Exercise startup through the real catalog and keymap publication. Leave the
# renderer detached so the menu can request admission but never present a page.
const Pregame = preload("res://systems/native_pregame_menu.gd")
const Renderer = preload("res://tools/alloy/live_world.gd")
const PreMain = preload("res://tools/alloy/cx_pre_main.gd")

var _renderer
var _scratch := ""
var _failed := false
var _saw_cohort := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> bool:
	if not ok:
		_failed = true
		printerr("Startup indicator: " + reason)
	return ok

func _check_indicator(menu, text: String, completed := 0, total := 0) -> void:
	_expect(not "status" in menu and not "icon_loading_bar" in menu
			and not "client_tools_button" in menu and not menu.is_processing(),
		"legacy status control or polling still active")
	_expect(menu.startup_indicator() == {"text":text, "completed":completed, "total":total},
		"unexpected producer state for " + text)

func _begin(install: String):
	var menu := Pregame.new()
	menu.alloy_renderer = _renderer
	root.add_child(menu)
	# No profile, user layout, workshops or network sources. Select the splash
	# explicitly so its setting is never looked up in a user's configuration.
	menu.configure({"install":install, "language":"en", "modsDirectory":"", "disabledMods":[]},
		_scratch, "", null, true)
	menu.set_button_audio_status(false)
	_expect(menu.startup_indicator().is_empty(), "hidden menu published progress")
	menu.open()
	_expect(menu.loader.task >= 0 and menu.loader.progress().phase == "catalog"
		and not menu.startup_splash.is_native_active(), "catalog worker did not own initial startup")
	_check_indicator(menu, "Preparing resource catalog…")
	return menu

func _published(_serial: int, _catalog: RefCounted, error: String, _stats: Dictionary, menu) -> void:
	# This listener follows catalog_ready, before the keymap worker can deliver
	# its first completion. No artificial worker delay or presentation signal.
	if not _expect(error.is_empty() and menu.failure.is_empty() and menu.main is PreMain
		and menu.options is PreMain and menu.loader.task < 0, "installed menu catalog rejected"): return
	_expect(menu.startup_splash.is_native_active() and menu.startup_indicator().is_empty()
		and not menu.main.visible, "native splash did not cover startup work")
	_expect(menu.escape() and menu.wanted and not menu.startup_splash.is_native_active(), "splash dismissal")
	_check_indicator(menu, "Preparing menu UI: 0 / 1", 0, 1)
	_saw_cohort = true

func _retire(menu) -> void:
	menu.close()
	_expect(menu.closed and not menu.wanted and menu.loader.task < 0 and menu.catalog == null
		and menu.startup_indicator().is_empty(), "retired menu kept startup work")
	menu.free()

# This is an input test. Use the real menu controller with installed data
# and supply a hit at the page boundary, without starting a Vulkan device.
func _window_events(menu) -> void:
	var owner := preload("res://systems/native_main_menu.gd").new()
	_renderer._root = root
	owner.alloy_renderer = _renderer
	root.add_child(owner)
	owner.pregame = menu
	var page: PreMain = menu.main
	var slot := page.tags.find("multibutton")
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	page.view = 1
	page.admitted_revision = page.revision
	page.presented = true
	for loss in [Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT, Node.NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_expect(page.pointer(down, slot) and page.has_pointer_capture(), "missing menu press")
		owner.notification(loss)
		_expect(not page.has_pointer_capture() and page.pressed == -1, "held menu press survived focus loss %d" % loss)
		page.cancel_input()
		owner.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN if loss == Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT else Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	# Lose the display without a focus notification. A minimized window can
	# still have the exact size and transform of the last interactive view.
	_renderer._main_view = page.view
	_renderer._main_page = page
	_renderer._main_size = root.size
	_renderer._main_transform = root.get_final_transform()
	_expect(page.pointer(down, slot) and page.has_pointer_capture(), "missing press before minimize")
	_renderer._main_frame({"render_menu":owner}, 0.0)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	_expect(not _renderer.local_input_ready() and not _renderer._menu_pixels_current()
			and not page.has_pointer_capture() and not page.presented and not page.pointer(up, slot)
			and page.view == _renderer._main_view and menu.wanted, "minimize retained a press or lost the catalog")
	_renderer._main_view = -1
	_renderer._main_page = null
	# A page request can arrive before CX selects the replacement. Neither
	# the previous page nor its successor may accept the late button-up.
	page.presented = true
	_expect(page.pointer(down, slot), "missing press before Options")
	menu.main_action("optionsbutton")
	_expect(menu.page == "options" and menu.options.visible and not menu.options.button_admitted("xbutton")
			and not page.has_pointer_capture() and not page.pointer(up, slot) and not page.button_admitted("multibutton")
			and menu.wanted, "late main press reached pending Options")
	menu.options_action("xbutton")
	_expect(menu.page == "main" and not page.button_admitted("multibutton"), "return reused a retired Main")
	page.presented = false
	page.view = -1
	page.admitted_revision = -1
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	_expect(root.mode == Window.MODE_MINIMIZED, "expected minimized headless window")
	owner._input(escape)
	_expect(menu.wanted and menu.page == "main", "minimized Escape dismissed pregame")
	_renderer._main_size = root.size
	_renderer._main_transform = root.get_final_transform()
	_expect(_renderer._menu_pixels_current(), "aligned menu extent not recognized")
	var original := root.content_scale_factor
	root.content_scale_factor = original * 1.25
	_expect(_renderer._main_size == root.size and not _renderer._menu_pixels_current(),
			"old menu picks survived a scale change at fixed pixel size")
	_renderer._main_transform = root.get_final_transform()
	_expect(_renderer._menu_pixels_current(), "fresh scale not recognized")
	_renderer._main_size.x += 1
	_expect(not _renderer._menu_pixels_current(), "old menu picks survived resize")
	root.content_scale_factor = original
	_renderer._main_size = Vector2i.ZERO
	_expect(not _renderer._menu_pixels_current(), "retired menu still interactive")
	owner.pregame = null
	owner.free()

# Stop at the window boundary in headless mode. The graphical intro test
# checks the corresponding release, alignment and actual window hides.
class MovieWait extends Renderer:
	var requests := []
	func _keep_panel_image(keep: bool, _retiring := false) -> void:
		requests.append(keep)

func _movie_wait(menu, phase: String) -> void:
	var target := MovieWait.new()
	target._root = root
	var owner := preload("res://systems/native_main_menu.gd").new()
	owner.pregame = menu
	var movie := preload("res://systems/native_movie_player.gd").new()
	menu.add_child(movie)
	movie.configure({}, target)
	menu.startup_movies = movie
	movie.active = true
	menu.refresh()
	var session := {"render_menu":owner, "return_to_browser":false, "return_to_main_menu":false, "pending_creator":{}}
	target._main_frame(session, 0.0)
	_expect(target.requests == [true] and target._main_view == -1 and menu.startup_indicator().is_empty()
			and movie.get_child_count() == 0, phase + " dropped the previous clip while waiting for rows")
	movie.close()
	menu.startup_movies = null
	menu.refresh()
	owner.pregame = null
	movie.free()
	owner.free()
	target.free()

func _installed(install: String) -> void:
	var menu = _begin(install)
	_movie_wait(menu, "catalog loading")
	menu.loader.completed.connect(_published.bind(menu), CONNECT_ONE_SHOT)
	var deadline := Time.get_ticks_msec() + 120000
	while menu.failure.is_empty() and Time.get_ticks_msec() < deadline:
		if is_instance_valid(menu.bindings) and (menu.bindings.bindings_ready or not menu.bindings.failure.is_empty()): break
		await process_frame
	if not _expect(_saw_cohort and menu.failure.is_empty() and is_instance_valid(menu.bindings)
		and menu.bindings.bindings_ready and menu.text.tables.has("keymap"), "keymap publication incomplete"):
		_retire(menu)
		return
	var progress: Dictionary = menu.menu_startup_status()
	_expect(progress.ready and progress.completed == 1 and progress.total == 1 and progress.failures.is_empty(),
		"unexpected pregame readiness cohort")
	_check_indicator(menu, "Preparing menu sound…")
	_expect(not menu.main.visible and not menu.main.button_admitted("multibutton"), "menu bypassed pending sound")
	menu.set_button_audio_status(false, "Trial sound unavailable")
	_check_indicator(menu, "Menu sound unavailable: Trial sound unavailable")
	menu.set_button_audio_status(true)
	_expect(menu.startup_indicator().is_empty() and menu.main.visible and not menu.main.presented
		and not menu.main.button_admitted("multibutton"), "draw admission confused with presentation")
	menu.dismiss()
	_expect(menu.startup_indicator().is_empty() and not menu.main.visible, "dismissed menu remained admitted")
	menu.open()
	_expect(menu.startup_indicator().is_empty() and menu.main.visible and not menu.is_processing(),
		"reopening ready menu restarted bootstrap")
	_movie_wait(menu, "catalog ready")
	_window_events(menu)
	_retire(menu)

# Use the production catalog callbacks without connecting to a server.
# Exercise decoded browser messages without a network connection or a fake
# presentation. Until CX draws, even an open entry must reject button hits.
func _browser_handoff(browser, menu) -> void:
	_expect(browser.catalog == menu.catalog and browser.text == menu.text and browser.entry_menu is PreMain
			and browser.find_children("*", "Control", true, false).is_empty(), "browser catalog ownership")
	var commands: Array = []
	browser.request.connect(func(command): commands.append(command))
	browser.reset(17)
	browser.open(true)
	_expect(commands.size() == 1 and commands[0].operation == "open" and commands[0].connection == 17,
			"browser open request")
	var view := {"kind":"browser-view", "connection":17, "viewId":2, "tab":"Direct", "hasSessionProfile":true,
			"busy":false, "canJoin":true, "direct":{"name":"MenuCheck", "host":"127.0.0.1", "port":5125}}
	browser.receive(view)
	_expect(browser.entry_current(17,2) and browser.entry_menu.visible and browser.entry_input_allowed()
			and not browser.entry_menu.button_admitted("dirconnectbutton"), "premature browser button admission")
	browser.open_direct()
	_expect(browser.direct_dialog.visible and browser.modal_active and browser.blocks_pointer(Vector2.ZERO)
			and not browser.entry_input_allowed(), "direct modal capture")
	browser.receive(view.merged({"connection":16, "viewId":3},true))
	_expect(browser.modal_active and browser.view_id == 2, "unrelated browser connection stole capture")
	_expect(browser.escape() and not browser.modal_active and browser.entry_input_allowed(), "direct cancel")
	browser.open_direct()
	browser.receive(view.merged({"viewId":3},true))
	_expect(not browser.modal_active and not browser.direct_dialog.visible and browser.entry_current(17,3),
			"stale dialog survived a newer browser view")
	browser.open_profile()
	_expect(browser.modal_active and browser.profile_dialog.visible, "saved profile reopen")
	browser.reset(18)
	_expect(not browser.modal_active and not browser.wanted and not browser.profile_dialog.visible
			and commands.size() == 1 and not browser.entry_current(17,3), "browser reset retained input or sent a join")

func _menu_owner(install: String) -> void:
	const Menu = preload("res://systems/native_main_menu.gd")
	var owner := Menu.new()
	owner.alloy_renderer = _renderer
	owner.layout_path = ""
	root.add_child(owner)
	_expect(not owner.is_class("CanvasLayer") and not "panel" in owner and not "fallback" in owner and not "client_style" in owner
			and owner.get_child_count() == 0, "Godot menu controls were constructed in Alloy")
	owner.open(true)
	_expect(not owner.playing_options_active and not owner._menu_visible(), "missing CX parent opened the placeholder")
	owner.dismiss()
	owner.configure_pregame({"install":install, "language":"en", "modsDirectory":"", "disabledMods":[]},
			_scratch, "", false)
	var menu = owner.pregame
	_expect(not menu.startup_ready(false), "unopened menu reported data readiness")
	var browser := preload("res://systems/server_browser.gd").new()
	root.add_child(browser)
	menu.source_ready.connect(browser.configure_native.bind(owner.play_menu_click, _renderer))
	owner.open(false)
	var deadline := Time.get_ticks_msec() + 90000
	while menu.failure.is_empty() and Time.get_ticks_msec() < deadline:
		if is_instance_valid(menu.bindings) and menu.bindings.bindings_ready and owner.menu_click_job < 0: break
		await process_frame
	if _expect(menu.failure.is_empty() and menu.main is PreMain and menu.main.visible and menu.bindings.bindings_ready,
			"installed pregame not admitted through the main menu"):
		_expect(menu.startup_ready(false) and not menu.startup_ready(true), "data readiness admitted a graphical view or lost the installed keymap")
		_expect(not menu is CanvasItem and not "painter" in menu and menu.find_children("*", "Button", true, false).is_empty(),
				"Godot artwork or buttons reached CX pregame")
		_expect(owner.menu_click_stream != null and menu.button_audio_ready and menu.button_audio_failure.is_empty(),
				"installed menu sound lost")
		_browser_handoff(browser, menu)
		owner.key_bindings = menu.bindings
		owner.configure_native(menu.text, [3,4,5,6])
		_expect(owner._cx_options(), "immediate Options owner")
		owner.open(true)
		_expect(owner._menu_visible() and owner.playing_options_active, "CX Options did not open")
		owner.dismiss()
		owner.detach_native()
		owner.place()
		_expect(not owner._menu_visible() and not owner.blocks_pointer(Vector2.ZERO), "detached menu retained input")
		var canceled := owner.begin_native_configuration(menu.text, [3,5,6,7])
		owner.native_configuration_step(canceled)
		owner.native_configuration_step(canceled)
		owner.open(true)
		_expect(not owner._menu_visible(), "partially configured Options accepted input")
		owner.cancel_native_configuration(canceled)
		var entry := owner.begin_native_configuration(menu.text, [3,6,7,8])
		_expect(not owner._cx_options() and not owner.native_configuration_step(canceled).accepted
				and owner.native_configuration_current(entry), "stale Options entry survived cancellation")
		var outcome := {}
		for iteration in 64:
			outcome = owner.native_configuration_step(entry)
			if outcome.done: break
		_expect(outcome.get("accepted",false) and owner._cx_options() and owner.native_scope == [3,6,7,8],
				"staged Options owner")
		owner.open(true)
		_expect(owner._menu_visible(), "staged Options did not open")
		owner.dismiss()
		owner.detach_native()
		owner.open(false)
		_expect(menu.main.visible and not owner._menu_visible(), "menu return")
	browser.free()
	owner.close_pregame()
	owner.free()
	await process_frame
func _rejected() -> void:
	# The actual loader rejects an absent install before opening any archive.
	var menu = _begin("")
	var deadline := Time.get_ticks_msec() + 10000
	while menu.loader.task >= 0 and Time.get_ticks_msec() < deadline: await process_frame
	_expect(menu.failure == "Native install path is unavailable" and menu.main == null, "missing install accepted")
	_check_indicator(menu, "Menu resources unavailable: Native install path is unavailable")
	await process_frame
	_check_indicator(menu, "Menu resources unavailable: Native install path is unavailable")
	menu.dismiss()
	_expect(menu.startup_indicator().is_empty(), "hidden menu retained a failure notice")
	_retire(menu)

# Exercise the pixel comparison independently of the desktop. A solid
# starting frame must fail even if a second blank image matches exactly.
func _check_sample_rejection() -> void:
	const Check := preload("res://tools/alloy/pre_main_check.gd")
	var sample := Image.create(64, 40, false, Image.FORMAT_RGB8)
	sample.fill(Color.BLACK)
	_expect(Check._held_pixels(sample, sample) < 0 and Check._held_pixels(sample, null) < 0, "blank sample accepted")
	var blank := sample.duplicate()
	sample.fill_rect(Rect2i(0, 0, 32, 40), Color.WHITE)
	var other := sample.duplicate()
	other.flip_x()
	_expect(Check._held_pixels(sample, sample) == 2560 and Check._held_pixels(sample, blank) == 1280
			and Check._held_pixels(sample, other) == 0, "lost menu image was indistinguishable from held pixels")

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var base := ProjectSettings.globalize_path("res://../.cache/alloy-host").simplify_path()
	_scratch = base.path_join("startup-indicator-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DisplayServer.get_name() != "headless" or not install.is_absolute_path() \
			or not FileAccess.file_exists(install.path_join("data/nwn_base.key")) \
			or DirAccess.make_dir_absolute(_scratch) != OK:
		printerr("Startup indicator needs headless mode, NWNANALOG_CATALOG_TEST_INSTALL and a fresh repo cache directory")
		quit(1)
		return
	_check_sample_rejection()
	_renderer = Renderer.new()
	_retire(_begin("")) # Close synchronously before the worker can publish.
	await _rejected()
	await _installed(install)
	await _menu_owner(install)
	_renderer.free()
	_expect(DirAccess.remove_absolute(_scratch) == OK, "private scratch cleanup")
	if not _failed: print("Alloy startup indicator data verified")
	quit(1 if _failed else 0)
