extends RefCounted
# Capture the byte source once for CX combat text and the independent chat echo.
const Encoding=preload("res://systems/native_data/native_text_encoding.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")

static func requires_named_tokens(raw: String) -> bool:
	var at:=0
	while at<raw.length():
		if raw[at]!="<":at+=1;continue
		if raw.substr(at,2)=="<<":at+=2;continue
		var width:=Rich.color_width(raw,at)
		if width>0:at+=width;continue
		var stop:=raw.find(">",at+1)
		if stop<0:return false
		var key:=raw.substr(at+1,stop-at-1)
		if not key.is_empty() and not (key.begins_with("CUSTOM") and key.length()>6):return true
		at=stop+1
	return false

static func capture(type: int,payload: Variant,target: int,show: bool,prefix: String,text,frame: Dictionary={}) -> Dictionary:
	var receipt:={"type":type,"target":target,"payload":payload.duplicate(true) if payload is Dictionary else payload,"showChat":show,"prefix":prefix,"bodyReady":false,"logged":false,"tokenSnapshot":text.custom_tokens.duplicate(true) if type==93 and is_instance_valid(text) else {}}
	receipt.frame=preload("res://systems/native_data/native_token_context.gd").frame(frame)
	if frame.get("nativeByteProjection")=="windows-1252":
		receipt.tokenSnapshot=preload("res://systems/native_data/native_token_context.gd").tokens(receipt.tokenSnapshot,true)
		receipt.legacyTransport=true
	snapshot_raw(receipt,text)
	return receipt
static func snapshot_raw(receipt: Dictionary,text) -> void:
	if int(receipt.type)!=93 or receipt.has("rawSnapshot") or not is_instance_valid(text):return
	var fetched: Dictionary=text.fetch_native_reference(int(receipt.payload)&4294967295,0)
	if fetched.get("found",false):
		receipt.rawSnapshot=str(fetched.get("text",""))
		if fetched.get("bytes") is PackedByteArray:receipt.rawBytes=fetched.bytes.duplicate()
		receipt.language=int(fetched.get("language",text.base.language))
static func prepare(receipt: Dictionary,text) -> Dictionary:
	if receipt.get("bodyReady",false):return {"ready":true}
	var body: String
	if int(receipt.type)==94:
		body=str(receipt.payload.text) if receipt.payload is Dictionary else str(receipt.payload)
		var wire: bool=receipt.get("legacyTransport",false)
		# Restore the original projected literal bytes before the optional
		# log echo maps them to the active client code page.
		var encoded:=Encoding.encode(body,0,not wire,not wire)
		if not encoded.ready:return encoded
		receipt.bodyBytes=encoded.bytes
		if wire:body=Encoding.display_transport_text(body)
	else:
		if not is_instance_valid(text):return {"ready":false,"pending":true}
		snapshot_raw(receipt,text)
		if not receipt.has("rawSnapshot"):return {"ready":false,"pending":true}
		if requires_named_tokens(str(receipt.rawSnapshot)) and text.get("named_ready")!=true:return {"ready":false,"pending":true}
		var call: Dictionary=receipt.get("frame",{}).duplicate(true)
		call.merge({"context":{},"gender":0,"nativeB8":0,"nativeBC":0,"localCustomTokens":receipt.tokenSnapshot,"localCustomTokensComplete":true},true)
		call.language=int(receipt.get("language",text.base.language))
		var parsed: Dictionary=text.parse_native_bytes(receipt.rawBytes,call) if receipt.get("rawBytes") is PackedByteArray else text.parse_native(str(receipt.rawSnapshot),call)
		if not parsed.get("ready",false):return parsed
		body=str(parsed.body)
		if not parsed.get("bytes") is PackedByteArray:return {"ready":false,"reason":"Native script text bytes are unavailable."}
		receipt.bodyBytes=parsed.bytes
	receipt.bodyReady=true;receipt.body=body
	return {"ready":true}
static func take_log(receipt: Dictionary) -> Dictionary:
	if not receipt.get("bodyReady",false) or receipt.get("logged",false):return {}
	receipt.logged=true
	if not receipt.showChat or str(receipt.body).is_empty():return {}
	var prefix: String=receipt.prefix if not str(receipt.prefix).is_empty() else "<c"+String.chr(255)+String.chr(255)+String.chr(1)+">"
	return {"system":true,"category":"script-feedback","type":receipt.type,"flags":128,"chat_mask":128,"cx_raw":prefix+str(receipt.body)+"</c>"}
