extends CanvasLayer

const WindowSettings=preload("res://systems/native_window_settings.gd")
const HORIZONS: Array[float]=[1.0,6.0,12.0,48.0]
const FORMATS: Array[String]=["%.0f  (1s)","%.0f  (6s)","%.0f (12s)","%.0f (48s)"]
const VSYNC_LABELS:=["off","on","adaptive"]
const FONT_RESOURCE:="fnt_console"
const CONSOLE_CELL_WIDTH:=10.0
const CONSOLE_LINE_HEIGHT:=14.0
const CONSOLE_LINE_SPACING:=-2 # Original 16-pixel fnt_console advances 14 units per row.
const CONSOLE_RIGHT_MARGIN_CELLS:=14
const OVERLAY_WIDTH:=220.0
const MINIMUM_DRAW_SIZE:=Vector2i(300,100)

var enabled:=false
var label: Label
var _window: WindowSettings
var _loading: Callable
var _fonts: Node
var _last_ms: int
var _last_enabled: Variant
var _batch_frames:=0
var _averages:=PackedFloat64Array([0.0,0.0,0.0,0.0])
var _estimates:=PackedFloat32Array([0.0,0.0,0.0,0.0])
var _accumulated:=PackedInt64Array([0,0,0,0])
var _sample_seconds:=PackedInt64Array([0,0,0,0])
var _cap:=-1
var _vsync:=-2
var _drawable:=false
var _right_edge:=0.0
var _overflow: Control
var _overflow_rows: PackedStringArray
var _overflow_positions: PackedVector2Array
var _use_overflow:=false

func _ready() -> void:
	layer=100
	label=Label.new()
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	label.add_theme_constant_override("line_spacing",CONSOLE_LINE_SPACING)
	label.add_theme_font_size_override("font_size",14)
	label.add_theme_color_override("font_color",Color.YELLOW)
	add_child(label)
	label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_refresh_placement()
	label.theme_changed.connect(_refresh_overflow)
	label.hide()
	_last_ms=Time.get_ticks_msec()
	_sample_seconds.fill(int(Time.get_unix_time_from_system()))

func configure(window: WindowSettings, loading: Callable) -> void:
	if is_instance_valid(_window) and _window.changed.is_connected(_refresh_placement):
		_window.changed.disconnect(_refresh_placement)
	_window=window
	_loading=loading
	if is_instance_valid(_window): _window.changed.connect(_refresh_placement)
	_refresh_placement()

func _refresh_placement() -> void:
	var physical_size:=get_window().size
	var scale:=_window.applied_scale if is_instance_valid(_window) else 1.0
	var cell_width:=WindowSettings.Policy.f(CONSOLE_CELL_WIDTH*scale)
	var columns:=int(WindowSettings.Policy.f(float(physical_size.x)/cell_width))
	_right_edge=float(columns-CONSOLE_RIGHT_MARGIN_CELLS)*CONSOLE_CELL_WIDTH
	# The original overlay is right aligned to a console column, before any
	# leftover pixels at the end of the screen.
	var right_offset:=_right_edge-label.get_viewport_rect().size.x
	label.offset_left=right_offset-OVERLAY_WIDTH
	label.offset_right=right_offset
	_drawable=physical_size.x>=MINIMUM_DRAW_SIZE.x and physical_size.y>=MINIMUM_DRAW_SIZE.y
	if _drawable:
		_refresh_overflow()
	else:
		_set_visible(false)

func _refresh_overflow() -> void:
	if not enabled or not _drawable: return
	_use_overflow=label.get_minimum_size().x>_right_edge
	if not _use_overflow:
		if is_instance_valid(_overflow): _overflow.hide()
		return
	if _overflow==null:
		_overflow=Control.new()
		_overflow.mouse_filter=Control.MOUSE_FILTER_IGNORE
		_overflow.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
		_overflow.draw.connect(_draw_overflow)
		_overflow.hide()
		add_child(_overflow)
	var font:=label.get_theme_font("font")
	var font_size:=label.get_theme_font_size("font_size")
	var ascent:=font.get_ascent(font_size)
	_overflow_rows=label.text.split("\n")
	_overflow_positions.resize(_overflow_rows.size())
	for index in _overflow_rows.size():
		var width:=font.get_string_size(_overflow_rows[index],HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
		_overflow_positions[index]=Vector2(maxf(_right_edge-width,0),ascent+CONSOLE_LINE_HEIGHT*index)
	_overflow.queue_redraw()

func _draw_overflow() -> void:
	var font:=label.get_theme_font("font")
	var font_size:=label.get_theme_font_size("font_size")
	for index in _overflow_rows.size():
		_overflow.draw_string(font,_overflow_positions[index],_overflow_rows[index],
			HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,Color.YELLOW)

func _set_visible(value: bool) -> void:
	label.visible=value and not _use_overflow
	if is_instance_valid(_overflow): _overflow.visible=value and _use_overflow

func bind_fonts(fonts: Node) -> void:
	_fonts=fonts
	if enabled: _fonts.bind(label,FONT_RESOURCE)

func set_enabled(value: bool) -> void:
	if value==enabled: return
	enabled=value
	if enabled and is_instance_valid(_fonts): _fonts.bind(label,FONT_RESOURCE)
	if enabled:
		_refresh_overflow()
	else:
		_set_visible(false)

func _process(_delta: float) -> void:
	var loading: bool=enabled and _loading.is_valid() and _loading.call()
	var now:=Time.get_ticks_msec()
	var sample_due:=now-_last_ms>1000
	var seconds:=int(Time.get_unix_time_from_system()) if sample_due else 0
	var changed:=advance(now,seconds,loading)
	if not enabled: return
	if loading or not _drawable:
		_set_visible(false)
		return
	var cap:=Engine.max_fps
	var vsync:=_window.effective_vsync() if is_instance_valid(_window) else -1
	if changed or _cap!=cap or _vsync!=vsync:
		_cap=cap
		_vsync=vsync
		label.text=display_text(cap,vsync)
		_refresh_overflow()
	_set_visible(true)

func advance(now_ms: int, seconds: int, loading: bool) -> bool:
	# The normal render/update tail counts frames and closes the batch only
	# after strictly more than one second. The alternate loadscreen draw
	# bypasses this presentation. Inactive statistics retain no batch backlog.
	_batch_frames+=1
	if now_ms-_last_ms<=1000: return false
	if _last_enabled==null: _last_enabled=enabled
	if enabled!=_last_enabled:
		_averages.fill(float(_batch_frames))
		_accumulated.fill(0)
		_sample_seconds.fill(seconds)
		_last_enabled=enabled
	if enabled and not loading:
		for index in HORIZONS.size():
			var elapsed:=seconds-_sample_seconds[index]
			if elapsed>=60:
				_averages[index]=float(_batch_frames)
			elif elapsed>0:
				var weight:=float(elapsed)/HORIZONS[index]
				_averages[index]=(1.0-weight)*_averages[index]+weight*float(_accumulated[index]+_batch_frames)
			_estimates[index]=maxf(0.0,_averages[index])
			if elapsed<=0:
				_accumulated[index]+=_batch_frames
				continue
			_accumulated[index]=0
			_sample_seconds[index]=seconds
	_last_ms=now_ms
	_batch_frames=0
	return true

func display_text(cap: int, vsync: int) -> String:
	var lines:=PackedStringArray()
	for index in FORMATS.size():
		lines.append(FORMATS[index] % _estimates[index])
	lines.append("%d (lim)" % cap)
	lines.append("VSync: "+VSYNC_LABELS[vsync if vsync in [0,1,2] else 0])
	return "\n".join(lines)

