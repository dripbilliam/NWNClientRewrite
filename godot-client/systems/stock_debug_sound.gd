extends VBoxContainer

const Streams := preload("res://systems/native_server_audio_streams.gd")

class StreamRow:
	var token: int
	var view: VBoxContainer
	var summary: Button
	var controls: VBoxContainer
	var looping: CheckBox
	var gain: HSlider
	var position: HSlider
	var seeking := false

var _streams: Streams
var _stream_source: Callable
var _source_generation := 0
var _rows: Dictionary
var _contents: VBoxContainer

func configure(streams: Streams) -> void:
	_streams = streams
	_build_controls()

func configure_source(stream_source: Callable) -> void:
	_stream_source = stream_source
	_build_controls()

func _build_controls() -> void:
	var title := Button.new()
	title.text = "Streams"
	title.toggle_mode = true
	title.button_pressed = true
	add_child(title)
	_contents = VBoxContainer.new()
	add_child(_contents)
	title.toggled.connect(func(expanded: bool):
		_contents.visible = expanded
		_update_processing()
	)
	visibility_changed.connect(_update_processing)
	_update_processing()

func _update_processing() -> void:
	set_process(is_visible_in_tree() and _contents.visible)
	if is_processing():
		_refresh()

func _process(_delta: float) -> void:
	_refresh()

func _refresh() -> void:
	if _stream_source.is_valid():
		var current: Streams = _stream_source.call()
		if current != _streams:
			_source_generation += 1
			for row: StreamRow in _rows.values(): _remove_row(row)
			_rows.clear()
			_streams = current
	var active := {}
	if is_instance_valid(_streams):
		for state in _streams.debug_streams():
			active[state.slot] = true
			var row: StreamRow = _rows.get(state.slot)
			if row == null or row.token != state.playback:
				if row != null:
					_remove_row(row)
				row = _make_row(state.slot, state.playback, state.length)
				_rows[state.slot] = row
			row.summary.text = "%d: %s v:%.0f%% %.1fs/%.1fs" % [
				state.slot, state.name, float(state.gain) / Streams.MAX_GAIN * 100.0,
				state.position, state.length,
			]
			row.looping.set_pressed_no_signal(state.loop)
			row.gain.editable = not state.fading
			row.gain.set_value_no_signal(state.gain)
			if not row.seeking:
				row.position.set_value_no_signal(state.position)
	for index in _rows.keys():
		if not active.has(index):
			_remove_row(_rows[index])
			_rows.erase(index)
	var ordered_slots := _rows.keys()
	ordered_slots.sort()
	for i in range(ordered_slots.size()):
		var row: StreamRow = _rows[ordered_slots[i]]
		if row.view.get_index() != i:
			_contents.move_child(row.view, i)

func _make_row(index: int, token: int, length: float) -> StreamRow:
	var row := StreamRow.new()
	var generation := _source_generation
	row.token = token
	row.view = VBoxContainer.new()
	row.view.name = "Stream%d" % index
	_contents.add_child(row.view)
	row.summary = Button.new()
	row.summary.name = "Summary"
	row.summary.toggle_mode = true
	row.summary.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.view.add_child(row.summary)
	row.controls = VBoxContainer.new()
	row.controls.hide()
	row.view.add_child(row.controls)
	row.summary.toggled.connect(func(expanded: bool): row.controls.visible = expanded)
	var commands := HBoxContainer.new()
	row.controls.add_child(commands)
	var playback := Button.new()
	playback.name = "PlayPause"
	playback.text = "Play/Pause"
	playback.pressed.connect(_send.bind(null, index, token, generation, &"pause_toggle"))
	commands.add_child(playback)
	row.looping = CheckBox.new()
	row.looping.name = "Looping"
	row.looping.text = "Looping"
	row.looping.toggled.connect(_send.bind(index, token, generation, &"loop"))
	commands.add_child(row.looping)
	var reset := Button.new()
	reset.name = "Reset"
	reset.text = "Reset"
	reset.pressed.connect(_send.bind(null, index, token, generation, &"reset"))
	commands.add_child(reset)
	row.gain = _make_slider(row.controls, "Volume", Streams.MAX_GAIN, 1.0)
	row.gain.value_changed.connect(_send.bind(index, token, generation, &"gain"))
	row.position = _make_slider(row.controls, "Position", length, 0.0)
	row.position.drag_started.connect(func(): row.seeking = true)
	row.position.drag_ended.connect(func(changed: bool):
		row.seeking = false
		if changed:
			_send(row.position.value, index, token, generation, &"seek")
	)
	row.position.value_changed.connect(func(value: float):
		if not row.seeking:
			_send(value, index, token, generation, &"seek")
	)
	return row

func _remove_row(row: StreamRow) -> void:
	_contents.remove_child(row.view)
	row.view.queue_free()

func _make_slider(parent: Control, caption: String, maximum: float, step_size: float) -> HSlider:
	var line := HBoxContainer.new()
	parent.add_child(line)
	var label := Label.new()
	label.text = caption
	line.add_child(label)
	var slider := HSlider.new()
	slider.name = caption
	slider.max_value = maximum
	slider.step = step_size
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(slider)
	return slider

func _send(value: Variant, index: int, token: int, generation: int, command: StringName) -> void:
	if not is_visible_in_tree() or not is_instance_valid(_streams) or generation != _source_generation: return
	if _stream_source.is_valid() and _stream_source.call() != _streams: return
	_streams.debug_stream_command(index, token, command, value)
