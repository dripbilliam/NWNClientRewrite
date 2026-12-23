extends Node
signal multiplayer_requested
signal options_requested
signal exit_requested
signal disconnect_requested(save_character: bool)
signal export_requested
signal playing_options_changed(active: bool)
const MenuAssets=preload("res://systems/native_data/asset_service.gd")
var playing_query: Callable
var options_key_query: Callable
var escape_override: Callable
var native_frame
var alloy_renderer
var video_owner
var window_settings
var key_bindings
var key_owner
var observed_bindings
var native_scope: Array=[]
var lobby_state: Dictionary={}
var native_playing:=false
var playing_options_active:=false
var layout_path:="user://native-menu-layout.cfg"
var retained_position:=Vector2.INF
var child_return_scope: Array=[]
var pregame
var pregame_cleanup: Dictionary={}
var menu_audio_assets
var menu_click_stream: AudioStream
var menu_click_players: Array[AudioStreamPlayer] = []
var menu_click_next := 0
var menu_click_job:=-1
var menu_music_job := -1
var menu_music_wanted := false
var menu_music_admitted := false
var menu_music_player: AudioStreamPlayer
var menu_music_theme := SoundOptions.DEFAULT_MENU_THEME
const MENU_CLICK_POLYPHONY := 4
const SoundOptions = preload("res://systems/native_data/sound_options.gd")
var modal_lease=preload("res://systems/native_data/modal_lease.gd").new()
var modal_order
var modal_surfaces
var native_configuration: Dictionary={}
var native_configuration_serial:=0
const CxOptions = preload("res://tools/alloy/cx_options.gd")

func _cx_options() -> bool:
	return native_frame is CxOptions

func _menu_visible() -> bool:
	return _cx_options() and native_frame.visible

func set_modal_order(order,surfaces=null) -> void:
	modal_order=order;modal_surfaces=surfaces;modal_lease.configure(self,order,surfaces)
	if not modal_lease.admission_changed.is_connected(modal_admission_changed):modal_lease.admission_changed.connect(modal_admission_changed)
	if is_instance_valid(native_frame):native_frame.set_modal_order(order,surfaces,null,modal_lease.admits)
	if is_instance_valid(video_owner):video_owner.set_modal_order(order,surfaces,null)
	if is_instance_valid(key_owner):key_owner.set_modal_order(order,surfaces,null)
	if native_playing and _menu_visible(): modal_lease.activate(native_scope)

func modal_admission_changed(admitted: bool) -> void:
	if not admitted and _cx_options(): native_frame.cancel_input()

func modal_input_admitted() -> bool:
	if _cx_options() and native_frame.confirming: return native_frame.confirmation_admitted()
	return modal_lease.admits()

func _ready() -> void:
	SoundOptions.clips.gains_refreshed.connect(refresh_menu_click_gains)
	get_viewport().size_changed.connect(place)

func choose(id: String,save_character: bool=false) -> void:
	if not modal_lease.admits():return
	dismiss(id=="options" and playing_options_active)
	if id == "multiplayer": multiplayer_requested.emit()
	elif id == "options": options_requested.emit()
	elif id == "exit": exit_requested.emit()
	elif id == "disconnect": disconnect_requested.emit(save_character)
	elif id == "export": export_requested.emit()

func open(playing: bool) -> void:
	# There is no substitute window while a connection is changing.
	if playing and (not _cx_options() or not native_configuration.is_empty()): return
	if not playing and not is_instance_valid(pregame): return
	native_playing = playing
	set_playing_options_active(playing)
	if not playing:
		if _cx_options(): native_frame.dismiss()
		pregame.open()
		return
	stop_menu_music()
	if is_instance_valid(pregame): pregame.dismiss()
	update_native()
	native_frame.open()
	modal_lease.activate(native_scope)

func set_playing_options_active(active: bool) -> void:
	if active==playing_options_active: return
	playing_options_active=active
	playing_options_changed.emit(active)

func configure_pregame(sources: Dictionary,cache_path: String,music_theme: String=SoundOptions.DEFAULT_MENU_THEME,splash_setting: Variant=null) -> void:
	close_pregame()
	menu_music_theme=music_theme
	pregame=preload("res://systems/native_pregame_menu.gd").new()
	pregame.alloy_renderer=alloy_renderer
	add_child(pregame)
	pregame.configure(sources,cache_path,layout_path,window_settings,splash_setting)
	pregame.set_button_audio_status(false)
	pregame.button_sound_requested.connect(play_menu_click)
	pregame.main_menu_admitted.connect(start_menu_music)
	pregame.multiplayer_requested.connect(func():choose("multiplayer"))
	pregame.exit_requested.connect(func():choose("exit"))
	pregame.client_settings_requested.connect(func():options_requested.emit())
	pregame.source_ready.connect(func(_text, catalog, cache):
		configure_menu_audio(catalog, cache))

func configure_menu_audio(catalog,cache_path: String) -> void:
	if is_instance_valid(menu_audio_assets):menu_audio_assets.close();menu_audio_assets.queue_free()
	menu_audio_assets=MenuAssets.new();add_child(menu_audio_assets);menu_audio_assets.configure(catalog);menu_audio_assets.cache_directory=cache_path
	menu_audio_assets.completed.connect(menu_audio_ready.bind(menu_audio_assets))
	menu_music_job=-1
	request_menu_music()
	clear_menu_clicks()
	menu_click_job=menu_audio_assets.request("gui_button",4,"wave-native-v1")
	if menu_click_job<0 and is_instance_valid(pregame):pregame.set_button_audio_status(false,menu_audio_assets.failure)

func menu_audio_ready(id: int,result: Dictionary,owner) -> void:
	if owner!=menu_audio_assets:return
	if id==menu_music_job:
		menu_music_job=-1
		if menu_music_wanted and str(result.get("error", "")).is_empty(): play_menu_music(result.bytes)
		return
	if id!=menu_click_job:return
	menu_click_job=-1
	if not str(result.get("error","")).is_empty():
		if is_instance_valid(pregame):pregame.set_button_audio_status(false,str(result.error))
		return
	var data: Dictionary=result.get("value",{});var bytes: PackedByteArray=result.get("bytes",PackedByteArray())
	var stream: AudioStream
	if data.get("codec","")=="pcm16":
		var wave:=AudioStreamWAV.new();wave.format=AudioStreamWAV.FORMAT_16_BITS;wave.stereo=int(data.channels)==2;wave.mix_rate=int(data.sampleRate);wave.data=data.pcm;stream=wave
	elif data.get("codec","")=="wav":stream=AudioStreamWAV.load_from_buffer(bytes)
	if stream!=null and stream.get_length()>0:
		menu_click_stream=stream
		if is_instance_valid(pregame):pregame.set_button_audio_status(true)
	elif is_instance_valid(pregame):pregame.set_button_audio_status(false,"Original gui_button could not be decoded")

func start_menu_music() -> void:
	menu_music_admitted=true
	if menu_music_wanted: return
	menu_music_wanted=true
	request_menu_music()

func request_menu_music() -> void:
	if not menu_music_wanted or menu_music_theme.is_empty() or not is_instance_valid(menu_audio_assets): return
	if is_instance_valid(menu_music_player) and menu_music_player.playing: return
	# The original intro source opens a looping type-8 BMU by resref.
	menu_music_job=menu_audio_assets.request(menu_music_theme,8)

func play_menu_music(bytes: PackedByteArray) -> void:
	var stream:=preload("res://systems/native_data/bmu_wave.gd").playback(bytes,true)
	if stream==null: return
	if not is_instance_valid(menu_music_player):
		menu_music_player=AudioStreamPlayer.new()
		menu_music_player.bus=SoundOptions.MUSIC_BUS
		add_child(menu_music_player)
	menu_music_player.stream=stream
	menu_music_player.play()

func stop_menu_music() -> void:
	if not menu_music_wanted: return
	menu_music_wanted=false
	menu_music_job=-1
	if is_instance_valid(menu_music_player):
		menu_music_player.stop()
		menu_music_player.stream=null

func play_menu_click() -> void:
	if menu_click_stream==null: return
	# Each overlapping one-shot keeps the gain it received when it started.
	if menu_click_next == menu_click_players.size():
		var added := AudioStreamPlayer.new()
		added.bus = SoundOptions.EFFECTS_BUS
		add_child(added)
		menu_click_players.append(added)
	var player := menu_click_players[menu_click_next]
	if player.playing: player.stop()
	if player.stream != menu_click_stream: player.stream = menu_click_stream
	player.volume_linear = SoundOptions.clips.gain(false)
	player.play()
	menu_click_next = (menu_click_next + 1) % MENU_CLICK_POLYPHONY

func refresh_menu_click_gains() -> void:
	var gain := SoundOptions.clips.gain(false)
	for player in menu_click_players:
		if player.playing: player.volume_linear = gain

func clear_menu_clicks() -> void:
	for player in menu_click_players:
		player.stop()
		player.stream = null
	menu_click_stream = null
	menu_click_next = 0

func close_pregame() -> void:
	stop_menu_music()
	menu_music_admitted=false
	if is_instance_valid(pregame): pregame.close(); pregame_cleanup=pregame.snapshot(); pregame.queue_free()
	pregame=null

func _create_cx_video(text) -> void:
	video_owner=preload("res://tools/alloy/cx_video_options.gd").new()
	add_child(video_owner)
	video_owner.configure(self,text,window_settings,layout_path)
	video_owner.set_modal_order(modal_order,modal_surfaces,null)
	video_owner.finished.connect(child_closed)

func _create_cx_controls(text) -> void:
	key_owner=preload("res://tools/alloy/cx_key_settings.gd").new()
	add_child(key_owner)
	key_owner.configure(self,text,key_bindings,layout_path)
	key_owner.set_modal_order(modal_order,modal_surfaces,null)
	key_owner.finished.connect(child_closed)

# Both synchronous snapshots and budgeted entry use the same CX owners.

func configure_native(text, value: Array) -> void:
	var state := begin_native_configuration(text, value)
	while native_configuration_current(state):
		if native_configuration_step(state).done: return

func begin_native_configuration(text, value: Array) -> Dictionary:
	cancel_native_configuration()
	native_configuration_serial += 1
	native_configuration = {"serial":native_configuration_serial, "phase":0, "text":text, "scope":value.duplicate()}
	return native_configuration

func native_configuration_current(state: Dictionary) -> bool:
	return not state.is_empty() and is_same(native_configuration,state) and int(state.serial)==native_configuration_serial and not is_queued_for_deletion()

func native_configuration_phase(state: Dictionary) -> String:
	const PHASES = ["retire", "options", "video", "controls", "layout"]
	return PHASES[clampi(int(state.phase), 0, PHASES.size() - 1)]

func native_configuration_step(state: Dictionary) -> Dictionary:
	if not native_configuration_current(state): return {"done":true, "accepted":false}
	match int(state.phase):
		0:
			if is_instance_valid(pregame): pregame.dismiss()
			if not native_configuration_current(state): return {"done":true, "accepted":false}
			_release_options()
		1:
			native_scope = state.scope
			native_frame = CxOptions.new()
			add_child(native_frame)
			if not native_configuration_current(state): return {"done":true, "accepted":false}
			native_frame.configure(self, state.text)
			native_frame.set_modal_order(modal_order, modal_surfaces, null, modal_lease.admits)
		2:
			if is_instance_valid(window_settings): _create_cx_video(state.text)
		3:
			if is_instance_valid(key_bindings):
				observed_bindings = key_bindings
				if not observed_bindings.changed.is_connected(update_native): observed_bindings.changed.connect(update_native)
				_create_cx_controls(state.text)
		4:
			var saved := ConfigFile.new()
			if not layout_path.is_empty() and saved.load(layout_path) == OK:
				var position: Variant = saved.get_value("positions", "ingame_options", Vector2.INF)
				if position is Vector2 and position.is_finite(): retained_position = position
			native_configuration = {}
			return {"done":true, "accepted":true}
	if not native_configuration_current(state): return {"done":true, "accepted":false}
	state.phase += 1
	return {"done":false}

func cancel_native_configuration(state: Dictionary = {}) -> void:
	if native_configuration.is_empty() or not state.is_empty() and not is_same(native_configuration, state): return
	native_configuration = {}
	native_configuration_serial += 1
	_release_options()

func set_native_scope(value: Array) -> void:
	if value!=native_scope: dismiss()
	native_scope=value.duplicate(); update_native()

func observe_lobby(value: Dictionary) -> void:
	var phase := str(value.get("phase", ""))
	if phase in ["area-loading", "playing"]: stop_menu_music()
	elif menu_music_admitted and phase in ["menu", "closed"]: start_menu_music()
	lobby_state=value.duplicate(true); update_native()

func update_native() -> void:
	if not is_instance_valid(native_frame): return
	var connected: bool=bool(lobby_state.get("connected",false)); var busy: bool=bool(lobby_state.get("busy",false))
	# Stock Save and Load require a server hosted by this client process.
	# The connected server and character-export capabilities are independent.
	native_frame.set_context(native_scope,{"resumegamebutton":true,"xbutton":true,"gamebutton":true,"controlsbutton":is_instance_valid(key_owner) and key_owner.art_ready() and key_bindings.bindings_ready,"videooptionsbutton":is_instance_valid(video_owner) and video_owner.art_ready(),"exitbutton":connected and not busy,"savecharbutton":connected and not busy and str(lobby_state.get("phase","")) in ["playing","area-loading"]})

func native_action(tag: String) -> void:
	if tag=="videooptionsbutton" and (not is_instance_valid(video_owner) or not video_owner.art_ready()): return
	if tag=="controlsbutton" and (not is_instance_valid(key_owner) or not key_owner.art_ready()): return
	match tag:
		"resumegamebutton","xbutton": dismiss()
		"gamebutton":
			var previous:=native_scope.duplicate(); choose("options"); child_return_scope=previous
		"videooptionsbutton":
			var previous:=native_scope.duplicate(); dismiss(true); child_return_scope=previous; video_owner.show_page(previous)
		"controlsbutton":
			var previous:=native_scope.duplicate(); dismiss(true); child_return_scope=previous; key_owner.show_page(previous)
		"savecharbutton": choose("export")
		"exitbutton": native_frame.ask_exit()
		"exit-confirmed":
			# BNXR allow-local-vault is the server option at +0x18 read by
			# stock 0x14082f9d6 during an admitted world exit.
			if lobby_state.get("localAllowed",false)==true and lobby_state.get("phase")=="playing":
				native_frame.ask_exit(true)
			else: choose("disconnect")
		"exit-save-local": choose("disconnect",true)
		"exit-without-save": choose("disconnect")

func dismiss(keep_playing_scope: bool=false) -> void:
	modal_lease.retire()
	child_return_scope.clear()
	if is_instance_valid(pregame): pregame.dismiss()
	if is_instance_valid(key_owner): key_owner.retire_scope()
	if is_instance_valid(video_owner): video_owner.retire_scope()
	if is_instance_valid(native_frame): native_frame.dismiss()
	if not keep_playing_scope: set_playing_options_active(false)

func child_closed() -> void:
	if is_instance_valid(pregame) and pregame.child_closed(): return
	var restore: bool=not child_return_scope.is_empty() and child_return_scope==native_scope and native_playing and is_instance_valid(native_frame) and bool(lobby_state.get("connected",false))
	child_return_scope.clear()
	if restore: open(true)
	elif not _menu_visible(): set_playing_options_active(false)

func detach_native() -> void:
	if not native_configuration.is_empty():
		cancel_native_configuration()
		return
	_release_options()

func _release_options() -> void:
	modal_lease.retire()
	child_return_scope.clear()
	set_playing_options_active(false)
	if is_instance_valid(observed_bindings) and observed_bindings.changed.is_connected(update_native): observed_bindings.changed.disconnect(update_native)
	observed_bindings=null
	if is_instance_valid(key_owner): key_owner.close(); key_owner.queue_free()
	key_owner=null
	if is_instance_valid(video_owner): video_owner.close(); video_owner.queue_free()
	video_owner=null
	if is_instance_valid(native_frame): native_frame.close(); native_frame.queue_free()
	native_frame=null; native_scope.clear(); native_playing=false

func place() -> void:
	if _cx_options(): native_frame.place()

func save_position(location: Vector2) -> void:
	if not location.is_finite(): return
	retained_position = location
	if layout_path.is_empty(): return
	var saved:=ConfigFile.new(); saved.load(layout_path); saved.set_value("positions","ingame_options",retained_position); saved.save(layout_path)

func blocks_pointer(point: Vector2) -> bool:
	if is_instance_valid(pregame) and pregame.wanted: return true
	for child in [key_owner, video_owner]:
		if is_instance_valid(child) and child.visible: return child.pick(point) >= 0
	return _cx_options() and native_frame.pick(point) >= 0

func has_pointer_capture() -> bool:
	if is_instance_valid(alloy_renderer) and is_instance_valid(pregame):
		for surface in [pregame.main,pregame.options,pregame.keys,pregame.video]:
			if is_instance_valid(surface) and surface.has_pointer_capture(): return true
	if is_instance_valid(key_owner) and key_owner.visible: return key_owner.has_pointer_capture()
	if is_instance_valid(video_owner) and video_owner.visible: return video_owner.has_pointer_capture()
	return _cx_options() and native_frame.has_pointer_capture()

func _unhandled_key_input(event: InputEvent) -> void:
	if is_instance_valid(alloy_renderer) and not alloy_renderer.window_accepts_input(): return
	if not event is InputEventKey or not event.pressed or event.echo: return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit: return
	if is_instance_valid(key_bindings) and options_key_query.is_valid() and options_key_query.call() and key_bindings.action_matches(70,event):
		if playing_options_active: dismiss()
		else: open(true)
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(key_owner) and key_owner.visible or is_instance_valid(video_owner) and video_owner.visible:return
	if _menu_visible() and not modal_input_admitted():return
	if event.keycode!=KEY_ESCAPE: return
	if escape_override.is_valid() and escape_override.call(): pass
	elif _menu_visible(): dismiss()
	else: open(playing_query.call() if playing_query.is_valid() else false)
	get_viewport().set_input_as_handled()

func _input(event: InputEvent) -> void:
	if is_instance_valid(alloy_renderer) and not alloy_renderer.window_accepts_input(): return
	if is_instance_valid(alloy_renderer) and alloy_renderer.pre_main_input(event):
		get_viewport().set_input_as_handled()
		return
	if _menu_visible() and not modal_input_admitted():return
	if not event is InputEventKey or not event.pressed or event.echo or event.keycode!=KEY_ESCAPE: return
	if is_instance_valid(pregame) and pregame.escape(): get_viewport().set_input_as_handled(); return
	if is_instance_valid(key_owner) and key_owner.visible:
		if key_owner.modal_lease.admits():key_owner.finish_page(false); get_viewport().set_input_as_handled()
		return
	if is_instance_valid(video_owner) and video_owner.visible:
		if video_owner.modal_lease.admits():video_owner.finish_page(); get_viewport().set_input_as_handled()
		return
	if _menu_visible():
		if is_instance_valid(native_frame) and native_frame.confirmation_admitted(): native_frame.confirm_result(false)
		else: dismiss()
		get_viewport().set_input_as_handled()
	elif escape_override.is_valid() and escape_override.call(): get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what==NOTIFICATION_APPLICATION_FOCUS_OUT and is_instance_valid(alloy_renderer)):
		if is_instance_valid(alloy_renderer) and is_instance_valid(pregame):
			alloy_renderer.pre_main_press_lost()
			for surface in [pregame.main,pregame.options,pregame.keys,pregame.video]:
				if is_instance_valid(surface): surface.cancel_input()
			if is_instance_valid(pregame.keys): pregame.keys.stop_capture()
		if _cx_options():native_frame.cancel_input()

func _exit_tree() -> void:
	cancel_native_configuration()
	modal_lease.close()
	if is_instance_valid(menu_audio_assets):menu_audio_assets.close()
	if SoundOptions.clips.gains_refreshed.is_connected(refresh_menu_click_gains):
		SoundOptions.clips.gains_refreshed.disconnect(refresh_menu_click_gains)
	clear_menu_clicks()
	close_pregame()
