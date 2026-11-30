extends RefCounted
# Original GUI_CG_COLOR_TMP is a one-layer PLT. Its single WORD selector
# contains the distinct palette-file type in the high BYTE and row in the low
# BYTE; these are not the ten world-material palette row numbers.
const Palette=preload("res://systems/native_data/palette_texture.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const NAMES={0:"pal_skin01",1:"pal_hair01",6:"pal_tattoo01"}
const OUTPUT_REVISION := "gui-packed-palette-v2"
static func reject(reason:String)->Dictionary:return {"ready":false,"error":reason,"reason":reason}
static func whole(value:Variant,maximum:int)->bool:
	return (value is int or value is float) and is_finite(float(value)) and int(value)==value and value>=0 and value<=maximum
static func sha(value:Variant)->bool:
	if not value is String or value.length()!=64:return false
	for character in value:
		if character not in "0123456789abcdef":return false
	return true
static func palette_data(value:Variant)->bool:
	return value is Dictionary and value.get("format")=="rgba8" and value.get("width")==256 and whole(value.get("height"),65535) and int(value.height)>0 and value.get("mips") is Array and not value.mips.is_empty() and value.mips[0] is Dictionary and value.mips[0].get("data") is PackedByteArray and value.mips[0].data.size()==256*int(value.height)*4
static func rows(metadata:Dictionary,source_hashes:Dictionary)->Dictionary:
	var output:Dictionary={};var sources:Dictionary={}
	for kind in NAMES:
		var name:String=NAMES[kind];var data:Variant=metadata.get(name)
		if not palette_data(data) or not sha(source_hashes.get(name)):return reject("The active GUI palette pixels/source are unavailable: "+name)
		for row in mini(256,int(data.height)):
			var selector:int=(int(kind)<<8)|row
			# AurSetPalette flips the decoded raster before storing the common
			# master palette. The detached row must use that same coordinate.
			var source_row := int(data.height) - 1 - row
			output[selector]=data.mips[0].data.slice(source_row*Palette.ROW_BYTES,(source_row+1)*Palette.ROW_BYTES)
			sources[selector]=source_hashes[name]
	return {"ready":true,"rows":output,"sources":sources}
static func selection(descriptor:Dictionary)->Dictionary:
	if str(descriptor.get("resource","")).to_lower()!="gui_cg_color_tmp":return reject("Unsupported original GUI palette template.")
	var colors:Variant=descriptor.get("palette")
	if not colors is Array or colors.size()!=1 or not whole(colors[0],65535):return reject("The original GUI palette requires one packed WORD selector.")
	var selector:=int(colors[0]);var kind:int=selector>>8
	if not NAMES.has(kind):return reject("The original GUI palette type is unavailable.")
	return {"ready":true,"resource":"gui_cg_color_tmp","selector":selector,"name":NAMES[kind],"row":selector&255}
static func _palette_bank(reader,decoder,raw:PackedByteArray)->Dictionary:
	var store=reader.preparation_cache() if reader.has_method("preparation_cache") else null
	return decoder.palette_data(raw,store)

static func _detached_source_bank(reader,decoder,selected:Dictionary,source_hash:String)->Dictionary:
	var original_failure:String=reader.failure
	var raw := PackedByteArray()
	if reader.has_resource(selected.name,3):
		raw=reader.get_resource(selected.name,3)
	var resolved:bool=reader.failure.is_empty() and not raw.is_empty() and Cache.digest(raw)==source_hash
	reader.failure=original_failure
	if not resolved:return {}
	var parsed := _palette_bank(reader,decoder,raw)
	return parsed.value if str(parsed.error).is_empty() else {}

static func _palette_row(bank:Dictionary,row:int)->PackedByteArray:
	return bank.mips[0].data.slice(row*Palette.ROW_BYTES,(row+1)*Palette.ROW_BYTES)

static func prepare(reader,descriptor:Dictionary,cache_path:String="",generate_with_shaders:bool=false)->Dictionary:
	var selected:=selection(descriptor)
	if not selected.ready:return selected
	var bytes:PackedByteArray=reader.get_resource(selected.resource,6)
	if not reader.failure.is_empty():return reject(reader.failure)
	var decoder:=Palette.new();var header:=decoder.header(bytes)
	if header.is_empty():return reject(decoder.failure)
	if int(header.layer_mask)!=1:return reject("The original GUI swatch template must use only PLT layer zero.")
	var row:PackedByteArray;var source_hash:String=""
	var bank:Dictionary={}
	if descriptor.has("palette_row"):
		if not descriptor.palette_row is PackedByteArray or descriptor.palette_row.size()!=1024 or not sha(descriptor.get("palette_source")):return reject("The active GUI palette row/source is unavailable.")
		row=descriptor.palette_row;source_hash=descriptor.palette_source
		if generate_with_shaders:
			bank=_detached_source_bank(reader,decoder,selected,source_hash)
	else:
		var raw:PackedByteArray=reader.get_resource(selected.name,3)
		if not reader.failure.is_empty():return reject(reader.failure)
		source_hash=Cache.digest(raw)
		var parsed := _palette_bank(reader,decoder,raw)
		if not str(parsed.error).is_empty():return reject(parsed.error)
		bank=parsed.value
		if not palette_data(bank) or int(selected.row)>=int(bank.height):return reject("The original GUI palette row is outside the available palette.")
		# ImageDecode 0x140071360 and the shader both use the packed selector
		# against this flipped master row. The CPU path samples exact texels.
		row=_palette_row(bank,int(selected.row))
	var source_sha:=Cache.digest(bytes)
	var identity:=Cache.digest(var_to_bytes([OUTPUT_REVISION,source_sha,int(selected.selector),source_hash,Cache.digest(row)]))
	var can_generate := generate_with_shaders and palette_data(bank) and int(bank.height)<=Palette.SHADER_BANK_HEIGHT and int(selected.row)<int(bank.height)
	if can_generate and _palette_row(bank,int(selected.row))==row:
		var selectors:=PackedInt32Array()
		selectors.resize(Palette.SHADER_SELECTORS)
		selectors[0]=int(selected.selector)
		var banks:Dictionary={}
		banks[int(selected.selector)>>8]={"sha256":source_hash,"pixels":bank.mips[0].data}
		var recipe:={"revision":Palette.SHADER_REVISION,"indices":bytes.slice(24,24+int(header.width)*int(header.height)*2),"rows":selectors,"banks":banks}
		return {"ready":true,"value":Palette.shader_image(header),"stock_plt_shader":recipe,"error":"","sha256":identity,"source_sha256":source_sha,"cache_hit":false,"palette_source":source_hash,"selector":selected.selector}
	var cache:=Cache.new();var cached:=not cache_path.is_empty() and cache.configure(cache_path)
	var decoder_name:=OUTPUT_REVISION;var key:=Cache.key(identity,decoder_name)
	if cached:
		var saved:=cache.load_data(key,identity,decoder_name)
		if not saved.is_empty():return {"ready":true,"value":saved,"error":"","sha256":identity,"source_sha256":source_sha,"cache_hit":true,"palette_source":source_hash,"selector":selected.selector}
	# Map the chosen file/row onto the swatch PLT's literal layer0. Reuse the
	# existing native/GDScript PLT colorizer, including intensity and alpha.
	var palette:Dictionary={"format":"rgba8","width":256,"height":1,"mips":[{"width":256,"height":1,"data":row}]}
	var value:=decoder.decode(bytes,{"pal_skin01":palette},[0])
	if not decoder.failure.is_empty():return reject(decoder.failure)
	if cached:cache.save_data(key,identity,decoder_name,value)
	return {"ready":true,"value":value,"error":"","sha256":identity,"source_sha256":source_sha,"cache_hit":false,"palette_source":source_hash,"selector":selected.selector}
