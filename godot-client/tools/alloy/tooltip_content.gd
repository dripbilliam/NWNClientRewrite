extends RefCounted

const Caption=preload("res://systems/native_data/popup_caption_state.gd")
const Nameplate=preload("res://systems/native_data/nameplate_state.gd")

# Keep the byte stream of each original item caption, including colour tags.
# Plain controls and the game's comparison headers have only a text source.
var primary:=PackedByteArray()
var secondary:=PackedByteArray()
var failure:=""

static func admit(info: Dictionary) -> Dictionary:
	var content:=new()
	var control: Control=info.control
	var model: String
	var label: String
	if info.get("alloy_party",false):
		model=info.model
		label=info.label
		content.primary=content._bytes(label)
	elif info.has("text"):
		model="plain"
		label=info.text
		if control.tooltip_auto_translate_mode!=Node.AUTO_TRANSLATE_MODE_DISABLED:
			label=control.tr(label)
		content.primary=content._bytes(label)
	else:
		label=info.rich.text
		if info.has("comparison"):
			model="comparison"
			info.controller.comparison_content(info,content._line)
		elif info.rich.has("nativeRawBytes"):
			model="item"
			content.primary=info.rich.nativeRawBytes
		else:
			model="label"
			content.primary=content._bytes(control.tooltip_text)
	if not content.failure.is_empty(): return {"error":content.failure}
	if content.primary.is_empty():
		if label.is_empty(): return {}
		return {"error":"No native tooltip caption for "+model}
	return {"model":model,"label":label,"primary":content.primary,"secondary":content.secondary,
		"point":info.point,"below":bool(info.get("below",false)),"source_id":info.owner}

func _bytes(text: String) -> PackedByteArray:
	var stream:=Caption.encoded(text)
	if stream.ready: return stream.bytes
	failure="Tooltip encoding failed. "+str(stream.reason)
	return PackedByteArray()

func _line(column: int, value: Variant, color: Color=Color(0.90,0.88,0.78)) -> void:
	var bytes:=primary if column==0 else secondary
	bytes.append_array(_bytes(Nameplate.color_open(color)))
	if value is Dictionary and value.has("nativeRawBytes"):
		bytes.append_array(value.nativeRawBytes)
	else:
		bytes.append_array(_bytes(value.text if value is Dictionary else value))
	bytes.append_array(_bytes("</c>"))
