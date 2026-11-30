extends SceneTree
const SessionCatalog=preload("res://systems/native_data/session_catalog.gd")
const Menu=preload("res://systems/native_main_menu.gd")
const Pregame=preload("res://systems/native_pregame_menu.gd")
const Frame=preload("res://systems/native_entry_menu_frame.gd")
const Splash=preload("res://systems/native_startup_splash.gd")
const Options=preload("res://systems/native_render_settings.gd")
const SoundOptions=preload("res://systems/native_data/sound_options.gd")
class MockPage:
	extends Control
	var layout_ready:=true
	var buttons: Dictionary={}
	func art_ready() -> bool:return true
	func cohort_snapshot() -> Dictionary:return {"ready":layout_ready,"failures":[],"scope":"test"}
	func set_context(_scope: Array,_enabled: Dictionary,_colors: Dictionary={}) -> void:pass
	func dismiss() -> void:hide()
var failures: Array=[]
func _initialize() -> void:call_deferred("run")
func check(ok: bool,label: String) -> void:
	print(("PASS " if ok else "FAIL ")+label)
	if not ok:failures.append(label)
func run() -> void:
	var install="C:/Users/Niflheim/Desktop/Tools/Local Tools/FullDecomp/NwnRootInstall"
	var prepared:=SessionCatalog.prepare({"install":install})
	var catalog=prepared.catalog
	check(prepared.error.is_empty() and catalog.has_resource("mus_theme_main",8),"The session catalog mounts the original loose BMU")
	if not failures.is_empty():quit(1);return
	var menu=Menu.new();root.add_child(menu)
	menu.configure_menu_audio(catalog,"")
	for i in 300:
		if menu.menu_click_stream!=null:break
		await process_frame
	check(menu.menu_click_stream!=null,"Original gui_button sound decodes from installed resource")
	if menu.menu_click_stream!=null:check(menu.menu_click_stream.get_length()>0.05,"Original button cue has playable duration")
	var retired_owner=menu.menu_audio_assets
	menu.configure_menu_audio(catalog,"")
	var current_job: int=menu.menu_click_job
	menu.menu_audio_ready(current_job,{"error":"stale owner"},retired_owner)
	check(menu.menu_click_job==current_job and menu.menu_click_stream==null,"Retired asset completion cannot publish into reconfigured menu")
	for i in 300:
		if menu.menu_click_stream!=null:break
		await process_frame
	check(menu.menu_click_stream!=null,"Reconfigured menu restores original button sound")
	var profile=ProjectSettings.globalize_path("user://nwn81-menu-audio-test")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--profile="): profile=argument.trim_prefix("--profile=")
	DirAccess.make_dir_recursive_absolute(profile)
	var settings=FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[sound.music]\nvolume = 0.0\nmain-menu-theme = \"MUS_THEME_MAIN\" # stock resref\n[sound.effects]\nvolume = 0.0\n[sound.voices]\nvolume = 0.875\n[sound.3d]\nbias = 1.25\n");settings.close()
	var options:=Options.new();root.add_child(options)
	options.setup(profile.path_join("options.cfg"),"",false,"","",profile)
	var bus:=AudioServer.get_bus_index(SoundOptions.EFFECTS_BUS)
	check(options.sound_effects_volume==0.0 and bus>0 and AudioServer.is_bus_mute(bus),"Existing profile effects mute initializes the live sound bus")
	check(options.sound_voices_volume==0.875 and is_equal_approx(AudioServer.get_bus_volume_linear(AudioServer.get_bus_index(SoundOptions.VOICES_BUS)),0.875),"An existing stock voice level is read independently of effects")
	check(options.sound_3d_bias==1.25 and SoundOptions.clips.gain(false)==0.75,"An existing stock bias is loaded for menu audio")
	var music_bus:=AudioServer.get_bus_index(SoundOptions.MUSIC_BUS)
	check(options.sound_main_menu_theme=="mus_theme_main" and options.sound_music_volume==0.0 and AudioServer.is_bus_mute(music_bus),"The original profile supplies the theme and initial music gain")
	check(SoundOptions.world_bus(1)==SoundOptions.MUSIC_BUS,"Stock priority-one clips select Music Volume")
	menu.play_menu_click()
	var first: AudioStreamPlayer = menu.menu_click_players.front()
	check(first.bus==SoundOptions.EFFECTS_BUS and is_equal_approx(first.volume_linear,0.75),"Original button cue uses effects and the current flat-clip gain")
	settings=FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[sound.effects]\nvolume = 0.125 # retained profile fallback\n");settings.close()
	check(is_equal_approx(SoundOptions.profile_settings(profile).effects_volume,0.125),"Legacy profile volume is read with stock inline comment handling")
	options.set_sound_3d_bias(1.5)
	menu.play_menu_click()
	var latest: AudioStreamPlayer = menu.menu_click_players.back()
	check(first.playing and latest.playing and first!=latest and is_equal_approx(first.volume_linear,0.75) and is_equal_approx(latest.volume_linear,0.5),"Overlapping clicks latch their own flat-clip gain while the bias alone changes")
	options.set_sound_effects_volume(0.25)
	check(not AudioServer.is_bus_mute(bus) and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.25) and is_equal_approx(first.volume_linear,0.5) and is_equal_approx(latest.volume_linear,0.5),"The category volume callback reapplies stored bias to current clicks without restarting them")
	check(FileAccess.get_file_as_string(profile.path_join("settings.tml")).contains("0.125"),"Replacement edits leave the original settings file untouched")
	var pregame=Pregame.new();root.add_child(pregame)
	pregame.status=Label.new();pregame.add_child(pregame.status)
	pregame.main=MockPage.new();pregame.add_child(pregame.main)
	var clicks:=[0]
	pregame.button_sound_requested.connect(func():clicks[0]+=1)
	pregame.main_menu_admitted.connect(menu.start_menu_music)
	pregame.main_action("multibutton")
	check(clicks[0]==0,"Inactive pregame action makes no cue")
	pregame.wanted=true;pregame.page="main";pregame.set_button_audio_status(false)
	check(not pregame.main.visible and pregame.status.visible,"Cold visible menu waits for original button sound")
	pregame.main_action("multibutton")
	check(clicks[0]==0 and pregame.wanted,"Pending audio cannot accept a first action")
	pregame.set_button_audio_status(true)
	check(pregame.main.visible,"Ready sound reveals the first clickable menu")
	for i in 300:
		if is_instance_valid(menu.menu_music_player) and menu.menu_music_player.playing:break
		await process_frame
	var theme: AudioStreamPlayer=menu.menu_music_player
	check(is_instance_valid(theme) and theme.playing and theme.stream is AudioStreamMP3 and theme.stream.loop and theme.stream.get_length()>30.0 and theme.bus==SoundOptions.MUSIC_BUS,"Admitting the main menu starts the original looping BMU on the music bus")
	if is_instance_valid(theme) and theme.has_stream_playback():
		var playback:=weakref(theme.get_stream_playback())
		for phase in ["menu","connecting","resources","character-selection"]:menu.observe_lobby({"phase":phase})
		options.set_sound_music_volume(0.31)
		check(not AudioServer.is_bus_mute(music_bus) and is_equal_approx(AudioServer.get_bus_volume_linear(music_bus),0.31) and theme.get_stream_playback()==playback.get_ref(),"Pregame navigation and live gain leave the looping stream in flight")
	menu.observe_lobby({"phase":"area-loading"})
	check(is_instance_valid(theme) and not theme.playing and theme.stream==null,"First area admission retires the menu source")
	menu.observe_lobby({"phase":"playing"})
	check(menu.menu_music_job<0,"World playback cannot restart the menu source")
	menu.observe_lobby({"phase":"closed"})
	for i in 300:
		if is_instance_valid(theme) and theme.playing:break
		await process_frame
	check(is_instance_valid(theme) and theme.playing,"Returning from a playing session starts the menu theme again")
	if is_instance_valid(theme) and theme.playing:
		options.set_sound_effects_volume(0.0)
		var capture:=AudioEffectCapture.new()
		var index:=AudioServer.get_bus_effect_count(0)
		AudioServer.add_bus_effect(0,capture)
		theme.seek(20.0)
		await create_timer(0.25).timeout
		var audible:=capture.get_buffer(capture.get_frames_available())
		check(Array(audible).any(func(sample: Vector2):return sample.length_squared()>0.000001),"The original BMU produces measurable music at the master mixer")
		options.set_sound_music_volume(0.0)
		await create_timer(0.1).timeout
		capture.clear_buffer()
		await create_timer(0.12).timeout
		var muted:=capture.get_buffer(capture.get_frames_available())
		check(not muted.is_empty() and Array(muted).all(func(sample: Vector2):return sample.is_zero_approx()) and theme.playing,"Zero gain silences the actual music mix while keeping the playback clock")
		AudioServer.remove_bus_effect(0,index)
	var theme_playback: WeakRef
	if is_instance_valid(theme) and theme.has_stream_playback(): theme_playback=weakref(theme.get_stream_playback())
	menu.stop_menu_music()
	settings=FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[sound.music]\nmain-menu-theme = \"\"\n");settings.close()
	menu.menu_music_theme=SoundOptions.profile_settings(profile).main_menu_theme
	menu.start_menu_music()
	check(menu.menu_music_job<0 and (not is_instance_valid(theme) or not theme.playing),"An explicit empty stock resref disables the theme")
	options.queue_free()
	pregame.wanted=true;pregame.page="main";pregame.main_action("multibutton")
	check(clicks[0]==0 and not pregame.wanted,"The release action does not replay the press cue")
	var page:=Frame.new();root.add_child(page);page.layout_ready=true;page.scope=["test"]
	var button:=Button.new();page.add_child(button);page.buttons["multibutton"]=button
	button.button_down.connect(page.button_down.bind("multibutton"))
	button.pressed.connect(page.invoke.bind("multibutton"))
	page.button_sound_requested.connect(func():clicks[0]+=1)
	var actions:=[0]
	page.action_requested.connect(func(_tag):actions[0]+=1)
	button.button_down.emit()
	check(clicks[0]==1 and actions[0]==0,"An accepted press plays the cue before releasing the action")
	button.pressed.emit()
	check(clicks[0]==1 and actions[0]==1,"Release dispatches one action while keeping one sound")
	button.disabled=true;button.button_down.emit();button.pressed.emit()
	check(clicks[0]==1 and actions[0]==1,"Disabled controls cannot play or run the action")
	button.disabled=false;button.button_down.emit();page.revision+=1;button.pressed.emit()
	check(clicks[0]==2 and actions[0]==1,"Scope retirement rejects a stale release without replaying its cue")
	page.queue_free()
	check(Splash.enabled(profile),"Omitted splash setting uses the original schema default")
	settings=FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[graphics.intro.splash]\n enabled = false # skip the legal panel\n");settings.close()
	check(not Splash.enabled(profile),"Explicit original splash setting can skip the legal panel")
	var splash:=Splash.new();root.add_child(splash);splash.artwork=TextureRect.new();splash.add_child(splash.artwork)
	splash.artwork.texture=ImageTexture.create_from_image(Image.create_empty(1,1,false,Image.FORMAT_RGBA8))
	splash.open_once();splash.set_process(false);splash._process(0.0)
	check(splash.visible and splash.covers_menu() and is_zero_approx(splash.artwork.modulate.a),"Legal art begins with the stock fade-in")
	splash._process(0.6);splash._process(4.9)
	check(splash.covers_menu() and is_equal_approx(splash.artwork.modulate.a,1.0),"Legal art holds at full opacity before menu admission")
	splash._process(0.2)
	check(splash.visible and not splash.covers_menu() and splash.artwork.modulate.a<1.0,"The main menu can open underneath the fade-out")
	splash._process(1.6);splash.open_once()
	check(not splash.visible and not splash.covers_menu(),"The completed startup splash does not replay on a return to menu")
	splash.queue_free()
	pregame.queue_free()
	var playback_refs: Array[WeakRef] = []
	for player in menu.menu_click_players:
		if player.has_stream_playback(): playback_refs.append(weakref(player.get_stream_playback()))
	menu.clear_menu_clicks()
	if is_instance_valid(menu.menu_audio_assets):menu.menu_audio_assets.close()
	menu.queue_free();await process_frame
	for i in 4:await process_frame
	var deadline := Time.get_ticks_msec()+500
	while playback_refs.any(func(reference):return reference.get_ref()!=null) and Time.get_ticks_msec()<deadline:
		await create_timer(0.005).timeout
	check(playback_refs.all(func(reference):return reference.get_ref()==null),"Retired overlapping clicks release their playback at the mixer")
	if theme_playback!=null:
		deadline=Time.get_ticks_msec()+500
		while theme_playback.get_ref()!=null and Time.get_ticks_msec()<deadline: await create_timer(0.005).timeout
		check(theme_playback.get_ref()==null,"Retired pregame releases the original theme mixer playback")
	quit(0 if failures.is_empty() else 1)
