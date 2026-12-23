extends RefCounted
# Font names and native caption bytes are inputs for CX.
const Rich=preload("res://systems/native_data/rich_text.gd")
static func font_name(large: bool)->String:return "ttf fnt_default_hr 16" if large else "ttf fnt_default 14"
static func encoded(value: Variant)->Dictionary:
	var bytes:=PackedByteArray()
	if value is PackedByteArray:bytes=value.duplicate()
	elif value is String:
		for at in value.length():
			var byte:=Rich.byte_value(value.unicode_at(at))
			if byte<0:return {"ready":false,"reason":"Current popup caption has no native byte encoding."}
			if byte==0:break
			bytes.append(byte)
	else:return {"ready":false,"reason":"Current raw popup caption is unavailable."}
	var zero:=bytes.find(0)
	if zero>=0:bytes=bytes.slice(0,zero)
	if bytes.size()>2147483647:return {"ready":false,"reason":"Current popup caption exceeds the certified native length domain."}
	return {"ready":true,"bytes":bytes}
