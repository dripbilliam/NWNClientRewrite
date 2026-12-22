extends Control

signal finished
signal clip_changed(receipt: Dictionary)

const INTRO := ["beamdog","biowarelogo","wotclogo","nwnintro"]
const MAX_WIDTH := 1280
const MAX_HEIGHT := 720
const FRAME_HEADER := 4
const MAX_PACKET := MAX_WIDTH * MAX_HEIGHT * 4 + FRAME_HEADER
const PROFILE_SECTIONS := {
	"[graphics.movies]":"movies_enabled",
	"[graphics.movies.intro]":"intro_movie_enabled",
}
var active := false
var intro_started := false
var executable := ""
var worker := ""
var install := ""
var home := ""
var child_pid := -1
var task := -1
var mailbox := Mutex.new()
var stopped := false
var ended := false
var alloy := false
var _renderer
var _rows := PackedByteArray()
var _movie_display := Vector2i.ZERO
var _complete := false
var _movie_check := false
var pending_frame: Image
var pending_events: Array[Dictionary] = []
var surface: TextureRect
var picture: ImageTexture
var first_frame := false
var skip_waiting := false
var skip_requested := false
var frame_received := false
var presented_frames := 0

static func installed_preferences(profile: String) -> Dictionary:
	var result := {"movies_enabled":true,"intro_movie_enabled":true}
	if profile.is_empty(): return result
	var settings := FileAccess.open(profile.path_join("settings.tml"),FileAccess.READ)
	if settings == null: return result
	var option := ""
	while not settings.eof_reached():
		var line := settings.get_line().get_slice("#",0).strip_edges()
		if line.begins_with("["):
			option = PROFILE_SECTIONS.get(line,"")
			continue
		if option.is_empty() or line.get_slice("=",0).strip_edges() != "enabled": continue
		var value := line.substr(line.find("=") + 1).strip_edges()
		result[option] = value != "false"
	return result

static func supports_sources(sources: Dictionary) -> bool:
	var program := str(sources.get("movieExecutable",""))
	var script := str(sources.get("movieScript",""))
	var game := str(sources.get("install",""))
	var profile := str(sources.get("movieRuntimeHome",ProjectSettings.globalize_path("user://native-movie-player")))
	return OS.get_name() == "Windows" and program.is_absolute_path() and script.is_absolute_path() \
		and game.is_absolute_path() and profile.is_absolute_path() \
		and FileAccess.file_exists(program) and FileAccess.file_exists(script) \
		and DirAccess.dir_exists_absolute(game.path_join("data/mov"))

func configure(sources: Dictionary, renderer = null) -> void:
	_renderer = renderer
	alloy = is_instance_valid(renderer)
	_movie_check = alloy and sources.get("movieCheck",false)
	executable = str(sources.get("movieExecutable",""))
	worker = str(sources.get("movieScript",""))
	install = str(sources.get("install",""))
	home = str(sources.get("movieRuntimeHome",ProjectSettings.globalize_path("user://native-movie-player")))
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if alloy:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_process(false)
		hide()
		return
	mouse_filter = Control.MOUSE_FILTER_STOP
	var background := ColorRect.new()
	background.color = Color.BLACK
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	surface = TextureRect.new()
	var bitmap := Shader.new()
	bitmap.code = "shader_type canvas_item; render_mode unshaded; void fragment() { COLOR = texture(TEXTURE, UV).bgra; }"
	var material := ShaderMaterial.new()
	material.shader = bitmap
	surface.material = material
	surface.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	surface.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(surface)
	surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(false)
	hide()

func available() -> bool:
	return supports_sources({"movieExecutable":executable,"movieScript":worker,"install":install,"movieRuntimeHome":home})

func start_intro(movies_enabled: bool, intro_enabled: bool, volume: float=1.0) -> bool:
	if intro_started: return false
	intro_started = true
	if not movies_enabled or not intro_enabled: return false
	var started := play(INTRO,volume,_movie_check)
	if alloy and not started: _renderer.movie_failed("Cannot start the installed decoder")
	return started

func play(clips: Array, volume: float=1.0, verify_audio: bool=false) -> bool:
	if active or task >= 0 or clips.is_empty() or not available(): return false
	var listener := TCPServer.new()
	if listener.listen(0,"127.0.0.1") != OK: return false
	var token := Crypto.new().generate_random_bytes(32).hex_encode()
	var arguments := PackedStringArray([worker,"--install="+install,"--clips="+",".join(clips),
		"--runtime-home="+home,"--volume="+str(clampf(volume,0.0,1.0)),
		"--transport-port="+str(listener.get_local_port()),"--transport-token="+token])
	if alloy: arguments.append("--alloy-rgba=true")
	if verify_audio: arguments.append("--verify-audio=true")
	child_pid = OS.create_process(executable,arguments,false)
	if child_pid <= 0:
		listener.stop()
		return false
	active = true
	stopped = false
	ended = false
	first_frame = false
	presented_frames = 0
	skip_waiting = false
	skip_requested = false
	frame_received = false
	_complete = false
	if not alloy:
		show()
		move_to_front()
	set_process(true)
	task = WorkerThreadPool.add_task(receive.bind(listener,token,child_pid),false,"Receive installed movie")
	return true

func skip() -> void:
	if not active or skip_waiting: return
	skip_waiting = true
	mailbox.lock()
	skip_requested = true
	mailbox.unlock()

func _input(event: InputEvent) -> void:
	if active and skips_on_input(event):
		skip()
		get_viewport().set_input_as_handled()

static func skips_on_input(event: InputEvent) -> bool:
	# Stock movie overrides GUI text/navigation presses and all three primary
	# mouse down slots. SDL keydown and text dispatch both allow repeats.
	if event is InputEventMouseButton:
		return event.pressed and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT,MOUSE_BUTTON_MIDDLE]
	if not event is InputEventKey or not event.pressed: return false
	match event.keycode:
		KEY_ENTER, KEY_KP_ENTER: return not event.alt_pressed
		KEY_ESCAPE, KEY_BACKSPACE, KEY_TAB, KEY_DELETE, KEY_HOME, KEY_END, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN: return true
	return event.unicode >= 32 and event.unicode != 127

func stopping(peer: StreamPeerTCP=null) -> bool:
	mailbox.lock()
	var value := stopped
	var skip_now := peer != null and skip_requested
	var acknowledge := peer != null and frame_received
	if skip_now: skip_requested = false
	if acknowledge: frame_received = false
	mailbox.unlock()
	if acknowledge: peer.put_u8(97)
	if skip_now: peer.put_u8(115)
	return value

func exact(peer: StreamPeerTCP, size: int, deadline: int, allow_skip: bool) -> PackedByteArray:
	var read := PackedByteArray()
	while read.size() < size and Time.get_ticks_msec() < deadline and not stopping(peer if allow_skip else null):
		if peer.poll() != OK or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: break
		var available_bytes := peer.get_available_bytes()
		if available_bytes > 0:
			var result := peer.get_partial_data(mini(available_bytes,size-read.size()))
			if result[0] != OK: break
			read.append_array(result[1])
			continue
		OS.delay_usec(1000)
	return read

func accept_movie(listener: TCPServer, token: String, pid: int) -> StreamPeerTCP:
	var deadline := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < deadline and not stopping():
		if not listener.is_connection_available():
			if not OS.is_process_running(pid): break
			OS.delay_usec(2000)
			continue
		var peer := listener.take_connection()
		if exact(peer,token.length(),Time.get_ticks_msec()+1500,false).get_string_from_ascii() == token:
			peer.set_no_delay(true)
			return peer
		peer.disconnect_from_host()
	return null

func receive(listener: TCPServer, token: String, pid: int) -> void:
	var peer := accept_movie(listener,token,pid)
	listener.stop()
	var complete := false
	# The independently selected Godot worker bounds its painted window.
	# CX receives the codec's full rows, including the installed HD intros.
	var packet_limit := 4096 * 2160 * 4 + FRAME_HEADER if alloy else MAX_PACKET
	while peer != null and not stopping(peer):
		var deadline := Time.get_ticks_msec() + 18000
		var header := exact(peer,5,deadline,true)
		if header.size() != 5: break
		var length := int(header.decode_u32(0)) - 1
		if length < 0 or length > packet_limit: break
		var payload := exact(peer,length,deadline,true)
		if payload.size() != length: break
		if header[4] == 3:
			complete = length == 0
			break
		if header[4] == 1:
			if length < FRAME_HEADER: break
			var width := int(payload.decode_u16(0))
			var height := int(payload.decode_u16(2))
			if width < 1 or height < 1 or length != FRAME_HEADER + width * height * 4: break
			if alloy:
				# A clip cannot end or replace these rows before their ACK.
				mailbox.lock()
				var occupied := not _rows.is_empty()
				if not occupied: _rows = payload
				mailbox.unlock()
				if occupied: break
				continue
			if width > MAX_WIDTH or height > MAX_HEIGHT: break
			# NativeImage's Windows bitmap is BGRA. The canvas shader swaps the
			# red and blue channels when it draws, without a CPU copy or re-encode.
			var frame := Image.create_from_data(width,height,false,Image.FORMAT_RGBA8,payload.slice(FRAME_HEADER))
			mailbox.lock()
			pending_frame = frame
			mailbox.unlock()
		elif header[4] == 2:
			var event: Variant = JSON.parse_string(payload.get_string_from_utf8())
			if event is Dictionary:
				mailbox.lock()
				pending_events.append(event)
				mailbox.unlock()
	if peer != null: peer.disconnect_from_host()
	mailbox.lock()
	_complete = complete
	ended = true
	mailbox.unlock()

func _process(delta: float) -> void:
	mailbox.lock()
	var frame := pending_frame
	var events := pending_events
	var rows := _rows
	var complete := _complete
	var done := ended
	pending_frame = null
	pending_events = []
	if frame != null: frame_received = true
	mailbox.unlock()
	for event in events:
		if event.get("event") in ["loading","clip-ended"]: skip_waiting = false
		if alloy:
			if event.get("event") in ["loading", "clip-ended"]:
				_movie_display = Vector2i.ZERO
			elif event.get("event") == "playing":
				# The clip's intended display size can differ from the RGBA plane.
				_movie_display = Vector2i(int(event.get("width", 0)), int(event.get("height", 0)))
			if event.get("event") == "clip-ended": _renderer.movie_close()
			if event.get("event") == "worker-error" or event.get("outcome") == "failed":
				close()
				_renderer.movie_failed(str(event.get("code",event.get("name","decoder refused the clip"))))
				return
		elif event.get("event") == "loading":
			surface.texture = null
			picture = null
		clip_changed.emit(event)
		if not active: return
	if alloy and not rows.is_empty():
		if not skip_waiting and _renderer.movie_frame(rows.slice(FRAME_HEADER),rows.decode_u16(0),rows.decode_u16(2),_movie_display,delta):
			first_frame = true
			presented_frames += 1
		mailbox.lock()
		_rows = PackedByteArray()
		frame_received = true
		mailbox.unlock()
	elif frame != null and not frame.is_empty():
		if picture == null or Vector2i(picture.get_size()) != frame.get_size():
			picture = ImageTexture.create_from_image(frame)
			surface.texture = picture
		else: picture.update(frame)
		first_frame = true
		presented_frames += 1
	if done:
		close()
		if alloy and not complete:
			_renderer.movie_failed("Incomplete or invalid decoder stream")
			return
		finished.emit()

func close() -> void:
	if not active and task < 0: return
	active = false
	mailbox.lock()
	stopped = true
	mailbox.unlock()
	if task >= 0: WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	child_pid = -1
	if alloy:
		_rows = PackedByteArray()
		_movie_display = Vector2i.ZERO
		if is_instance_valid(_renderer): _renderer.movie_close()
	else:
		surface.texture = null
		picture = null
	pending_frame = null
	pending_events.clear()
	hide()
	set_process(false)

func _exit_tree() -> void: close()
