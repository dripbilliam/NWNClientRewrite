extends RefCounted

# LifeTextureController::Init 0x1400e3630 and Control 0x1400e1520.
# Lane zero owns occupancy. The original controller also exposes the rising
# and decaying age tint in the remaining channels of the published image.
static func seed(size: Vector2i, channels: int, random: Callable) -> PackedByteArray:
	var result := PackedByteArray()
	if size.x<1 or size.y<1 or channels<1 or channels>4:return result
	result.resize(size.x*size.y*channels)
	for pixel in size.x*size.y:
		var offset := pixel*channels
		result[offset]=255 if int(random.call())%100>60 else 0
		if channels==4:result[offset+3]=255
	return result

static func next_generation(current: PackedByteArray, size: Vector2i, channels: int) -> PackedByteArray:
	var result := PackedByteArray()
	if size.x<1 or size.y<1 or channels<1 or channels>4 or current.size()!=size.x*size.y*channels:return result
	result.resize(current.size())
	for y in size.y:
		for x in size.x:
			var offset := (y*size.x+x)*channels
			var adjacent := 0
			for dy in range(-1,2):
				var row := posmod(y+dy,size.y)*size.x
				for dx in range(-1,2):
					if dx!=0 or dy!=0:adjacent+=int(current[(row+posmod(x+dx,size.x))*channels]!=0)
			var alive := current[offset]!=0
			var next: bool = adjacent==3 or (alive and adjacent==2)
			var age := int(current[offset+2]) if channels>=3 else 0
			result[offset]=255 if next else 0
			if channels>=2:result[offset+1]=mini(255,age+4) if next and channels>=3 else 0
			if channels>=3:result[offset+2]=result[offset+1] if next else 128 if alive else maxi(0,age-4)
			if channels==4:result[offset+3]=255
	return result

class Clock extends RefCounted:
	var local_enabled := true
	var last_frame := 0

	func set_local(enabled: bool, global_enabled: bool) -> void:
		if global_enabled:local_enabled=enabled

	func bind(frame: int, global_enabled: bool = true) -> bool:
		if not global_enabled or not local_enabled or last_frame>frame-5:return false
		last_frame=frame
		return true
