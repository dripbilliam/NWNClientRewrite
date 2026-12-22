extends CanvasLayer

const SAMPLE_SECONDS:=1.0
const RESPONSE_EXPIRY_MS:=4000
const UNAVAILABLE_PING:="Server ping estimate: —"

var _world_provider: Callable
var _send_message: Callable
var _timer: Timer
var _ping_label: Label
var _stream_label: Label
var _show_ping:=false
var _show_streaming:=false
var _connection:=0
var _generation:=-1
var _request_id:=0
var _ping_requested:=false
var _last_response_ms:=-1

func _ready() -> void:
	layer=99
	var root:=Control.new()
	root.mouse_filter=Control.MOUSE_FILTER_IGNORE
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var rows:=VBoxContainer.new()
	rows.mouse_filter=Control.MOUSE_FILTER_IGNORE
	root.add_child(rows)
	rows.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	rows.offset_left=-175
	rows.offset_right=175
	rows.offset_top=12
	if _send_message.is_valid():
		_ping_label=_make_label(rows)
		_ping_label.text=UNAVAILABLE_PING
	_stream_label=_make_label(rows)

	_timer=Timer.new()
	_timer.wait_time=SAMPLE_SECONDS
	_timer.ignore_time_scale=true
	add_child(_timer)
	_timer.timeout.connect(_sample)
	_refresh()

func _make_label(parent: Control) -> Label:
	var label:=Label.new()
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",14)
	label.add_theme_constant_override("outline_size",4)
	label.add_theme_color_override("font_outline_color",Color.BLACK)
	label.hide()
	parent.add_child(label)
	return label

func configure(get_world: Callable,send_message: Callable) -> void:
	_world_provider=get_world
	_send_message=send_message
	_refresh()

func set_scope(connection: int,generation: int) -> void:
	if _connection==connection and _generation==generation:return
	_stop_ping()
	_connection=connection
	_generation=generation
	if is_instance_valid(_stream_label):_stream_label.text=""
	_refresh()

func set_preferences(show_ping: bool,show_streaming: bool) -> void:
	show_ping=show_ping and _send_message.is_valid()
	if _show_ping==show_ping and _show_streaming==show_streaming:return
	if not show_ping:_stop_ping()
	_show_ping=show_ping
	_show_streaming=show_streaming
	_refresh()

func _stop_ping() -> void:
	if not _send_message.is_valid():return
	if _ping_requested and _send_message.is_valid():
		_send_message.call({"kind":"session-ping-sample","connection":_connection,"generation":_generation,"enabled":false})
	_ping_requested=false
	_last_response_ms=-1
	if is_instance_valid(_ping_label):_ping_label.text=UNAVAILABLE_PING

func _refresh() -> void:
	if not is_instance_valid(_timer):return
	if _connection<=0 or _generation<=0 or not (_show_ping or _show_streaming):
		_timer.stop()
		if _ping_label!=null:_ping_label.hide()
		_stream_label.hide()
		return
	_sample()
	_timer.start()

func _sample() -> void:
	var world: Variant=_world_provider.call() if _world_provider.is_valid() else null
	var current: bool=is_instance_valid(world) and world.generation==_generation and not world.closed and not world.retiring
	if _ping_label!=null:_ping_label.visible=current and _show_ping
	_stream_label.visible=current and _show_streaming
	if not current:
		_stop_ping()
		return
	if _show_streaming:
		var value:=streaming_status(world)
		if _stream_label.text!=value:_stream_label.text=value
	if _show_ping and _send_message.is_valid():
		if _last_response_ms>=0 and Time.get_ticks_msec()-_last_response_ms>RESPONSE_EXPIRY_MS:
			_ping_label.text=UNAVAILABLE_PING
			_last_response_ms=-1
		_request_id+=1
		_ping_requested=true
		_send_message.call({"kind":"session-ping-sample","connection":_connection,"generation":_generation,
			"requestId":_request_id,"enabled":true})

func receive_ping(message: Dictionary) -> void:
	if not _show_ping or not _ping_requested or message.get("connection")!=_connection \
			or message.get("generation")!=_generation or message.get("requestId")!=_request_id:return
	var value: Variant=message.get("rttMs")
	var valid: bool=(value is int or value is float) and is_finite(value) and value>=0.0
	var text:=("Server ping estimate: %d ms" % roundi(float(value))) if valid else UNAVAILABLE_PING
	if _ping_label.text!=text:_ping_label.text=text
	_last_response_ms=Time.get_ticks_msec()

static func streaming_status(world) -> String:
	# Only the active owners' queue sizes are read. No scene, resource, or
	# detailed world snapshots are built for the indicator.
	var queued:=0
	var running:=0
	for owner in world.asset_owners():
		if not is_instance_valid(owner) or owner.closed:continue
		queued+=owner.pending.size()
		running+=owner.running.size()
	var placement_batches: int=world.batches.size()
	var terrain_tiles:=0
	if is_instance_valid(world.terrain) and not world.terrain.done:
		terrain_tiles=maxi(0,world.terrain.definition.get("tiles",[]).size()-world.terrain.instances.size())
	if queued==0 and running==0 and placement_batches==0 and terrain_tiles==0:return "Asset streaming: idle"
	var status:="Asset streaming: %d queued · %d active" % [queued,running]
	if placement_batches>0:status+=" · %d placement batches" % placement_batches
	if terrain_tiles>0:status+=" · %d tiles pending" % terrain_tiles
	return status
