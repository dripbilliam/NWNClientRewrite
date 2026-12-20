extends RefCounted
# Native token scanning always operates on bytes. Decode only at the UI edge;
# retain the raw API for noncanonical DBCS byte sequences and control payloads.
const Binary=preload("res://systems/native_data/binary_data.gd")
const LANGUAGE_CODES={0:1252,1:1252,2:1252,3:1252,4:1252,5:1250,128:949,129:950,130:936,131:932}
const LEGACY_NAMES:={0:"",1250:"cp1250",1251:"cp1251",1252:"cp1252"}
static var legacy_codepage:=0
static var tables: Dictionary={}
static var reverse: Dictionary={}

static func codepage_setting(saved: Variant) -> int:
	if not saved is String: return 0
	var code: Variant=LEGACY_NAMES.find_key(saved.to_lower())
	return 0 if code==null else code

static func table(language: int) -> Dictionary:
	return codepage_table(int(LANGUAGE_CODES.get(language,0)))

static func codepage_table(code: int) -> Dictionary:
	if code==0: return {}
	if not tables.has(code):
		var document: Variant=JSON.parse_string(FileAccess.get_file_as_string("res://data/native_text_codepages.json"))
		if not document is Dictionary or document.get("version")!=1:return {}
		var row: Dictionary=document.get("tables",{}).get(str(code),{})
		if not row.get("single") is Array or row.single.size()!=256 or not row.get("pairs") is String:return {}
		row.pairs=Marshalls.base64_to_raw(row.pairs)
		if code not in [1250,1251,1252] and row.pairs.size()!=131072:return {}
		tables[code]=row
	return tables[code]
static func encode(value: String,language: int=0,use_legacy_override: bool=false,engine_line: bool=false) -> Dictionary:
	var code:=legacy_codepage if use_legacy_override and legacy_codepage!=0 else int(LANGUAGE_CODES.get(language,0))
	var row:=codepage_table(code)
	if row.is_empty():return {"ready":false,"reason":"Native talk byte encoding is unavailable."}
	if not reverse.has(code):
		var map: Dictionary={}
		for byte in 256:
			if int(row.single[byte])>=0:map[int(row.single[byte])]=byte
		var pairs: PackedByteArray=row.pairs
		for key in range(32768,65536) if not pairs.is_empty() else []:
			var point:=pairs.decode_u16(key*2)
			if point!=65535 and not map.has(point):map[point]=key
		for key in row.get("preferred",{}):map[int(key)]=int(row.preferred[key])
		reverse[code]=map
	var bytes:=PackedByteArray();var mapping: Dictionary=reverse[code]
	var payload_end:=-1
	for at in value.length():
		var point:=value.unicode_at(at)
		# Inverse of decode(markup). Generated feedback carries raw component
		# bytes. Decoded TLK commands carry their CP1252 byte projection.
		if engine_line:
			if at<payload_end:
				var index:=Binary.CP1252_HIGH.find(point)
				if point<=255 or index>=0:
					bytes.append(point if point<=255 else 128+index)
					continue
			elif point==99 and at>0 and value[at-1]=="<" and at+4<value.length() and value[at+4]==">":
				payload_end=at+4
			if not mapping.has(point):
				bytes.append(63)
				continue
		if not mapping.has(point):return {"ready":false,"reason":"Native talk byte encoding cannot represent this character."}
		var key:=int(mapping[point])
		if key>255:bytes.append(key>>8)
		bytes.append(key&255)
	return {"ready":true,"bytes":bytes}

# The session transport carries certain raw byte strings losslessly as CP1252.
# Recover those bytes only at a boundary that knows the string's provenance.
static func display_transport_text(value: String) -> String:
	if legacy_codepage==0: return value
	var projected:=encode(value,0)
	if not projected.get("ready",false): return value
	return str(decode(projected.bytes,0,true,true).get("text",value))

static func decode(bytes: PackedByteArray,language: int=0,markup: bool=false,use_legacy_override: bool=false) -> Dictionary:
	var row:=codepage_table(legacy_codepage) if use_legacy_override and legacy_codepage!=0 else table(language)
	if row.is_empty():return {"ready":false,"reason":"Native talk byte decoding is unavailable."}
	var result:="";var at:=0;var pairs: PackedByteArray=row.pairs
	while at<bytes.size():
		# RGB payloads belong to the native font command, not the language's
		# character decoder. Preserve their historical Rich byte projection.
		if markup and at+5<bytes.size() and bytes[at]==60 and bytes[at+1]==99 and bytes[at+5]==62:
			result+=Binary.new(bytes.slice(at,at+6)).text(0,6);at+=6;continue
		var point:=int(row.single[bytes[at]])
		if point>=0:at+=1
		else:
			if pairs.is_empty() or at+1>=bytes.size():return {"ready":false,"reason":"Native localized text has an incomplete byte sequence."}
			point=pairs.decode_u16(((int(bytes[at])<<8)|int(bytes[at+1]))*2);at+=2
			if point==65535:return {"ready":false,"reason":"Native localized text has an invalid byte sequence."}
		if point==0:break
		result+=String.chr(point)
	return {"ready":true,"text":result}
