extends SceneTree

const Definition := preload("res://systems/native_data/visual_definition.gd")
const Chat := preload("res://tools/alloy/cx_chat.gd")

var failed := false

func _check(value: bool, detail: String) -> void:
	if value: return
	failed = true
	push_error(detail)

func _init() -> void:
	var chat := Chat.new()
	_check(chat.nui_effect_rows() == -2 and chat.nui_effect(0, 0, 0, true) == null, "Stale chat accepted a preview")
	chat.free()
	var tables := {
		"appearance":{"orderedRows":[{"SIZECATEGORY":"3"},{"SIZECATEGORY":"4"},{"SIZECATEGORY":"5"}]},
		"visualeffects":{"orderedRows":[
			{"Imp_Root_M_Node":"Medium","Imp_Root_L_Node":"Large","Imp_Root_H_Node":"Huge",
				"Imp_Impact_Node":"Impact","Imp_HeadCon_Node":"Head","OrientWithObject":"1",
				"LowQuality":"Reduced","LowViolence":"1","SoundDuration":"loop"},
			{"Imp_Root_M_Node":"Quiet","Imp_Impact_Node":"Soft","Imp_HeadCon_Node":"Cap"},
			{"ProgFX_Duration":"0"},{"ProgFX_Duration":"1"},{"ProgFX_Duration":"2"},
			{"ProgFX_Duration":"3"},{"ProgFX_Duration":"4"},{"ProgFX_Impact":"0"},{}
		]},
		"progfx":{"orderedRows":[
			{"Type":"5","param1":"0.5","param2":"0.25","param3":"0.5","param4":"1","param5":"0"},
			{"Type":"5","param1":"1","param2":"-1"},
			{"Type":"5","param1":"0.5","param5":"1000"},{"Type":"4"},{"Type":"5","param1":"0"}
		]}
	}
	var input := Definition.new()
	var settings := {"quality64":1, "violence40":2}
	for appearance in 3:
		var models: Variant = input.preview(appearance, 0, true, tables, settings)
		_check(models == [["medium","large","huge"][appearance], "impact", "head", 0, 1.0, 0, 1.0, 1.0, 1.0, 1], "Model slots or orientation changed")
	_check(input.preview(0, 0, false, tables, settings) == -1, "Unmuted sound was discarded")
	_check(input.preview(0, 0, true, tables, {"quality64":0,"violence40":2}).slice(0,3) == ["reduced","reduced","reduced"], "Low quality selection")
	# The ordinary medium-root lookup only fills an empty root slot on its second pass.
	_check(input.preview(0, 0, true, tables, {"quality64":1,"violence40":1}).slice(0,3) == ["medium","soft","cap"], "Low violence selection")
	_check(input.preview(0, 2, false, tables, settings) == ["","","",1,0.5,1,0.25,0.5,1.0,0], "Constant alpha and vector")
	_check(input.preview(0, 3, false, tables, settings) == ["","","",1,1.0,0,1.0,1.0,1.0,0], "Absent vector")
	for row in [4,5,6,7,8]:
		_check(input.preview(0, row, true, tables, settings) == -1, "Unsupported program or empty effect was accepted")
	_check(input.preview(0, 9, true, tables, settings) == null and input.preview(3, 0, true, tables, settings) == null, "Out-of-range lookup")
	quit(1 if failed else 0)
