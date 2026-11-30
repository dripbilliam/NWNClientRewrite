extends Texture2D

# Retain one GPU resource per original TID and present the selected cell
# through a stable Texture2D. Advancing a shared clock does not replace every
# material or re-upload the cell pixels.
const Controller := preload("res://systems/native_data/native_texture_controller.gd")

var _frames: Array[Texture2D] = []
var _proxy := RID()
var _size := Vector2i.ZERO
var _selected := 0
var _cycle: Controller.CycleClock
var _frequency := 0.0
var _native_cycle_generation := 0
var _uses_native_cycle := false

static func native_cycle_version() -> int:
	if not RenderingServer.has_method(&"nwn_stock_cycle_version"):
		return 0
	return int(RenderingServer.call(&"nwn_stock_cycle_version"))

static func create(frames: Array[Texture2D]) -> Texture2D:
	if frames.is_empty() or frames[0] == null:
		return null
	var size := Vector2i(frames[0].get_width(),frames[0].get_height())
	for frame: Texture2D in frames:
		if frame == null or not frame.get_rid().is_valid() or Vector2i(frame.get_width(),frame.get_height()) != size:
			return null
	var proxy := RenderingServer.texture_proxy_create(frames[0].get_rid())
	if not proxy.is_valid():
		return null
	var view := new()
	view._frames = frames.duplicate()
	view._proxy = proxy
	view._size = size
	return view

func configure_cycle(frequency: float) -> void:
	_cycle = Controller.CycleClock.new()
	_frequency = frequency

func configure_native_cycle(frequency: float, generation: int) -> bool:
	if generation <= 0 or _uses_native_cycle or not _proxy.is_valid() or native_cycle_version() != 1:
		return false
	var frames: Array[RID] = []
	for frame: Texture2D in _frames:
		frames.append(frame.get_rid())
	if not RenderingServer.call(&"nwn_stock_cycle_register", _proxy, frames, frequency, generation):
		return false
	_native_cycle_generation = generation
	_uses_native_cycle = true
	return true

func retire_native_cycle() -> void:
	if _native_cycle_generation == 0:
		return
	RenderingServer.call(&"nwn_stock_cycle_retire", _proxy, _native_cycle_generation)
	_native_cycle_generation = 0

func set_local_animation_enabled(enabled: bool, global_enabled: bool) -> void:
	if _cycle!=null:_cycle.set_local(enabled,global_enabled)

func bind_cycle(frame: int, elapsed: float, global_enabled: bool) -> bool:
	return _cycle!=null and _cycle.bind(frame,elapsed,_frequency,_frames.size(),global_enabled) and select_frame(_cycle.selected)

func selected_frame() -> int:
	return _selected

func select_frame(index: int) -> bool:
	if index < 0 or index >= _frames.size():
		return false
	if _uses_native_cycle:
		return _native_cycle_generation > 0 and bool(RenderingServer.call(&"nwn_stock_cycle_select", _proxy, index, _native_cycle_generation))
	if index == _selected:
		return false
	RenderingServer.texture_proxy_update(_proxy,_frames[index].get_rid())
	_selected = index
	return true

func _get_width() -> int:
	return _size.x

func _get_height() -> int:
	return _size.y

func _get_rid() -> RID:
	return _proxy

func _get_image() -> Image:
	return _frames[_selected].get_image() if not _frames.is_empty() else null

func _has_alpha() -> bool:
	return not _frames.is_empty() and _frames[_selected].has_alpha()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _proxy.is_valid() and is_instance_valid(RenderingServer):
		if _native_cycle_generation > 0:
			RenderingServer.call(&"nwn_stock_cycle_retire", _proxy, _native_cycle_generation)
		RenderingServer.free_rid(_proxy)
