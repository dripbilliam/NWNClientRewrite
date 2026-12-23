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
	_expect(menu.status == null and menu.icon_loading_bar == null and not menu.is_processing(),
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

func _installed(install: String) -> void:
	var menu = _begin(install)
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
	_retire(menu)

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
	_renderer = Renderer.new()
	_retire(_begin("")) # Close synchronously before the worker can publish.
	await _rejected()
	await _installed(install)
	_renderer.free()
	_expect(DirAccess.remove_absolute(_scratch) == OK, "private scratch cleanup")
	if not _failed: print("Alloy startup indicator data verified")
	quit(1 if _failed else 0)
