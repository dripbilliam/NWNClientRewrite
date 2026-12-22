extends SceneTree

const Definition := preload("res://systems/native_data/visual_definition.gd")
const Chat := preload("res://tools/alloy/cx_chat.gd")

var failed := false

func _check(value: bool, detail: String) -> void:
	if value: return
	failed = true
	push_error(detail)

func _check_transforms() -> void:
	var absent := [0, 0, PackedByteArray()]
	_check(Chat._effect_transform(null) == absent, "Absent effect transform acquired a scope")
	_check(Chat._effect_transform({"entries":[], "keys":[]}) == absent, "Empty transform acquired a scope")
	var identity := {"identity":true}
	var single := {"keys":[0.0], "entries":[{"key":0.0, "value":identity}]}
	var root: Array = Chat._effect_transform(single)
	var bytes: PackedByteArray = root[2]
	_check(root[0] == 1 and root[1] == 0 and bytes.size() == 640, "Explicit root identity disappeared")
	for i in 10:
		var unit := 1.0 if i in [0, 1, 2, 9] else 0.0
		_check(bytes.decode_float(i * 64 + 4) == unit and bytes.decode_float(i * 64 + 8) == unit, "Identity endpoints")
	_check(Chat._effect_transform({"legacy":identity}) == root, "Legacy transform lost root scope")
	var channels := []
	for i in 10: channels.append({"value":float(i)})
	channels[7] = {"type":1.0, "value":-2.5, "duration":4.0, "target":0.25, "parameter":2.0,
		"progress":0.5, "field18":1.0, "field1c":-1.0}
	var scoped := {"keys":[8], "entries":[{"key":8, "value":{"channels":channels}}]}
	var input: Array = Chat._effect_transform(scoped)
	var data: PackedByteArray = input[2]
	_check(input[0] == 1 and input[1] == 8 and data.size() == 640, "Nonroot scope lost")
	_check(data.slice(448,480).hex_encode() == "01000000000020c00000803e04000000000000400000003f01000000ffffffff", "Lerp declaration changed")
	_check(data.decode_float(9*64+8) == 9.0, "Static channel lost its initial value")
	for i in 10:
		_check(data.slice(i*64+32, i*64+64).count(0) == 32, "Model clock bytes escaped into effect inputs")
	channels[7].value = 2.5
	_check(Chat._effect_transform(scoped)[2].decode_float(452) == 2.5 and data.decode_float(452) == -2.5,
		"Later transform read reused stale bytes or mutated the first input")
	_check(Chat._effect_transform({"keys":[0,8], "entries":single.entries + scoped.entries}) == null, "Multi-scope silently reduced")
	_check(Chat._effect_transform({"legacy":identity, "entries":[]}) == null, "Mixed transform encodings accepted")
	_check(Chat._effect_transform({"keys":[0], "entries":[]}) == null, "Incomplete scope accepted")
	channels[7].value = NAN
	_check(Chat._effect_transform(scoped) == null, "Nonfinite channel accepted")
	channels.pop_back()
	_check(Chat._effect_transform(scoped) == null, "Incomplete channels accepted")

func _init() -> void:
	var chat := Chat.new()
	_check(chat.nui_effect_rows() == -2 and chat.nui_effect(0, 0, 0, true) == null, "Stale chat accepted a preview")
	_check(chat.nui_effect_sources(1) == null, "Stale chat supplied an effect list")
	chat.free()
	_check_transforms()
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
