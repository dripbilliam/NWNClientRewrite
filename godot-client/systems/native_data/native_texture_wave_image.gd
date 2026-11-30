extends RefCounted

# WaveTextureController 0x1400e3a80 / 0x1400e2720 stores two height images.
const Scalar := preload("res://systems/native_data/tile_surface.gd")

var size := Vector2i.ZERO
var current := PackedFloat32Array()
var previous := PackedFloat32Array()
var local_enabled := true
var last_frame := 0

func initialize(dimensions: Vector2i, random: Callable) -> void:
	size=dimensions
	last_frame=0
	if size.x<1 or size.y<1:
		current.clear()
		previous.clear()
		return
	current.resize(size.x*size.y)
	previous.resize(size.x*size.y)
	previous.fill(127.0)
	for index in current.size():current[index]=int(random.call())&255

func set_local(enabled: bool, global_enabled: bool) -> void:
	if global_enabled:local_enabled=enabled

func bind(frame: int, elapsed: float, random: Callable, global_enabled: bool = true) -> PackedByteArray:
	var result := PackedByteArray()
	if not global_enabled or not local_enabled or last_frame==frame or current.is_empty():return result
	last_frame=frame
	var dt := minf(Scalar.f(elapsed),Scalar.f(0.04))
	var coefficient := Scalar.f(dt*dt)
	var centre := Scalar.f(2.0-Scalar.f(4.0*coefficient))
	for y in size.y:
		# The original starts its Y row at width-1 and its X column at
		# height. Keep both wrap bases even on a rectangular texture.
		var top := ((size.x-1+y)%size.y)*size.x
		var middle := ((size.x+y)%size.y)*size.x
		var bottom := ((size.x+1+y)%size.y)*size.x
		for x in size.x:
			var left := (size.y+x-1)%size.x
			var column := (size.y+x)%size.x
			var right := (size.y+x+1)%size.x
			var sum := Scalar.f(current[top+column]*coefficient)
			sum=Scalar.f(sum+Scalar.f(current[middle+left]*coefficient))
			sum=Scalar.f(sum+Scalar.f(current[middle+column]*centre))
			sum=Scalar.f(sum+Scalar.f(current[middle+right]*coefficient))
			sum=Scalar.f(sum+Scalar.f(current[bottom+column]*coefficient))
			var index := y*size.x+x
			previous[index]=Scalar.f(sum-previous[index])
	var next := previous
	previous=current
	current=next
	var impulse_y := int(random.call())%size.y
	var impulse_x := int(random.call())%size.x
	var impulse_at := impulse_y*size.x+impulse_x
	previous[impulse_at]=Scalar.f(previous[impulse_at]+float(int(random.call())&31))
	result.resize(current.size())
	for index in current.size():
		current[index]=clampf(current[index],40.0,215.0)
		result[index]=int(current[index])
	return result
