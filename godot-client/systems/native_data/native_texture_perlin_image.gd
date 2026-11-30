extends RefCounted

# PerlinTextureController builds two byte maps, each from wrapped octaves of
# progressively decreasing amplitude. Control advances one per elapsed phase.
const Scalar := preload("res://systems/native_data/tile_surface.gd")
const Pixels := preload("res://systems/native_data/native_texture_arturo_image.gd")

var local_enabled := true
var last_frame := 0
var phase := 0.0
var previous := PackedByteArray()
var next := PackedByteArray()

static func octave(size: int, amplitude: float, random: Callable) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(size*size)
	for index in result.size():
		var impulse := (int(random.call())&127)-64
		result[index]=int(Scalar.f(Scalar.f(impulse*amplitude)+127.0))&255
	return result

static func pixel(maps: Array[PackedByteArray], first: float, second: float) -> int:
	var width := 4
	var result := 0
	for samples: PackedByteArray in maps:
		var x := Scalar.f(first*width)
		var y := Scalar.f(second*width)
		var left := floori(x)
		var top := floori(y)
		var right := (left+1)%width
		var lower := ((top+1)%width)*width
		var horizontal := Scalar.f(x-left)
		var vertical := Scalar.f(y-top)
		var a := Pixels.mix(samples[top*width+left],samples[top*width+right],horizontal)
		var b := Pixels.mix(samples[lower+left],samples[lower+right],horizontal)
		result += (int(Pixels.mix(a,b,vertical))&255)-127
		width *= 2
	return (result+127)&255

static func build(size: int, random: Callable) -> PackedByteArray:
	var result := PackedByteArray()
	if size<1:return result
	var maps: Array[PackedByteArray] = []
	var cells := 4
	var amplitude := 1.0
	maps.append(octave(cells,amplitude,random))
	while cells*2<=size:
		cells*=2
		amplitude=Scalar.f(amplitude*0.5)
		maps.append(octave(cells,amplitude,random))
	result.resize(size*size)
	for row in size:
		var first := Scalar.f(float(row)/size)
		for column in size:
			result[row*size+column]=pixel(maps,first,Scalar.f(float(column)/size))
	return result

func initialize(size: int, random: Callable) -> void:
	phase=0.0
	last_frame=0
	previous=build(size,random)
	next=build(size,random)

func set_local(enabled: bool, global_enabled: bool) -> void:
	if global_enabled:local_enabled=enabled

func bind(frame: int, elapsed: float, size: int, random: Callable, global_enabled: bool = true) -> PackedByteArray:
	var result := PackedByteArray()
	if not global_enabled or not local_enabled or last_frame==frame or size<1 or previous.size()!=size*size or next.size()!=previous.size():return result
	last_frame=frame
	phase=Scalar.f(phase+Scalar.f(4.0*Scalar.f(elapsed)))
	if phase>1.0:
		previous=next
		next=build(size,random)
		while phase>=1.0:phase=Scalar.f(phase-1.0)
	result.resize(previous.size())
	for index in result.size():result[index]=int(Pixels.mix(previous[index],next[index],phase))&255
	return result
