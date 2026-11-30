extends SceneTree

const Movie = preload("res://systems/native_movie_player.gd")

# The renderer still decodes and mixes the real movie's audio in this fixture.
# The worker routes its test analyser through a zero-gain output.
class QuietMovie:
	extends Movie
	func play(clips: Array, volume: float=1.0, _verify_audio: bool=false) -> bool:
		return super(clips,volume,true)

var checks := 0
var failures: Array[String] = []

func _initialize() -> void: call_deferred("run")

func check(value: bool, description: String) -> void:
	checks += 1
	if not value: failures.append(description)

func key_event(code: Key, unicode: int=0, echo: bool=false, pressed: bool=true) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.unicode = unicode
	key.echo = echo
	key.pressed = pressed
	return key

func mouse_event(button: MouseButton, pressed: bool=true) -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = button
	click.pressed = pressed
	return click

func run() -> void:
	var args: Dictionary = {}
	for value in OS.get_cmdline_user_args():
		if value.contains("="): args[value.get_slice("=",0)] = value.substr(value.find("=")+1)
	var report := str(args.get("--report",""))
	if not report.is_absolute_path() or FileAccess.file_exists(report):
		quit(2)
		return
	var sources := {"install":args.get("--install",""),"movieExecutable":args.get("--electron",""),
		"movieScript":args.get("--worker",""),"movieRuntimeHome":report.get_base_dir().path_join("movie-profile")}
	var profile := report.get_base_dir().path_join("original-profile")
	check(Movie.installed_preferences(profile) == {"movies_enabled":true,"intro_movie_enabled":true},
		"missing stock values preserve both native defaults")
	DirAccess.make_dir_absolute(profile)
	var settings := FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[graphics.movies] # comment\n\tenabled = false\n\t[graphics.movies.intro]\n" +
		'\t\tenabled = "false"\n[graphics.intro.splash]\nenabled = false\n')
	settings.close()
	check(Movie.installed_preferences(profile) == {"movies_enabled":false,"intro_movie_enabled":true},
		"only an unquoted Boolean from the exact movie sections overrides the default")
	settings = FileAccess.open(profile.path_join("settings.tml"),FileAccess.WRITE)
	settings.store_string("[graphics.movies]\nenabled = true\n[graphics.movies.intro]\nenabled = false # comment\n")
	settings.close()
	check(Movie.installed_preferences(profile) == {"movies_enabled":true,"intro_movie_enabled":false},
		"stock intro and master values are read independently")
	check(Movie.supports_sources(sources),"installed movie paths provide the shared capability")
	check(not Movie.supports_sources(sources.merged({"movieExecutable":"relative.exe"},true)),
		"a relative worker executable does not provide the capability")
	check(not Movie.skips_on_input(key_event(KEY_SHIFT)) and not Movie.skips_on_input(key_event(KEY_F1))
		and not Movie.skips_on_input(key_event(KEY_ESCAPE,0,false,false)),
		"movie input excludes physical modifier-only keys, unmapped function keys and releases")
	var fullscreen_shortcut := key_event(KEY_ENTER)
	fullscreen_shortcut.alt_pressed = true
	check(not Movie.skips_on_input(fullscreen_shortcut) and Movie.skips_on_input(key_event(KEY_TAB))
		and Movie.skips_on_input(key_event(KEY_KP_ENTER)),"movie keys preserve the separate fullscreen shortcut")
	check(not Movie.skips_on_input(mouse_event(MOUSE_BUTTON_RIGHT,false))
		and not Movie.skips_on_input(mouse_event(MOUSE_BUTTON_WHEEL_UP))
		and Movie.skips_on_input(mouse_event(MOUSE_BUTTON_LEFT)),"movie input accepts mouse down without wheel or release")
	for flags in [[false,true],[true,false],[false,false]]:
		var skipped := QuietMovie.new()
		root.add_child(skipped)
		skipped.configure(sources)
		check(not skipped.start_intro(flags[0],flags[1]) and not skipped.active and skipped.child_pid < 0,
			"saved movie gates suppress worker creation " + str(flags))
		check(not skipped.start_intro(true,true),"startup booleans apply once per boot")
		skipped.free()
	var movie := QuietMovie.new()
	root.add_child(movie)
	movie.configure(sources)
	var state := {"done":false,"active_name":"","playing_at":0,"presented_at_start":0,"size":[],"skipped":false}
	var order: Array[String] = []
	var receipts: Array[Dictionary] = []
	movie.clip_changed.connect(func(event: Dictionary):
		if event.get("event") == "loading":
			state.presented_at_start = movie.presented_frames
			state.size = []
		elif event.get("event") == "playing":
			state.active_name = event.name
			state.playing_at = Time.get_ticks_msec()
			state.presented_at_start = movie.presented_frames
			state.size = [event.width,event.height]
			state.skipped = false
			order.append(event.name)
		elif event.get("event") == "clip-ended":
			receipts.append(event.merged({"presented":movie.presented_frames - int(state.presented_at_start),"source_size":state.size}))
			state.active_name = "")
	movie.finished.connect(func(): state.done = true)
	check(movie.available() and movie.start_intro(true,true),"both enabled flags start the installed clip queue")
	var player_pid := movie.child_pid
	var saw_image := false
	var deadline := Time.get_ticks_msec() + 30000
	while not state.done and Time.get_ticks_msec() < deadline:
		await process_frame
		saw_image = saw_image or movie.first_frame and movie.surface.texture != null
		if state.active_name in ["biowarelogo","wotclogo","nwnintro"] and not state.skipped:
			var age := Time.get_ticks_msec() - int(state.playing_at)
			if age > (1700 if state.active_name == "nwnintro" else 450):
				state.skipped = true
				match state.active_name:
					"biowarelogo": root.push_input(key_event(KEY_ESCAPE,0,true),true)
					"wotclogo": root.push_input(mouse_event(MOUSE_BUTTON_MIDDLE),true)
					"nwnintro": root.push_input(key_event(KEY_A,97),true)
	check(state.done and not movie.active and movie.task < 0,"movie completion releases input and returns the presentation owner")
	check(saw_image,"installed movie pixels reached the Godot texture")
	check(order == Movie.INTRO,"startup movie order matches the stock queue")
	check(receipts.size() == 4 and receipts[0].outcome == "ended","the first clip reaches natural completion")
	check(receipts.size() == 4 and receipts[1].outcome == "skipped" and receipts[2].outcome == "skipped" and receipts[3].outcome == "skipped",
		"a repeated Escape press, middle mouse down, and text key skip individual clips")
	check(receipts.size() == 4 and receipts[3].frames > 10 and receipts[3].maxPcm > 0.0,
		"installed intro produces decoded VP8 video and nonzero Vorbis samples")
	check(receipts.size() == 4 and receipts[0].presented >= receipts[0].frames * 0.9
		and receipts[3].presented >= receipts[3].frames * 0.9,"raw presentation keeps pace with both installed movie sizes")
	var shutdown_deadline := Time.get_ticks_msec() + 2000
	while player_pid > 0 and OS.is_process_running(player_pid) and Time.get_ticks_msec() < shutdown_deadline:
		await process_frame
	check(player_pid > 0 and not OS.is_process_running(player_pid),"normal playback retires its worker process")
	state.done = false
	check(movie.play(["absent_movie_fixture"],0.0),"missing-file probe enters the movie owner")
	deadline = Time.get_ticks_msec() + 5000
	while not state.done and Time.get_ticks_msec() < deadline:
		await process_frame
	check(state.done and not movie.active and receipts.size() == 5 and receipts[4].outcome == "failed",
		"a missing installed file releases the presentation owner")
	state.done = false
	check(movie.play(["beamdog"],0.0),"retirement probe starts a live worker")
	var retired_pid := movie.child_pid
	movie.close()
	await process_frame
	check(not state.done and not movie.active and movie.task < 0 and movie.surface.texture == null,
		"explicit close clears playback without acknowledging a retired presentation owner")
	shutdown_deadline = Time.get_ticks_msec() + 2000
	while retired_pid > 0 and OS.is_process_running(retired_pid) and Time.get_ticks_msec() < shutdown_deadline:
		await process_frame
	check(retired_pid > 0 and not OS.is_process_running(retired_pid),"explicit close retires its worker process")
	movie.close()
	movie.free()
	var output := FileAccess.open(report,FileAccess.WRITE)
	output.store_string(JSON.stringify({"checks":checks,"failures":failures,"order":order,"receipts":receipts}))
	output.close()
	quit(0 if failures.is_empty() else 1)
