extends RefCounted
# CPanelPartyBar1408503c0 / CPanelPartyMember1408509c0 / AddMember140851220.
const ACTIONS={"map":["pb_but_map","mapbutton",0x1b7c],"inventory":["pb_but_inv","invbutton",0x1b7b],"journal":["pb_but_jour","jourbutton",0x1b7d],"character":["pb_but_char","charbutton",0x1b7f],"rest":["pb_but_rest","restbutton",0x1fa9],"spells":["pb_but_spell","spellbutton",0x1b7e],"options":["pb_but_opts","optsbutton",0x1b80],"pvp":["pb_but_pvp","pvpbutton",0x1faa]}
const FONT="ttf fnt_default 14"
# The player and member cards share the right-hand strip of the desktop.
static func panel_rect(viewport: Rect2) -> Rect2:
	return Rect2(viewport.end.x - 80.0, viewport.position.y, 80.0, viewport.size.y)

static func parse(hooks: Dictionary) -> Dictionary:
	for hook in ["portrait","partymembers","scrollmin","nextlink"]:
		if not hooks.get(hook) is Vector2 or not hooks[hook].is_finite():
			return {"error":"Missing CX party attachment: "+hook}
	if hooks.nextlink.y<=0: return {"error":"Invalid CX party row height"}
	var actions: Dictionary={}
	for id in ACTIONS:
		var row: Array=ACTIONS[id]
		actions[id]={"resource":row[0],"tooltip":int(row[2])}
	return {"error":"","actions":actions,"portrait":{"resource":"pb_portrait"},
			"member_portrait":{"resource":"pb_mbr_pic"},"level":{"resource":"ctl_btn_pb_lvlup"},
			"row_height":hooks.nextlink.y,"members":hooks.partymembers}
