extends RefCounted

# The installed native scheduler is shared across textures. Height history,
# interpolation and the captured source image belong to one controller.
const Controller := preload("res://systems/native_data/native_texture_controller.gd")
const ImageKernel := preload("res://systems/native_data/native_texture_arturo_image.gd")

var clock := Controller.ArturoClock.new()
var grid := Vector2i.ZERO
var size := Vector2i.ZERO
var channels := 0
var current := PackedFloat32Array()
var previous := PackedFloat32Array()
var heights := PackedByteArray()
var original := PackedByteArray()
var offsets: Array[Vector2i] = []
var scales := PackedFloat32Array()
var translations := PackedFloat32Array()
var distortion := false
var speed := 1.0

func configure(profile: Dictionary, dimensions: Vector2i, bytes_per_pixel: int, source: PackedByteArray, initial_height: PackedByteArray, random: Callable) -> bool:
	if profile.get("kind")!="arturo" or dimensions.x<1 or dimensions.y<1 or bytes_per_pixel<1 or bytes_per_pixel>4 or initial_height.size()!=dimensions.x*dimensions.y:
		return false
	var grid_size := Vector2i(profile.arturowidth,profile.arturoheight)
	var distort := int(profile.distort)!=0
	if grid_size.x<1 or grid_size.y<1 or distort and source.size()!=initial_height.size()*bytes_per_pixel:return false
	size=dimensions
	grid=grid_size
	channels=bytes_per_pixel
	clock=Controller.ArturoClock.new()
	current=ImageKernel.seed_field(grid.x,grid.y)
	previous.resize(current.size())
	previous.fill(0.0)
	heights=PackedByteArray(initial_height)
	original=source
	distortion=distort
	scales=profile.channelscale
	translations=profile.channeltranslate
	speed=profile.speed
	offsets=ImageKernel.distortion_offsets(profile.distortionamplitude,int(profile.distortangle)!=0) if distortion else []
	build_next(random)
	build_next(random)
	return true

func build_next(random: Callable) -> void:
	var next := ImageKernel.build_next(current,previous,grid.x,grid.y,random)
	previous=current
	current=next

func bind(scheduler: Controller.ArturoScheduler, frame: int, elapsed: float, random: Callable, global_enabled: bool = true, bind_zero: bool = false) -> PackedByteArray:
	if current.is_empty():return PackedByteArray()
	var phase := scheduler.bind(clock,frame,elapsed,global_enabled,bind_zero)
	if phase==0:
		clock.interpolation=Controller.f(clock.interpolation+Controller.f(Controller.f(Controller.f(elapsed)*speed)*1.5))
		if clock.interpolation>1.0:
			build_next(random)
			while clock.interpolation>1.0:clock.interpolation=Controller.f(clock.interpolation-1.0)
	if distortion and phase in [0,1]:
		heights=ImageKernel.render_band(current,previous,grid,size,clock.interpolation,phase,heights)
	elif phase==2:
		return ImageKernel.distort(original,heights,size,channels,offsets) if distortion else ImageKernel.height_to_channels(heights,channels,scales,translations)
	return PackedByteArray()
