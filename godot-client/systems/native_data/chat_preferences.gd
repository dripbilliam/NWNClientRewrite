extends RefCounted
const LargeDialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const TEXT_BUBBLE_KEY := "ui.text-bubble-mode"
const TEXT_BUBBLE_LABELS := ["Off", "Text only", "Full (text, portrait, and bubble)"]
const TALK_COLOR := "<c\u00f0\u00f0\u00f0>"
const DEFAULTS={"width":720,"x":0,"bottom":0,"compact_prompt":false,"font_size":14,"opacity":1.0,"timestamps":false,"seconds":false,"autoscroll":true,"locked":false,"split":false,"history":200,"mask_combined":0xffffffff,"mask_left":0x74f,"mask_right":0x100000b0,"show_talk":true,"show_shout":true,"show_whisper":true,"show_tell":true,"show_party":true,"show_dm":true,"show_system":true,"ui.text-bubble-mode":2,LargeDialogFont.KEY:LargeDialogFont.DEFAULT}
static func clean(value: Dictionary) -> Dictionary:
	var result:=DEFAULTS.duplicate()
	for key in result:
		if not value.has(key): continue
		if key==TEXT_BUBBLE_KEY:
			result[key]=clean_text_bubble_mode(value[key])
		elif result[key] is bool:
			if value[key] is bool: result[key]=value[key]
		elif value[key] is int or value[key] is float:
			if is_finite(float(value[key])): result[key]=value[key]
	result.width=clampi(int(result.width),320,2040); result.font_size=clampi(int(result.font_size),10,28); result.opacity=clampf(float(result.opacity),0,1); result.history=clampi(int(result.history),50,2000)
	result.x=clampi(int(result.x),0,4096); result.bottom=clampi(int(result.bottom),0,4096)
	for key in ["mask_combined","mask_left","mask_right"]: result[key]=clampi(int(result[key]),0,0xffffffff)
	return result
static func clean_text_bubble_mode(value: Variant) -> int:
	return value if value is int and value in [0,1,2] else DEFAULTS[TEXT_BUBBLE_KEY]
static func talk_color(profile: String) -> String:
	# Stock LoadChatColors reads nwnplayer.ini slot 1 once on startup.
	if profile.is_empty():return TALK_COLOR
	var file:=FileAccess.open(profile.path_join("nwnplayer.ini"),FileAccess.READ)
	if file==null:return TALK_COLOR
	var colors:=false
	while not file.eof_reached():
		var line:=file.get_line().strip_edges()
		if line.begins_with("[") and line.contains("]"):
			if colors:break
			colors=line.get_slice("]",0).substr(1).strip_edges().nocasecmp_to("Chat Colors")==0
		elif colors and line.contains("=") and line.get_slice("=",0).strip_edges().nocasecmp_to("TalkColor")==0:
			var value:=line.split("=",true,1)[1].strip_edges()
			if value.length()>1 and value[0]==value[-1] and value[0] in ['"',"'"]:value=value.substr(1,value.length()-2)
			value=value.left(255)
			var parts:=value.split(",")
			if parts.size()<3:return TALK_COLOR
			for character in value:
				if character not in "0123456789,":return TALK_COLOR
			# Stock accepts only digits and comma, then uses atoi on the
			# components and clamps the resulting channel values to 1..255.
			var tag:="<c"
			for i in 3:tag+=String.chr(clampi(parts[i].to_int(),1,255))
			return tag+">"
	return TALK_COLOR
static func load_settings(path: String) -> Dictionary:
	var config:=ConfigFile.new(); var value: Dictionary={}
	if not path.is_empty() and config.load(path)==OK:
		for key in DEFAULTS: value[key]=config.get_value("chat-hud",key,DEFAULTS[key])
	return clean(value)
static func save_settings(path: String,value: Dictionary,include_stock_preferences: bool=true) -> void:
	if path.is_empty(): return
	var config:=ConfigFile.new(); config.load(path)
	var normalized:=clean(value)
	for key in normalized:
		if include_stock_preferences or key not in [TEXT_BUBBLE_KEY, LargeDialogFont.KEY]:
			config.set_value("chat-hud",key,normalized[key])
	config.save(path)
static func visible(row: Dictionary,settings: Dictionary) -> bool:
	if row.get("system",false): return bool(settings.show_system)
	var channel:=int(row.get("channel",1)); var key: String
	if channel in [14,17,18,19,20,22,30]: key="show_dm"
	elif channel in [2,9]: key="show_shout"
	elif channel in [3,10,19]: key="show_whisper"
	elif channel in [4,20]: key="show_tell"
	elif channel in [6,22]: key="show_party"
	elif channel in [14,30]: key="show_dm"
	else: key="show_talk"
	return bool(settings[key])
