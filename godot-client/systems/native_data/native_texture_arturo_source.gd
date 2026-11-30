extends RefCounted

const LAYOUT_REVISION := "stock-arturo-source-layout-1"

## Preserve the source bytes observed by the stock Arturo Init before the
## Basic texture releases its first image. The height scratch is separate.
static func layout(profile: Dictionary, raster: Dictionary, tga_header: PackedByteArray) -> Dictionary:
	var controller: Dictionary = profile.get("controller", {})
	if controller.get("kind") != "arturo" or int(controller.get("distort", 0)) == 0:
		return {}
	if bool(profile.get("cube", false)) or int(profile.get("filerange", 0)) != 0:
		return {}
	if tga_header.size() < 18 or tga_header[1] != 0 or raster.get("format") != "rgba8":
		return {}
	var kind := int(tga_header[2])
	var bits := int(tga_header[16])
	if not ((kind in [2, 10] and bits in [24, 32]) or (kind == 3 and bits == 8)):
		return {}
	var size := Vector2i(tga_header.decode_u16(12), tga_header.decode_u16(14))
	if size.x <= 0 or size.y <= 0 or base_pixels(raster, size).is_empty():
		return {}
	return {"size":size, "channels":bits >> 3}

static func source_pixels(raster: Dictionary, source_layout: Dictionary) -> PackedByteArray:
	var size: Vector2i = source_layout.get("size", Vector2i.ZERO)
	var channels := int(source_layout.get("channels", 0))
	if channels not in [1, 3, 4]:
		return PackedByteArray()
	var rgba := base_pixels(raster, size)
	if rgba.is_empty() or channels == 4:
		return rgba
	var count := size.x * size.y
	var pixels := PackedByteArray()
	pixels.resize(count * channels)
	for index in count:
		for channel in channels:
			pixels[index * channels + channel] = rgba[index * 4 + channel]
	return pixels

static func base_pixels(raster: Dictionary, size: Vector2i) -> PackedByteArray:
	var mips: Array = raster.get("mips", [])
	if raster.get("format") != "rgba8" or size != Vector2i(int(raster.get("width", 0)), int(raster.get("height", 0))) or mips.is_empty():
		return PackedByteArray()
	var rgba: PackedByteArray = mips[0].get("data", PackedByteArray())
	return rgba if rgba.size() == size.x * size.y * 4 else PackedByteArray()
