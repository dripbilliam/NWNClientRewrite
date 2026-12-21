extends RefCounted
## Localized text for the server and disclosed player pages of PRE_PLAYMOD.
const Values=preload("res://systems/native_data/character_record_values.gd")

static func info(text_owner,data: Dictionary,endpoint: Dictionary) -> String:
	var lines: Array=[]
	if data.has("moduleName"):
		lines.append(text_owner.raw({"strRef":0x1fc7})+": "+str(data.moduleName))
		lines.append(text_owner.raw({"strRef":0x1fc8})+": "+Values.integer_text(data.get("playerCount"))+" / "+Values.integer_text(data.get("maximumPlayers")))
		lines.append(text_owner.raw({"strRef":0x1fc9})+": "+Values.integer_text(data.get("minimumLevel"))+" - "+Values.integer_text(data.get("maximumLevel")))
		lines.append(text_owner.raw({"strRef":0x1fcb})+": "+str(data.get("address",endpoint.get("host","")))+":"+Values.integer_text(endpoint.get("port")))
		var pvp:=int(data.get("pvpSetting",-1)); var value: String=text_owner.raw({"strRef":[0x1f54,0x1f52,0x1f53][pvp]}) if pvp>=0 and pvp<=2 else ""
		lines.append(text_owner.raw({"strRef":0x1f51})+": "+value)
		if not str(data.get("serverVersion","")).is_empty(): lines.append(text_owner.raw({"strRef":0x10494})+": "+str(data.serverVersion))
	var status:=int(data.get("serverStatus",-1)); var value: String=text_owner.raw({"strRef":[0xcf4a,0xcf4b,0xcf4c][status]}) if status>=0 and status<=2 else ""
	lines.append(text_owner.raw({"strRef":0xcf49})+": "+value)
	return "\n".join(lines)+"\n"

static func player_name(text_owner,data: Dictionary) -> String:
	return text_owner.name({"firstName":data.get("firstName",{}),"lastName":data.get("lastName",{})},int(data.id))

static func player_classes(rules,data: Dictionary) -> String:
	var classes:=""
	for item in data.get("classes",[]): classes+=rules.title("classes",int(item.id))+"("+Values.integer_text(item.get("level"))+") "
	return classes
