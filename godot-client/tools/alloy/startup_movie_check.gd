extends RefCounted
## Exercise the installed startup queue through the ordinary window input path.
const CLIPS := ["beamdog", "biowarelogo", "wotclogo", "nwnintro"]
var data := {"clips": [], "sizes": 0, "drawn": 0, "retired": 0, "legacyIdle": false, "released": false}
var failure := ""
var _client
var _renderer
var _movie
var _clip := {}
var _sizes: Array[Vector2i] = []
var _frames := 0
var _skipping := false
var _worker := -1
var _hides := -1

func run(session, ui) -> void:
	_client = session
	_renderer = session._alloy_renderer
	session.report.startup_movie = data
	var limit := Time.get_ticks_msec() + 50000
	while not session.closing and Time.get_ticks_msec() < limit:
		poll(ui)
		if not failure.is_empty() or menu_ready(ui): return
		await session.process_frame
	if not session.closing: failure = "Installed CX movie playback did not reach pre_main"

func _legacy_idle() -> bool:
	return not _movie is CanvasItem and not "surface" in _movie and not "picture" in _movie \
		and _movie.get_child_count() == 0

func _enabled() -> bool:
	return _client.render_settings.movies_enabled and _client.render_settings.intro_movie_enabled

func _changed(event: Dictionary) -> void:
	if not failure.is_empty(): return
	var index: int = data.clips.size()
	if index >= CLIPS.size() or event.get("name") != CLIPS[index] or not _movie.active:
		failure = "Unexpected startup movie event or clip order"
		return
	match event.get("event"):
		"loading":
			if not _clip.is_empty() or _movie.presented_frames != _frames:
				failure = "Movie advanced outside the current clip"
				return
			_clip = {"name": CLIPS[index], "drawn": 0}
			_skipping = false
		"playing":
			if _clip.is_empty() or _clip.has("width") or event.get("width", 0) <= 0 or event.get("height", 0) <= 0:
				failure = "Missing or duplicate installed movie metadata"
				return
			_clip.width = int(event.width)
			_clip.height = int(event.height)
			if _movie._movie_display != Vector2i(_clip.width, _clip.height):
				failure = "Missing movie display metadata for " + CLIPS[index]
		"clip-ended":
			if _movie._movie_display != Vector2i.ZERO:
				failure = "Display metadata survived withdrawal of " + CLIPS[index]
				return
			var expected := "ended" if index == 0 else "skipped"
			if event.get("outcome") != expected or _skipping != (index != 0) or _clip.get("drawn", 0) < 2:
				failure = "Missing CX draws or unexpected completion for " + CLIPS[index]
				return
			if event.get("rowWidth") != _clip.rows.x or event.get("rowHeight") != _clip.rows.y:
				failure = "CX never received the actual decoded plane for " + CLIPS[index]
				return
			_clip.rowWidth = _clip.rows.x
			_clip.rowHeight = _clip.rows.y
			_clip.erase("rows")
			var state: Dictionary = _renderer.stats()
			var movie: Variant = state.get("movie")
			if not _continuous(state) or _renderer._movie_image_size != Vector2i.ZERO \
					or _renderer._panel_image_size != _client.root.size or _renderer._main_size != Vector2i.ZERO \
					or _renderer.local_input_ready() or not movie is Dictionary or movie.active or movie.onscreen \
					or not movie.armed or movie.pending or movie.staged or movie.retired != index + 1 or movie.width != 0 or movie.height != 0:
				failure = "Lost the movie image or retained active CX rows at " + CLIPS[index]
				return
			_clip.continuous = true
			if movie.drawn < data.drawn + _clip.drawn:
				failure = "Lost CX movie draws at clip retirement"
				return
			_clip.drawn = int(movie.drawn) - int(data.drawn)
			_clip.frames = _movie.presented_frames - _frames
			_clip.outcome = expected
			_clip.maxPcm = event.get("maxPcm")
			data.clips.append(_clip)
			data.drawn = int(movie.drawn)
			_frames = _movie.presented_frames
			_clip = {}
		_:
			failure = "Unexpected movie worker status"

func _skip(index: int) -> void:
	_skipping = true
	if index == 2:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_MIDDLE
		click.position = _client.root.get_visible_rect().get_center()
		click.global_position = click.position
		click.pressed = true
		_client.root.push_input(click, true)
		click.pressed = false
		_client.root.push_input(click, true)
	else:
		var key := InputEventKey.new()
		key.keycode = KEY_ESCAPE if index == 1 else KEY_A
		key.physical_keycode = key.keycode
		key.unicode = 0 if index == 1 else 97
		key.echo = index == 1
		key.pressed = true
		_client.root.push_input(key, true)
		key.pressed = false
		key.echo = false
		_client.root.push_input(key, true)
	if not _movie.skip_waiting: failure = "Startup movie did not consume the window skip"

func _continuous(state: Dictionary) -> bool:
	return _hides >= 0 and state.surfaceHides == _hides and state.surfaceVisible \
			and state.surfaceAligned and _client.root.transparent_bg

func poll(ui) -> void:
	if not failure.is_empty() or data.released or not is_instance_valid(ui): return
	if not ui.failure.is_empty():
		failure = ui.failure
		return
	if _movie == null:
		if not is_instance_valid(ui.startup_movies):
			failure = "Missing installed startup movie sources or decoder"
			return
		_movie = ui.startup_movies
		_worker = _movie.child_pid
		_movie.clip_changed.connect(_changed)
	if not is_instance_valid(_movie) or ui.startup_movies != _movie or not _legacy_idle() or not _enabled():
		failure = "Unexpected movie owner, legacy picture or playback preference"
		return
	if not _movie.active or not _clip.has("width") or _movie.presented_frames <= _frames: return
	var state: Dictionary = _renderer.stats()
	var movie: Variant = state.get("movie")
	var index: int = data.clips.size()
	if _hides < 0: _hides = int(state.surfaceHides)
	if not _continuous(state) or _renderer._movie_image_size != _client.root.size:
		failure = "CX movie presentation interrupted at " + CLIPS[index]
		return
	if not movie is Dictionary or not movie.armed or movie.pending or not movie.active or not movie.onscreen or not movie.staged \
			or not _movie.first_frame or movie.retired != index or movie.width <= 0 or movie.height <= 0 \
			or not state.surfaceAligned or state.inModule or state.mainGate or state.get("startupSplash") != null:
		failure = "CX movie %s metadata %dx%d, rows %s, aligned %s, menu %s, module %s, splash %s" % [
			CLIPS[index], _clip.width, _clip.height, str(movie), state.surfaceAligned, state.mainGate, state.inModule, state.get("startupSplash") != null]
		return
	var draws := int(movie.drawn) - int(data.drawn)
	if draws < _clip.drawn or draws < _movie.presented_frames - _frames:
		failure = "Startup movie frame acknowledged without a CX draw"
		return
	_clip.drawn = draws
	# HTML video metadata includes the pixel aspect ratio. Compare CX to
	# the decoder's rows, including anamorphic media, at clip retirement.
	var size := Vector2i(movie.width, movie.height)
	if _clip.has("rows") and _clip.rows != size:
		failure = "Changed row size within " + CLIPS[index]
		return
	_clip.rows = size
	if not _sizes.has(size): _sizes.append(size)
	if index > 0 and not _skipping and draws >= 2 and _movie.presented_frames - _frames >= (24 if index == 3 else 2):
		_skip(index)

func menu_ready(ui) -> bool:
	if not failure.is_empty(): return false
	if data.released: return true
	if _worker > 0 and OS.is_process_running(_worker): return false
	var state: Dictionary = _renderer.stats()
	if not state.get("preMain") is Dictionary or state.preMain.issued <= 0: return false
	var movie: Variant = state.get("movie")
	if not _continuous(state) or _renderer._movie_image_size != Vector2i.ZERO:
		failure = "Startup movie to main menu handoff lost the window"
		return false
	if _worker <= 0 or not is_instance_valid(_movie) or ui.startup_movies != _movie or not _legacy_idle() or not _enabled() \
			or _movie._movie_display != Vector2i.ZERO or _movie.active or _movie.is_processing() or _movie.task >= 0 or _movie.presented_frames != _frames \
			or not _clip.is_empty() or data.clips.size() != CLIPS.size() or _sizes.size() < 2 or not state.mainGate \
			or not movie is Dictionary or not movie.armed or movie.pending or movie.active or movie.onscreen or movie.staged or movie.width != 0 or movie.height != 0 \
			or movie.retired != CLIPS.size() or movie.drawn != data.drawn:
		failure = "CX did not release the complete installed movie queue before menu admission"
		return false
	data.sizes = _sizes.size()
	data.retired = int(movie.retired)
	data.menuIssued = state.preMain.issued
	data.workerGone = true
	data.legacyIdle = true
	data.released = true
	return true
