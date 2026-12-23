extends Control
# Pregame owns its installed/user-enabled catalog independently of a server.
# No gameplay state, server login, decoded presentation or texture comes from JS.
signal multiplayer_requested
signal client_settings_requested
signal client_tools_requested
signal exit_requested
signal button_sound_requested
signal main_menu_admitted
signal source_ready(painter,text,catalog,cache_path: String)
const UNAVAILABLE := "Unavailable in this client build."
const Loader=preload("res://systems/native_data/session_catalog.gd")
const SharedRasters=preload("res://systems/native_data/shared_ui_rasters.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/entry_menu_layout.gd")
const Page=preload("res://systems/native_entry_menu_frame.gd")
const CxPreMain=preload("res://tools/alloy/cx_pre_main.gd")
const CxOptionsChild=preload("res://tools/alloy/cx_options_child.gd")
const CxKeySettings=preload("res://tools/alloy/cx_key_settings.gd")
const CxVideoOptions=preload("res://tools/alloy/cx_video_options.gd")
const ModalOrder=preload("res://systems/native_data/modal_order.gd")
const Splash=preload("res://systems/native_startup_splash.gd")
const MoviePlayer=preload("res://systems/native_movie_player.gd")
const StorageManager=preload("res://systems/native_storage_manager.gd")
const GeneralWork=preload("res://systems/native_data/native_general_work.gd")
var stock_general_work: GeneralWork
var loader
var catalog
var painter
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
var client_tools_button: Button
var status: Label
var icon_loading_bar: ProgressBar
var startup_splash: Control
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
var startup_status_cache: Dictionary={}
var started_at:=0
var layout_ready_ms:=-1.0
func _ready() -> void:
	if is_instance_valid(alloy_renderer): return
	client_tools_button = Button.new()
	client_tools_button.name = "ClientTools"
	client_tools_button.text = "Client Tools"
	client_tools_button.focus_mode = Control.FOCUS_NONE
	client_tools_button.theme = preload("res://systems/native_client_menu_style.gd").for_tree(get_tree())
	client_tools_button.pressed.connect(open_client_tools)
	add_child(client_tools_button)
	client_tools_button.hide()

func configure(source: Dictionary,cache: String,layout: String,settings,splash_setting: Variant=null) -> void:
	sources=source.duplicate(true); cache_path=cache; layout_path=layout; window_settings=settings
	started_at=Time.get_ticks_usec()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); mouse_filter=Control.MOUSE_FILTER_IGNORE; hide()
	if not is_instance_valid(alloy_renderer):
		status=Label.new(); add_child(status); status.text="Preparing menu resources…"; status.position=Vector2(24,24); status.mouse_filter=Control.MOUSE_FILTER_IGNORE
		icon_loading_bar=ProgressBar.new(); add_child(icon_loading_bar); icon_loading_bar.position=Vector2(24,54); icon_loading_bar.custom_minimum_size=Vector2(320,18); icon_loading_bar.size=Vector2(320,18); icon_loading_bar.show_percentage=false; icon_loading_bar.mouse_filter=Control.MOUSE_FILTER_IGNORE; icon_loading_bar.hide()
	else:
		set_process(false)
	var show_splash: bool=splash_setting if splash_setting is bool else Splash.enabled(str(sources.get("profileDirectory","")))
	if show_splash:
		startup_splash=Splash.new()
		startup_splash.alloy=is_instance_valid(alloy_renderer)
		add_child(startup_splash)
		startup_splash.admission_changed.connect(refresh)
	if DisplayServer.get_name() != "headless" and MoviePlayer.supports_sources(sources):
		startup_movies = MoviePlayer.new()
		add_child(startup_movies)
		startup_movies.configure(sources, alloy_renderer)
		startup_movies.finished.connect(finish_startup_movies)
	loader=Loader.new(); add_child(loader); loader.completed.connect(catalog_ready); loader.start(sources)
	get_viewport().size_changed.connect(place)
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

func _process(_delta: float) -> void:
	if closed or not wanted or (is_instance_valid(startup_movies) and startup_movies.active): return
	if not failure.is_empty() or not button_audio_failure.is_empty(): return
	var work := _startup_work()
	if work.is_empty(): set_process(false); return
	if is_instance_valid(icon_loading_bar):
		icon_loading_bar.max_value = maxi(1, work.total)
		icon_loading_bar.value = work.completed
		icon_loading_bar.show()
	if is_instance_valid(status): status.text = work.text

func catalog_ready(_serial: int,value: RefCounted,error: String,stats: Dictionary) -> void:
	if closed: return
	if not error.is_empty():
		failure = error
		if is_instance_valid(status): status.text = "Menu resources unavailable: " + error
		return
	catalog=value; catalog_stats=stats; startup_status_cache={}
	var install:=str(sources.get("install","")); var language:=str(sources.get("language","en"))
	var locale=preload("res://systems/native_data/game_language.gd")
	if not text.base.open_file(locale.talk_path(install,language)):
		failure = text.base.failure
		if is_instance_valid(status): status.text = failure
		return
	var female_path: String=locale.talk_path(install,language,true)
	var female_absent:=not FileAccess.file_exists(female_path)
	if female_absent or text.female.open_file(female_path): text.publish_native_family(false,female_absent)
	painter=preload("res://systems/native_gui_painter.gd").new(); add_child(painter); painter.configure_source(catalog,cache_path)
	if is_instance_valid(status): painter.fonts.bind(status,"fnt_galahad14")
	source_ready.emit(painter,text,catalog,cache_path)
	bindings=preload("res://systems/native_key_bindings.gd").new(); add_child(bindings); bindings.configure(layout_path)
	assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(table_ready); assets.request("keymap",2017,"2da")
	if is_instance_valid(alloy_renderer):
		main=CxPreMain.new()
		add_child(main)
		main.configure(self,alloy_renderer)
		main.presentation_changed.connect(_cx_main_changed)
		options=CxPreMain.new()
		add_child(options)
		options.configure(self,alloy_renderer,true)
		options.presentation_changed.connect(_cx_options_changed)
	else:
		main=Page.new(); add_child(main); main.configure(painter,text,catalog,cache_path,"pre_main")
		main.prepared.connect(refresh); main.artwork_ready.connect(refresh); main.start()
		options=Page.new(); add_child(options); options.configure(painter,text,catalog,cache_path,"options_pregame")
		options.prepared.connect(refresh); options.artwork_ready.connect(refresh); options.start()
	main.action_requested.connect(main_action)
	main.button_sound_requested.connect(button_sound_requested.emit)
	options.action_requested.connect(options_action)
	options.button_sound_requested.connect(button_sound_requested.emit)
	if is_instance_valid(alloy_renderer):
		_child_order=ModalOrder.new()
		keys=CxKeySettings.new()
		add_child(keys)
		keys.configure(self,text,bindings,layout_path,_child_order)
	else:
		keys=preload("res://systems/native_key_settings.gd").new(); add_child(keys); keys.configure(painter,text,catalog,cache_path,bindings,layout_path)
		keys.prepared.connect(refresh); keys.artwork_ready.connect(refresh)
	keys.finished.connect(return_options)
	if is_instance_valid(window_settings):
		if is_instance_valid(alloy_renderer):
			video=CxVideoOptions.new()
			add_child(video)
			video.configure(self,text,window_settings,layout_path,_child_order)
		else:
			video=preload("res://systems/native_video_options.gd").new(); add_child(video); video.configure(painter,text,catalog,cache_path,window_settings,layout_path)
			video.prepared.connect(refresh); video.artwork_ready.connect(refresh)
		video.finished.connect(return_options)
	if is_instance_valid(startup_splash):
		if startup_splash.alloy: startup_splash.native_catalog_ready()
		else: startup_splash.prepare(painter)
	refresh()
func menu_startup_status() -> Dictionary:
	if bool(startup_status_cache.get("ready",false)): return startup_status_cache
	var total:=0; var completed:=0; var failures: Array=[]
	# CX admits the root only after this cohort and the intro have released it.
	# Its own presentation is checked separately before enabling the menu.
	for owner in [main,options,keys,video]:
		if owner==null or owner is CxPreMain or owner is CxOptionsChild: continue
		total+=1
		if not is_instance_valid(owner): continue
		if owner.has_method("cohort_snapshot"):
			var cohort: Dictionary=owner.cohort_snapshot()
			if bool(cohort.get("ready",false)): completed+=1
			for reason in cohort.get("failures",[]): failures.append(str(reason))
		elif owner.art_ready(): completed+=1
	if is_instance_valid(bindings):
		total+=1
		if bindings.bindings_ready: completed+=1
	var result:={"ready":total>0 and completed==total and failures.is_empty(),"completed":completed,"total":total,"failures":failures}
	if result.ready: startup_status_cache=result
	return result
func table_ready(_id: int,result: Dictionary) -> void:
	if closed: return
	if not str(result.get("error","")).is_empty(): failure="Keymap: "+str(result.error); refresh(); return
	text.tables.keymap=result.value; bindings.install(result.value,text.base.language); refresh()
func scope() -> Array: return ["pregame",revision]
func open() -> void:
	if closed: return
	revision+=1; wanted=true; page="main"; external_child=false
	for child in [keys,video]:
		if child is CxOptionsChild and child.visible: child.retire_scope()
	show(); set_process(is_instance_valid(status) and not bool(startup_status_cache.get("ready",false)))
	var showing_movies := is_instance_valid(startup_movies) and (startup_movies.active or startup_movies.start_intro(
		bool(sources.get("moviesEnabled",true)),bool(sources.get("introMovieEnabled",true))))
	if showing_movies:
		refresh()
	else:
		finish_startup_movies()
	move_to_front()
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
	set_process(false)
	for view in [main,options]:
		if is_instance_valid(view): view.dismiss()
	if is_instance_valid(keys): keys.retire_scope()
	if is_instance_valid(video): video.retire_scope()
	if is_instance_valid(storage): storage.dismiss()
	if is_instance_valid(client_tools): client_tools.hide()
	if is_instance_valid(client_tools_button): client_tools_button.hide()
	hide()
func refresh() -> void:
	if closed: return
	var source_loading: bool=is_instance_valid(loader) and loader.task>=0
	var menu_status: Dictionary=menu_startup_status()
	var movies_covering := is_instance_valid(startup_movies) and startup_movies.active
	if is_instance_valid(icon_loading_bar): icon_loading_bar.visible=wanted and not movies_covering and (source_loading or not menu_status.ready)
	if is_instance_valid(status):
		if not button_audio_failure.is_empty():status.text="Menu sound unavailable: "+button_audio_failure
		elif not failure.is_empty(): status.text="Menu resources unavailable: "+failure
		elif not button_audio_ready:status.text="Preparing menu sound…"
		elif page in ["main","options"]:
			var active=main if page=="main" else options
			if is_instance_valid(active):
				var cohort: Dictionary=active.cohort_snapshot()
				if not cohort.failures.is_empty(): status.text="Menu resources unavailable ("+str(cohort.scope)+"): "+str(cohort.failures[0])
				else: status.text="Preparing menu resources…"
	if is_instance_valid(main):
		var splash_covered: bool=is_instance_valid(startup_splash) and startup_splash.covers_menu()
		var admitted: bool=wanted and page=="main" and not movies_covering and not splash_covered and bool(menu_status.get("ready",false)) and (button_audio_ready or not button_audio_failure.is_empty())
		var enabled:=Plan.main_enabled(menu_status.ready if main is CxPreMain else main.layout_ready,false,true)
		# Multiplayer-only client mode keeps New/Load and replaying movies unavailable.
		for tag in enabled:
			enabled[tag]=enabled[tag] and tag in ["multibutton","optionsbutton","exitbutton"]
		if main is CxPreMain:
			# The multiplayer client has no repository/news action. Use its installed
			# menu slot for the local file and preference tools.
			enabled[CxPreMain.TOOLS_TAG] = menu_status.ready
			main.set_context(revision,enabled,admitted)
		else:
			var colors: Dictionary={}
			for tag in enabled: colors[tag]=Color.WHITE if enabled[tag] else Color(0.5,0.5,0.5,1)
			main.set_context(scope(),enabled,colors)
			for tag in main.buttons:
				if tag not in ["multibutton","optionsbutton","exitbutton"]: main.buttons[tag].tooltip_text=UNAVAILABLE
			var became_visible: bool=admitted and not main.visible
			main.visible=admitted
			client_tools_button.visible = admitted
			if became_visible:
				client_tools_button.move_to_front()
				main_menu_admitted.emit()
	if is_instance_valid(options):
		var available := {"gamebutton":true,"videooptsbutton":is_instance_valid(video) and video.art_ready(),"controlbutton":is_instance_valid(keys) and keys.art_ready() and bindings.bindings_ready,"nwsyncbutton":true,"closebutton":true,"xbutton":true}
		var requested: bool=wanted and page=="options" and (button_audio_ready or not button_audio_failure.is_empty())
		if options is CxPreMain:
			options.set_context(revision,available,requested and menu_status.ready and not movies_covering)
		else:
			options.set_context(scope(),available)
			options.visible=requested and options.art_ready()
	# The startup indicator covers catalog and audio preparation only. CX
	# owns normal page changes after admission, including pending textures.
	if is_instance_valid(status):
		status.visible=wanted and not movies_covering and (not failure.is_empty() or not button_audio_failure.is_empty() or not button_audio_ready or not bool(menu_status.get("ready",false)) or page=="options" and not options is CxPreMain and not options.art_ready())
	if layout_ready_ms<0 and is_instance_valid(main) and main.layout_ready and is_instance_valid(options) and (options is CxPreMain or options.layout_ready): layout_ready_ms=(Time.get_ticks_usec()-started_at)/1000.0
	place()
func _cx_main_changed() -> void:
	if closed: return
	if main.is_visible_in_tree():
		refresh()
		main_menu_admitted.emit()
func _cx_options_changed() -> void:
	if not closed and options.presented: refresh()
func place() -> void:
	for view in [main,options]:
		if is_instance_valid(view) and not view is CxPreMain and view.layout_ready: view.position=((get_viewport_rect().size-view.size)*0.5).max(Vector2.ZERO)
	if is_instance_valid(client_tools_button):
		client_tools_button.reset_size()
		var bottom_right := get_viewport_rect().size - client_tools_button.size - Vector2(20, 20)
		client_tools_button.position = bottom_right.max(Vector2.ZERO)

func open_client_tools() -> void:
	if closed or not wanted or page != "main": return
	if main is CxPreMain:
		if not main.button_admitted(CxPreMain.TOOLS_TAG): return
	else:
		if not client_tools_button.is_visible_in_tree(): return
		button_sound_requested.emit()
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
		CxPreMain.TOOLS_TAG:
			if main is CxPreMain: open_client_tools()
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
				storage=preload("res://tools/alloy/cx_storage.gd").new() if is_instance_valid(alloy_renderer) else StorageManager.new()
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
	if is_instance_valid(startup_splash) and (startup_splash.visible or startup_splash.covers_menu() or startup_splash.is_native_active()):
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
	return {"native_only":true,"wanted":wanted,"page":page,"failure":failure,"closed":closed,"workers_running":workers+int(is_instance_valid(storage) and storage.task>=0),"catalog":catalog_stats,"icon_textures":{"mode":"on-demand","bulk_started":false},"shared_rasters":SharedRasters.snapshot(),"menu_startup":menu_startup_status(),"layout_ready_ms":layout_ready_ms,"main":main.snapshot() if is_instance_valid(main) else {},"options":options.snapshot() if is_instance_valid(options) else {},"keys":keys.snapshot() if is_instance_valid(keys) else {},"video":video.snapshot() if is_instance_valid(video) else {},"full_entry_menu_parity":false,"unported_actions":["New/Load campaign","Movies","repository/news","complete modern configuration"]}
func close() -> void:
	if closed: return
	dismiss(); closed=true
	for owner in [main,options,keys,video,storage,bindings,assets,painter,loader]:
		if is_instance_valid(owner): owner.close()
	if is_instance_valid(_child_order): _child_order.close()
	if catalog!=null and catalog.has_method("release_ui_assets"): catalog.release_ui_assets()
	text.close(); catalog=null
func _exit_tree() -> void: close()
