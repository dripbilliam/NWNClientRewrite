extends RefCounted

# glImageBasic 0x1400ee1b0 creates one independent TID per atlas cell.
# GLRender::CreateTexture 0x1400af440 copies an ImageGetSubImage rectangle
# in stored raster order, so a controller never samples across atlas cells.
const Raster := preload("res://systems/native_data/raster_upload_preparation.gd")

static func rectangle(size: Vector2i, grid: Vector2i, frame: int) -> Rect2i:
	if grid.x < 1 or grid.y < 1 or frame < 0 or frame >= grid.x*grid.y:
		return Rect2i()
	var cell := size/grid
	if cell.x < 1 or cell.y < 1:
		return Rect2i()
	return Rect2i(Vector2i(frame%grid.x,frame/grid.x)*cell,cell)

static func build(source: Dictionary, profile: Dictionary, mipmaps: bool) -> Array[Image]:
	var frames: Array[Image] = []
	if profile.get("controller",{}).get("kind") != "cycle" or not Raster.source_supported(source):
		return frames
	var grid := Vector2i(int(profile.numx),int(profile.numy))
	var dimensions := Vector2i(int(source.width),int(source.height))
	if rectangle(dimensions,grid,0).size == Vector2i.ZERO:
		return frames
	var image := Image.create_from_data(dimensions.x,dimensions.y,false,int(Raster.FORMATS[source.format]),source.mips[0].data)
	if image.is_compressed() and image.decompress()!=OK:
		return frames
	for index in grid.x*grid.y:
		var frame := image.get_region(rectangle(dimensions,grid,index))
		if mipmaps and frame.generate_mipmaps()!=OK:
			return []
		frames.append(frame)
	return frames
