extends Node
# Pregame owns its installed/user-enabled catalog independently of a server.
# No gameplay state, server login, decoded presentation or texture comes from JS.
signal multiplayer_requested
signal client_settings_requested
signal client_tools_requested
signal exit_requested
signal button_sound_requested
signal main_menu_admitted
signal source_ready(text,catalog,cache_path: String)
const UNAVAILABLE := "Unavailable in this client build."
const Loader=preload("res://systems/native_data/session_catalog.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/entry_menu_layout.gd")
const CxPreMain=preload("res://tools/alloy/cx_pre_main.gd")
const CxKeySettings=preload("res://tools/alloy/cx_key_settings.gd")
const CxVideoOptions=preload("res://tools/alloy/cx_video_options.gd")
const ModalOrder=preload("res://systems/native_data/modal_order.gd")
const Splash=preload("res://systems/native_startup_splash.gd")
const MoviePlayer=preload("res://systems/native_movie_player.gd")
const CxStorage=preload("res://tools/alloy/cx_storage.gd")
const GeneralWork=preload("res://systems/native_data/native_general_work.gd")
var stock_general_work: GeneralWork
var loader
var catalog
var text=preload("res://systems/native_data/talk_text.gd").new()
var assets
var bindings
var keys
var _child_order: ModalOrder
var video
var storage
var main
var alloy_renderer
var options
var client_tools
var startup_splash: Splash
var startup_movies: MoviePlayer
var sources: Dictionary={}
var cache_path:=""
var layout_path:=""
var window_settings
var wanted:=false
var page:="main"
var external_child:=false
var revision:=0
var failure:=""
var closed:=false
var button_audio_ready:=true
var button_audio_failure:=""
var catalog_stats: Dictionary={}
var started_at:=0
var layout_ready_ms:=-1.0

func configure(source: Dictionary,cache: String,layout: String,settings,splash_setting: Variant=null) -> void:
	sources=source.duplicate(true); cache_path=cache; layout_path=layout; window_settings=settings
	started_at=Time.get_ticks_usec()
	var show_splash: bool=splash_setting if splash_setting is bool else Splash.enabled(str(sources.get("profileDirectory","")))
	if show_splash:
		startup_splash=Splash.new()
		add_child(startup_splash)
		startup_splash.admission_changed.connect(refresh)
	if DisplayServer.get_name() != "headless" and MoviePlayer.supports_sources(sources):
		startup_movies = MoviePlayer.new()
		add_child(startup_movies)
		startup_movies.configure(sources, alloy_renderer)
		startup_movies.finished.connect(finish_startup_movies)
	loader=Loader.new(); add_child(loader); loader.completed.connect(catalog_ready); loader.start(sources)

# Query current work directly. Catalog discovery has no denominator until
# the loader reports a counted phase or the actual menu cohort is known.
func _startup_work() -> Dictionary:
	var progress: Dictionary
	if is_instance_valid(loader) and loader.task >= 0:
		progress = loader.progress()
		if int(progress.total) == 0:
			return {"text": "Preparing resource catalog…", "completed": 0, "total": 0}
	else:
		progress = menu_startup_status()
		if progress.ready: return {}
	var completed := int(progress.completed)
	var total := int(progress.total)
	var message := "Preparing menu resources…"
	if not progress.get("failures", []).is_empty():
		message = "Menu resources unavailable: " + str(progress.failures[0])
	elif total > 0:
		message = "Preparing menu UI: %d / %d" % [completed, total]
	return {"text": message, "completed": completed, "total": total}

func startup_indicator() -> Dictionary:
	if closed or not wanted or external_child or page not in ["main", "options"]: return {}
	if is_instance_valid(startup_movies) and startup_movies.active: return {}
	# PREPARING before the catalog is available cannot cover a load failure.
	if is_instance_valid(startup_splash) and startup_splash.is_native_active(): return {}
	if not failure.is_empty():
		return {"text": "Menu resources unavailable: " + failure, "completed": 0, "total": 0}
	if not button_audio_failure.is_empty():
		return {"text": "Menu sound unavailable: " + button_audio_failure, "completed": 0, "total": 0}
	var work := _startup_work()
	if not work.is_empty(): return work
	if not button_audio_ready:
		return {"text": "Preparing menu sound…", "completed": 0, "total": 0}
	return {}

func catalog_ready(_serial: int,value: RefCounted,error: String,stats: Dictionary) -> void:
	if closed: return
	if not error.is_empty():
		failure = error
		return
	catalog=value; catalog_stats=stats
	var install:=str(sources.get("install","")); var language:=str(sources.get("language","en"))
	var locale=preload("res://systems/native_data/game_language.gd")
	if not text.base.open_file(locale.talk_path(install,language)):
		failure = text.base.failure
		return
	var female_path: String=locale.talk_path(install,language,true)
	var female_absent:=not FileAccess.file_exists(female_path)
	if female_absent or text.female.open_file(female_path): text.publish_native_family(false,female_absent)
	source_ready.emit(text,catalog,cache_path)
	bindings=preload("res://systems/native_key_bindings.gd").new(); add_child(bindings); bindings.configure(layout_path)
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(table_ready); assets.request("keymap",2017,"2da")
	main=CxPreMain.new()
	add_child(main)
	main.configure(self,alloy_renderer)
	main.presentation_changed.connect(_cx_main_changed)
	options=CxPreMain.new()
	add_child(options)
	options.configure(self,alloy_renderer,true)
	options.presentation_changed.connect(_cx_options_changed)
	main.action_requested.connect(main_action)
	main.button_sound_requested.connect(button_sound_requested.emit)
	options.action_requested.connect(options_action)
	options.button_sound_requested.connect(button_sound_requested.emit)
	_child_order=ModalOrder.new()
	keys=CxKeySettings.new()
	add_child(keys)
	keys.configure(self,text,bindings,layout_path,_child_order)
	keys.finished.connect(return_options)
	if is_instance_valid(window_settings):
		video=CxVideoOptions.new()
		add_child(video)
		video.configure(self,text,window_settings,layout_path,_child_order)
		video.finished.connect(return_options)
	if is_instance_valid(startup_splash): startup_splash.native_catalog_ready()
	refresh()

# A data-only startup can publish the installed keymap, but it never
# admits a CX view. A graphical client must have the current CX page.
func startup_ready(graphical: bool) -> bool:
	if closed or not wanted or page != "main" or not failure.is_empty() or not is_instance_valid(main): return false
	if graphical: return main.is_visible_in_tree() and main.art_ready()
	return is_instance_valid(catalog) and menu_startup_status().ready and text.tables.has("keymap")

func menu_startup_status() -> Dictionary:
	# The keymap is the only asynchronous menu input left after catalog discovery.
	# CX verifies page resources when that page is admitted.
	var known := is_instance_valid(bindings)
	var ready: bool = known and bindings.bindings_ready
	return {"ready":ready, "completed":int(ready), "total":int(known), "failures":[]}

func table_ready(_id: int,result: Dictionary) -> void:
	if closed: return
	if not str(result.get("error","")).is_empty(): failure="Keymap: "+str(result.error); refresh(); return
	text.tables.keymap=result.value; bindings.install(result.value,text.base.language); refresh()
func scope() -> Array: return ["pregame",revision]
func open() -> void:
	if closed: return
	revision+=1; wanted=true; page="main"; external_child=false
	for child in [keys,video]:
		if is_instance_valid(child) and child.visible: child.retire_scope()
	var showing_movies := is_instance_valid(startup_movies) and (startup_movies.active or startup_movies.start_intro(
		bool(sources.get("moviesEnabled",true)),bool(sources.get("introMovieEnabled",true))))
	if showing_movies:
		refresh()
	else:
		finish_startup_movies()
	if get_parent() != null: get_parent().move_child(self,-1)
func finish_startup_movies() -> void:
	if closed or not wanted or page != "main": return
	if is_instance_valid(startup_splash): startup_splash.open_once()
	refresh()
func set_button_audio_status(ready: bool,reason: String="") -> void:
	if closed:return
	button_audio_ready=ready;button_audio_failure=reason;refresh()
func dismiss() -> void:
	wanted=false; external_child=false; revision+=1
	if is_instance_valid(startup_movies): startup_movies.close()
	if is_instance_valid(startup_splash): startup_splash.finish()
	for view in [main,options]:
		if is_instance_valid(view): view.dismiss()
	if is_instance_valid(keys): keys.retire_scope()
	if is_instance_valid(video): video.retire_scope()
	if is_instance_valid(storage): storage.dismiss()
	if is_instance_valid(client_tools): client_tools.hide()
func refresh() -> void:
	if closed: return
	var menu_status: Dictionary=menu_startup_status()
	var movies_covering := is_instance_valid(startup_movies) and startup_movies.active
	if is_instance_valid(main):
		var splash_covered: bool=is_instance_valid(startup_splash) and startup_splash.covers_menu()
		var admitted: bool=wanted and page=="main" and not movies_covering and not splash_covered and bool(menu_status.get("ready",false)) and (button_audio_ready or not button_audio_failure.is_empty())
		var enabled:=Plan.main_enabled(menu_status.ready,false,true)
		# Multiplayer-only client mode keeps New/Load and replaying movies unavailable.
		for tag in enabled:
			enabled[tag]=enabled[tag] and tag in ["multibutton","optionsbutton","exitbutton"]
		# The multiplayer client has no repository/news action. Use its installed
		# menu slot for the local file and preference tools.
		enabled[CxPreMain.TOOLS_TAG] = menu_status.ready
		main.set_context(revision,enabled,admitted)
	if is_instance_valid(options):
		var available := {"gamebutton":true,"videooptsbutton":is_instance_valid(video) and video.art_ready(),"controlbutton":is_instance_valid(keys) and keys.art_ready() and bindings.bindings_ready,"nwsyncbutton":true,"closebutton":true,"xbutton":true}
		var requested: bool=wanted and page=="options" and (button_audio_ready or not button_audio_failure.is_empty())
		options.set_context(revision,available,requested and menu_status.ready and not movies_covering)
	if layout_ready_ms<0 and is_instance_valid(main) and main.layout_ready and is_instance_valid(options): layout_ready_ms=(Time.get_ticks_usec()-started_at)/1000.0

func _cx_main_changed() -> void:
	if closed: return
	if main.is_visible_in_tree():
		refresh()
		main_menu_admitted.emit()
func _cx_options_changed() -> void:
	if not closed and options.presented: refresh()

func open_client_tools() -> void:
	if closed or not wanted or page != "main": return
	if not is_instance_valid(main) or not main.button_admitted(CxPreMain.TOOLS_TAG): return
	revision += 1
	page = "client-tools"
	main.dismiss()
	refresh()
	client_tools_requested.emit()

func attach_client_tools(window) -> void:
	client_tools = window
	add_child(window)
	window.visibility_changed.connect(func():
		if not window.visible: return_client_tools())

func return_client_tools() -> void:
	if not wanted or page != "client-tools": return
	page = "main"
	refresh()

func main_action(tag: String) -> void:
	if closed or not wanted or page!="main" or not button_audio_ready and button_audio_failure.is_empty(): return
	match tag:
		"optionsbutton": revision+=1; page="options"; main.dismiss(); refresh()
		CxPreMain.TOOLS_TAG: open_client_tools()
		"multibutton": dismiss(); multiplayer_requested.emit()
		"exitbutton": dismiss(); exit_requested.emit()
func options_action(tag: String,_from_button: bool=true) -> void:
	if closed or not wanted or page!="options" or not button_audio_ready and button_audio_failure.is_empty(): return
	if tag=="videooptsbutton" and (not is_instance_valid(video) or not video.art_ready()): return
	if tag=="controlbutton" and (not is_instance_valid(keys) or not keys.art_ready()): return
	match tag:
		"closebutton","xbutton": revision+=1; page="main"; options.dismiss(); refresh()
		"gamebutton": external_child=true; page="client-settings"; options.dismiss(); refresh(); client_settings_requested.emit()
		"videooptsbutton": page="video"; options.dismiss(); refresh(); video.show_page(scope())
		"controlbutton": bindings.install(text.tables.keymap,text.base.language); page="keys"; options.dismiss(); refresh(); keys.show_page(scope())
		"nwsyncbutton":
			if not is_instance_valid(storage):
				storage=CxStorage.new()
				add_child(storage)
				storage.stock_general_work=stock_general_work
				storage.configure(sources,text,layout_path)
				storage.finished.connect(return_options)
			page="storage"; options.dismiss(); refresh(); storage.show_storage()
func return_options() -> void:
	if closed or not wanted or page not in ["keys","video","client-settings","storage"]: return
	external_child=false; page="options"; refresh()
func child_closed() -> bool:
	if not wanted or not external_child: return false
	return_options(); return true
func escape() -> bool:
	if closed or not wanted: return false
	if is_instance_valid(startup_movies) and startup_movies.active:
		startup_movies.skip()
		return true
	if is_instance_valid(startup_splash) and (startup_splash.covers_menu() or startup_splash.is_native_active()):
		startup_splash.finish()
		return true
	if page=="keys": keys.finish_page(false)
	elif page=="video": video.finish_page()
	elif page=="storage": storage.finish()
	elif page=="options": options_action("closebutton",false)
	elif page=="client-settings": return false
	elif page=="client-tools":
		if is_instance_valid(client_tools) and client_tools.visible: client_tools.close_top()
		else: return_client_tools()
	else: dismiss()
	return true
func snapshot() -> Dictionary:
	var workers:=1 if is_instance_valid(loader) and loader.task>=0 else 0
	for owner in find_children("*","Node",true,false):
		if owner.get_script()==Assets: workers+=owner.running.size()
	return {"native_only":true,"wanted":wanted,"page":page,"failure":failure,"closed":closed,"workers_running":workers+int(is_instance_valid(storage) and storage.task>=0),"catalog":catalog_stats,"menu_startup":menu_startup_status(),"layout_ready_ms":layout_ready_ms,"main":main.snapshot() if is_instance_valid(main) else {},"options":options.snapshot() if is_instance_valid(options) else {},"keys":keys.snapshot() if is_instance_valid(keys) else {},"video":video.snapshot() if is_instance_valid(video) else {},"full_entry_menu_parity":false,"unported_actions":["New/Load campaign","Movies","repository/news","complete modern configuration"]}
func close() -> void:
	if closed: return
	dismiss(); closed=true
	for owner in [main,options,keys,video,storage,bindings,assets,loader]:
		if is_instance_valid(owner): owner.close()
	if is_instance_valid(_child_order): _child_order.close()
	if catalog!=null and catalog.has_method("release_ui_assets"): catalog.release_ui_assets()
	text.close(); catalog=null
func _exit_tree() -> void: close()
