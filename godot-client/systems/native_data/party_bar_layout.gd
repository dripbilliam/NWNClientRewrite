extends RefCounted
# CPanelPartyBar1408503c0 / CPanelPartyMember1408509c0 / AddMember140851220.
const Model=preload("res://systems/native_data/inventory_equipment_layout.gd")
const RESOURCES=["pnl_party_bar","pb_portrait","pb_pnl_member","pb_mbr_pic","pb_nametag","ctl_playr_health","ctl_party_health","ctl_btn_pb_lvlup","pb_but_map","pb_but_inv","pb_but_jour","pb_but_char","pb_but_rest","pb_but_spell","pb_but_opts","pb_but_pvp","scrollbar_simple","pb_scrl_up","pb_scrl_down","pb_mbr_state","ctl_party_leader","pb_mbr_pos"]
const ACTIONS={"map":["pb_but_map","mapbutton",0x1b7c],"inventory":["pb_but_inv","invbutton",0x1b7b],"journal":["pb_but_jour","jourbutton",0x1b7d],"character":["pb_but_char","charbutton",0x1b7f],"rest":["pb_but_rest","restbutton",0x1fa9],"spells":["pb_but_spell","spellbutton",0x1b7e],"options":["pb_but_opts","optsbutton",0x1b80],"pvp":["pb_but_pvp","pvpbutton",0x1faa]}
const FONT="ttf fnt_default 14"
# The player and member cards share the right-hand strip of the desktop.
static func panel_rect(viewport: Rect2) -> Rect2:
	return Rect2(viewport.end.x - 80.0, viewport.position.y, 80.0, viewport.size.y)

static func entry(models: Dictionary,name: String,offset: Vector2) -> Dictionary:
	var rect: Rect2=models[name].bounds; rect.position+=offset
	return {"resource":name,"model":models[name],"rect":rect,"offset":offset}
# In Alloy mode CX owns every panel model, including the member list.
static func resources(alloy_party: bool) -> Array:
	return [] if alloy_party else RESOURCES
static func parse(source: Dictionary,alloy_party: bool=false,anchors: Dictionary={}) -> Dictionary:
	var models: Dictionary={}
	for name in resources(alloy_party):
		if not source.has(name): return {"error":"Original party HUD model missing: "+name}
		models[name]=Model.model(source[name])
		if not str(models[name].error).is_empty(): return {"error":str(models[name].error)}
	var hooks: Dictionary=anchors if alloy_party else models.pnl_party_bar.hooks
	var required:=["portrait","partymembers","scrollmin"]
	if alloy_party: required.append("nextlink")
	else: required.append_array(["health","scrollmax"])
	for hook in required:
		if not hooks.get(hook) is Vector2 or not hooks[hook].is_finite(): return {"error":"Original party HUD attachment missing: "+hook}
	if alloy_party:
		if hooks.nextlink.y<=0: return {"error":"Invalid CX party row height"}
	else:
		for hook in ["partymember","health","text","nextlink","properties","pos"]:
			if not models.pb_pnl_member.hooks.has(hook): return {"error":"Original member attachment missing: "+hook}
	var actions: Dictionary={}
	for id in ACTIONS:
		var row: Array=ACTIONS[id]
		if alloy_party:
			actions[id]={"resource":row[0],"tooltip":int(row[2])}
			continue
		if not models.pnl_party_bar.hooks.has(row[1]): return {"error":"Original HUD action attachment missing: "+str(row[1])}
		actions[id]=entry(models,row[0],models.pnl_party_bar.hooks[row[1]]); actions[id].tooltip=int(row[2])
	var anchor: Vector2=hooks.portrait
	var portrait: Dictionary={"resource":"pb_portrait","offset":anchor} if alloy_party else entry(models,"pb_portrait",anchor)
	var level: Dictionary={"resource":"ctl_btn_pb_lvlup"} if alloy_party else entry(models,"ctl_btn_pb_lvlup",anchor)
	var member: Dictionary={"resource":"pb_mbr_pic"} if alloy_party else entry(models,"pb_mbr_pic",models.pb_pnl_member.hooks.partymember)
	var height: float=hooks.nextlink.y if alloy_party else models.pb_pnl_member.hooks.nextlink.y
	return {"error":"","models":models,"actions":actions,"portrait":portrait,"member_portrait":member,"level":level,"row_height":height,"members":hooks.partymembers,"scrollmin":hooks.scrollmin}
