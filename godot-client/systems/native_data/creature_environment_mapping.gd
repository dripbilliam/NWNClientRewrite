extends RefCounted

const Cache := preload("res://systems/native_data/prepared_cache.gd")
const RasterUpload := preload("res://systems/native_data/raster_upload_preparation.gd")

# The stock low-end image treatment uses a neutral 0.7 RGB when creature
# environment mapping is disabled. Its byte results depend on single-precision
# intermediate rounding, especially around integer truncation boundaries.
const DEFAULT := true
const REVISION := "stock-low-end-environment-rgb-1"

# The installed resource-backed raster callback reports the original TGA
# storage depth, even though our upload decoder normalizes the pixels to RGBA.
static func source_has_four_byte_pixels(bytes: PackedByteArray,type: int) -> bool:
	return type==3 and bytes.size()>=18 and bytes[2] in [2,10] and bytes[16]==32

static func txi_marks_basic(bytes: PackedByteArray) -> bool:
	var marked := false
	for row in bytes.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var fields := row.strip_edges().replace("\t"," ").split(" ",false,1)
		if not fields.is_empty() and fields[0].to_lower()=="envmaptexture":
			marked = fields.size()==2 and not fields[1].strip_edges().is_empty()
	return marked

static func name_basic(raster: Dictionary,name: String) -> Dictionary:
	if not raster.get("stock_environment_four_bytes",false) or raster.value.format!="rgba8": return raster
	var named := raster.duplicate()
	named.stock_environment_name = name.to_lower()
	# A stock Basic belongs to a logical named resource. Two names that return
	# identical bytes can have independent environment-map marks.
	named.sha256 = Cache.key(str(raster.sha256),REVISION+":"+named.stock_environment_name)
	return named

static func image_for_setting(source: Dictionary,enabled: bool) -> Image:
	var data := source
	if not enabled:
		data = source.duplicate()
		data.mips = []
		for original in source.mips:
			var layered: Dictionary = original.duplicate()
			layered.data = fill_alpha(original.data,int(original.width),int(original.height),4)
			data.mips.append(layered)
	return RasterUpload.cpu_image(data).get("image")

static var _lookup := PackedByteArray()
static var _lookup_lock := Mutex.new()

static func _single(value: float) -> float:
	return Vector2(value,0.0).x

static func _lookup_table() -> PackedByteArray:
	_lookup_lock.lock()
	if _lookup.is_empty():
		var values := PackedByteArray()
		values.resize(256*256)
		var gray := _single(0.7)
		for alpha in 256:
			var coverage := _single(float(alpha)/255.0)
			var background := _single(gray*_single(1.0-coverage))
			for channel in 256:
				var foreground := _single(_single(float(channel)/255.0)*coverage)
				var mixed := _single(foreground+background)
				values[alpha*256+channel] = int(_single(mixed*255.0))
		_lookup = values
	var result := _lookup
	_lookup_lock.unlock()
	return result

static func fill_alpha(pixels: PackedByteArray,width: int,height: int,pixel_bytes: int) -> PackedByteArray:
	if pixel_bytes!=4 or width<=0 or height<=0 or width>pixels.size()/4/height: return pixels
	var bytes := width*height*4
	var result := PackedByteArray()
	var lookup := PackedByteArray()
	for offset in range(0,bytes,4):
		var alpha := pixels[offset+3]
		if alpha==255: continue
		if result.is_empty():
			result = pixels.duplicate()
			lookup = _lookup_table()
		var row := alpha*256
		for channel in 3: result[offset+channel] = lookup[row+pixels[offset+channel]]
		result[offset+3] = 255
	return pixels if result.is_empty() else result
