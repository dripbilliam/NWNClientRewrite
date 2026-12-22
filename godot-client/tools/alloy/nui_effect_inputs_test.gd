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

func _check_curves() -> void:
	var single := {"keys":[0.0], "entries":[{"key":0.0, "value":{"identity":true}}]}
	var channels := []
	for i in 10: channels.append({"value":1.0 if i in [0, 1, 2, 9] else 0.0})
	for source in [null, {"keys":[], "entries":[]}, single]:
		var identity = Chat._effect_curves(source)
		_check(identity != null, "Missing identity curve owner")
		if identity == null: continue
		for i in 10:
			_check(identity.sample(i) == channels[i].value, "Incorrect identity effect sample")
		_check(is_nan(identity.sample(-1)) and is_nan(identity.sample(10)), "Out-of-range channel accepted")
	for i in 3: channels[i].value = 2.2
	channels[8].value = 1.5
	single.entries[0].value = {"channels":channels}
	var declared: PackedByteArray = Chat._effect_transform(single)[2]
	var first = Chat._effect_curves(single)
	var second = Chat._effect_curves({"legacy":single.entries[0].value})
	_check(first != null and second != null and first != second, "Effect shells did not receive fresh curve owners")
	if first == null or second == null: return
	channels[8].value = -3.5
	for i in 10:
		var expected := declared.decode_float(i * 64 + 4)
		_check(first.sample(i) == expected and second.sample(i) == expected, "Static curve diverged from the native declaration")
		_check(not is_same(first._channels[i], second._channels[i]), "Effect shells share mutable curves")
	_check(Chat._effect_curves(single).sample(8) == -3.5, "Remounted effect retained its old translation")
	var other := {"keys":[8], "entries":[{"key":8, "value":single.entries[0].value}]}
	_check(Chat._effect_curves(other).sample(8) == 0.0, "Nonroot channel leaked into the effect")
	_check(Chat._effect_curves({"keys":[0,8], "entries":single.entries + other.entries}) == null, "Multi-scope curve accepted")
	channels[8] = {"value":1.5, "target":0.0, "type":1.0, "duration":1.0, "parameter":1.0}
	_check(Chat._effect_curves(single) == null, "World-time curve accepted without an actor clock")
	channels[8] = {"value":INF}
	_check(Chat._effect_curves(single) == null, "Nonfinite curve accepted")
	channels.pop_back()
	_check(Chat._effect_curves(single) == null, "Incomplete curve accepted")

func _check_audio() -> void:
	var mixer := preload("res://systems/native_render/effect_audio.gd").new()
	var id := mixer.create_sound("loop")
	Definition.Phases.configure_duration(id, mixer.setting)
	var voice: Dictionary = mixer.voices[id]
	_check(voice.profile.positional and voice.profile.loop and voice.profile.priority == 11, "Duration source settings")
	_check(Definition.Phases.positional_sound(mixer.one_shot, "", [1, 2, 3]) == -1 and mixer.voices.size() == 1,
		"Empty impact opened a voice")
	var owner := Chat.EffectAudio.new()
	owner.audio = mixer
	owner.duration = id
	_check(not owner.move(1, 2, 3), "A detached preview moved a voice")
	mixer.close()
	_check(owner.release() and not owner.move(1, 2, 3) and mixer.voices.is_empty(), "Mixer retirement leaked a voice")
	mixer.free()

func _check_pulses(input, tables: Dictionary, settings: Dictionary) -> void:
	var first = input.preview(0, 4, false, tables, settings)
	var second = input.preview(0, 4, true, tables, settings)
	if not first is Array or not second is Array or first.size() != 14 or second.size() != 14:
		_check(false, "Missing Type 5 preview pulse")
		return
	_check(first.slice(0,13) == ["","","",0,1.0,1,0.25,0.5,1.0,0,"",0,0], "Timed attach did not preserve the vector")
	var pulse = first[13]
	var other = second[13]
	_check(pulse is RefCounted and other is RefCounted and pulse != other, "Shared pulse owner")
	_check(not pulse.published() and pulse.advance(-1) == null and pulse.advance(INF) == null \
		and pulse.advance(NAN) == null and not pulse.published(), "Invalid pulse input advanced the clock")
	_check(pulse.advance(0.25) == 1.0 and pulse.advance(0.25) == null, "Pulse advanced before publication")
	_check(pulse.published() and not pulse.published(), "Pulse accepted an unmatched publication")
	_check(pulse.advance(0.75) == 0.75 and pulse.published(), "The next pulse missed the elapsed step")
	_check(pulse.advance(2.0) == 0.5 and pulse.published(), "Pulse missed its minimum phase")
	_check(pulse.advance(0.0) == 1.0 and pulse.published(), "Pulse missed its maximum phase")
	for i in 2:
		_check(other.advance(0.0005) == 1.0 and other.published(), "New effect inherited elapsed time")
	_check(other.advance(0.0) == Definition.Phases.f32(0.999) and other.published(), "Fractional milliseconds were lost")
	var old: WeakRef = weakref(pulse)
	first.clear()
	pulse = null
	_check(old.get_ref() == null and other.advance(0.0) == Definition.Phases.f32(0.999) and other.published(),
		"Retirement retained a pulse or disturbed its sibling")

func _check_colors() -> void:
	var input := Definition.new()
	var settings := {"quality64":1, "violence40":2}
	var visuals := []
	var programs := []
	visuals.resize(516)
	programs.resize(504)
	var tables := {"appearance":{"orderedRows":[{"Targetable":"1"}, {"Targetable":"0"}, {}]},
		"visualeffects":{"orderedRows":visuals}, "progfx":{"orderedRows":programs}}
	for i in 4:
		visuals[512 + i] = {"ProgFX_Duration":str(500 + i)}
		programs[500 + i] = {"Type":"6", "param1":str(1 - i % 2), "param2":"0", "param3":str(i % 2),
			"param4":"1", "param5":"1", "param6":"1", "param7":"1000"}
	visuals[1] = {"ProgFX_Duration":"1"}
	visuals[2] = {"ProgFX_Duration":"2"}
	programs[1] = {"Type":"3","param1":"0.125","param2":"0.5","param3":"1.0"}
	programs[2] = {"Type":"13"}
	_check(input.preview(0, 1, true, tables, settings) == ["","","",0,1.0,1,0.125,0.5,1.0,0,"",1,0], "Static aura color")
	_check(input.preview(0, 2, false, tables, settings) == ["","","",0,1.0,0,1.0,1.0,1.0,0,"",0,1], "Animation gate")
	for appearance in [1, 2]:
		_check(input.preview(appearance, 1, false, tables, settings) == -1, "Untargetable aura admitted")
	visuals[3] = {"ProgFX_Duration":"3"}
	programs[3] = {"Type":"3","param1":"1","param2":"0"}
	_check(input.preview(0, 3, true, tables, settings) == -1, "Incomplete aura color")
	programs[502].param7 = "0"
	programs[503].erase("param1")
	for appearance in [1, 2]:
		_check(input.preview(appearance, 512, true, tables, settings) == -1, "Missing Type 6 target admitted")
	for row in [514, 515]:
		_check(input.preview(0, row, true, tables, settings) == -1, "Invalid Type 6 program admitted")
	var first: Variant = input.preview(0, 512, true, tables, settings)
	var other: Variant = input.preview(0, 513, false, tables, settings)
	if not first is Array or not other is Array or first.size() != 14 or other.size() != 14:
		_check(false, "Missing Type 6 preview color")
		return
	var red = first[13]
	var blue = other[13]
	_check(red is RefCounted and blue is RefCounted and red != blue, "Shared color owner")
	_check(not red.published() and red.advance(-1) == null and red.advance(INF) == null \
		and red.advance(NAN) == null and not red.published(), "Invalid color update accepted")
	_check(red.advance(0.25) == Vector3.RIGHT and red.advance(0.25) == null, "Color advanced before publication")
	_check(red.published() and not red.published(), "Unmatched color publication")
	_check(red.advance(0.75) == Vector3(1, 0.25, 0.25) and red.published(), "Red to white step changed")
	_check(red.advance(0.5) == Vector3.ONE and red.published(), "Color endpoint changed")
	_check(red.advance(0.0) == Vector3(1, 0.5, 0.5) and red.published(), "Color return phase changed")
	_check(blue.advance(0.5) == Vector3(0, 0, 1) and blue.published(), "Blue inherited another clock")
	var old: WeakRef = weakref(red)
	first.clear()
	red = null
	_check(old.get_ref() == null and blue.advance(0.0) == Vector3(0.5, 0.5, 1) and blue.published(),
		"Clearing a preview retained or disturbed a color")
	var fresh = input.preview(0, 512, true, tables, settings)[13]
	_check(fresh.advance(0.25) == Vector3.RIGHT and fresh.published(), "Reused color retained old phase")
	_check(fresh.advance(4294967.296) == Vector3(1, 0.25, 0.25) and fresh.published() \
		and fresh.advance(0.0) == Vector3(1, 0.25, 0.25) and fresh.published(), "Color step did not wrap at 32 bits")

func _check_model_phase(chat) -> void:
	# The world also has instant effects. Its failed impact keeps one second
	# unless the low duration byte is exactly one.
	_check(Definition.Phases.starts_in_duration(false, 257) \
		and not Definition.Phases.starts_in_duration(false, 2) \
		and not Definition.Phases.starts_in_duration(false, 0) \
		and not Definition.Phases.starts_in_duration(true, 1) \
		and Definition.Phases.impact_time(false, 0.0) == 1000, "World impact result changed")
	_check(Definition.Phases.model_time_left(0xffffffff, 1) == 0xfffffffe \
		and Definition.Phases.model_time_left(1000, 1001) == 0, "World impact countdown changed")
	_check(chat.nui_model_phase(false, -1.0) == true and chat.nui_model_phase(false, 0.5) == true,
		"Missing impact did not request immediate duration")
	_check(chat.nui_model_phase(true, 0.0) == false and chat.nui_model_phase(true, 0.0009) == false,
		"Zero-millisecond impact requested duration")
	_check(chat.nui_model_phase(true, -1.0) == null, "Negative played impact length accepted")
	for invalid in [NAN, INF, -INF]:
		_check(chat.nui_model_phase(true, invalid) == null and chat.nui_model_phase(false, invalid) == null,
			"Nonfinite impact length accepted")
	var first = chat.nui_model_phase(true, 0.001)
	var second = chat.nui_model_phase(true, 0.001)
	if not first is RefCounted or not second is RefCounted or first == second:
		_check(false, "Mounted effects did not receive independent impact timers")
		return
	for invalid in [-1.0, NAN, INF, -INF]:
		_check(first.advance(invalid) == null, "Invalid impact delta accepted")
	_check(first.advance(0.0) == false and first.advance(0.0005) == false \
		and first.advance(0.0005) == true, "Fractional impact expiry changed")
	_check(first.advance(0.0) == null and first.advance(1.0) == null, "Duration requested twice")
	_check(second.advance(0.0005) == false and second.advance(1.0) == true, "Independent impact overrun failed")
	var unmounted = chat.nui_model_phase(true, 0.5)
	var old: WeakRef = weakref(unmounted)
	unmounted = null
	_check(old.get_ref() == null, "Unmount retained an impact timer")

func _check_listed_lights() -> void:
	var input := Definition.new()
	var settings := {"quality64":1, "violence40":2}
	var visuals := []
	var programs := []
	visuals.resize(244)
	programs.resize(381)
	var tables := {"appearance":{"orderedRows":[{}]}, "visualeffects":{"orderedRows":visuals},
		"progfx":{"orderedRows":programs}}
	for fields in [[175,302,"White_15m",20,0,1], [243,330,"Low_Light_Vision",52,1,0],
			[153,304,"Blue_5m",20,0,0]]:
		var row: int = fields[0]
		var duration: int = fields[1]
		visuals[row] = {"ProgFX_Duration":str(duration), "ProgFX_Cessation":str(duration + 50)}
		programs[duration] = {"Type":"4", "param1":fields[2], "param2":"1", "param3":str(fields[5]),
			"param4":str(fields[3]), "param5":str(fields[4]), "param6":"0", "param7":"FX_LIGHT_CLR"}
		programs[duration + 50] = programs[duration].duplicate()
		programs[duration + 50].param2 = "-0.31"
	var prior := PackedInt32Array()
	var expected := [PackedByteArray([1]), PackedByteArray([1,0]), PackedByteArray([0,0,1])]
	for i in 3:
		var row: int = [175,243,153][i]
		var result: Variant = input.preview(0, row, true, tables, settings, prior)
		if not result is Array or result.size() != 14 or not result[13] is Array or result[13].size() != 9:
			_check(false, "Missing listed light " + str(row))
			return
		var light: Array = result[13]
		_check(result.slice(0,13) == ["","","",0,1.0,0,1.0,1.0,1.0,0,"",0,0], "Light changed unrelated inputs")
		_check(light == ["fx_light_clr", ["White_15m","Low_Light_Vision","Blue_5m"][i], 1.0,
			"root", "headconjure", 0.75, 0.5, [20,52,20][i], expected[i]], "Wrong listed light state")
		_check(prior.size() == i * 2, "Light publication mutated the viewport's admission")
		prior.append(row)
		prior.append(light[7])
	# CX clears the old set on rewear. No ordering state may survive the prior array.
	prior.clear()
	_check(input.preview(0, 175, false, tables, settings, prior)[13][8] == expected[0], "Cleared light retained a competitor")
	_check(input.preview(0, 243, true, tables, settings)[13][8] == PackedByteArray([0]), "Preview gained controlled light")
	for pair in [[175],[-1,20],[244,20],[175,-1],[175,256]]:
		_check(input.preview(0, 175, true, tables, settings, PackedInt32Array(pair)) == null, "Invalid prior light accepted")
	programs[0] = {"Type":"5"}
	programs[1] = programs[302].duplicate()
	programs[1].param7 = "****"
	programs[2] = programs[302].duplicate()
	programs[2].param6 = "1"
	programs[3] = programs[302].duplicate()
	programs[3].param1 = "****"
	for unsupported in [{"ProgFX_Duration":"3"}, {"ProgFX_Duration":"1"}, {"ProgFX_Duration":"2"}, {"ProgFX_Duration":"330"},
			{"ProgFX_Duration":"302","ProgFX_Impact":"302"}, {"ProgFX_Duration":"302","ProgFX_Cessation":"0"},
			{"ProgFX_Duration":"302","ProgFX_Cessation":"381"}]:
		visuals[0] = unsupported
		_check(input.preview(0, 0, true, tables, settings) == -1, "Unsupported light accepted")
	visuals[0] = {"ProgFX_Duration":"302", "Imp_Impact_Node":"Hit"}
	var mixed: Variant = input.preview(0, 0, true, tables, settings)
	_check(mixed is Array and mixed[1] == "hit" and mixed.size() == 14, "Light displaced its impact model")

func _init() -> void:
	var chat := Chat.new()
	_check_model_phase(chat)
	_check(chat.nui_effect_rows() == -2 and chat.nui_effect(0, 0, 0, true) == null, "Stale chat accepted a preview")
	_check(chat.nui_effect_sources(1) == null, "Stale chat supplied an effect list")
	_check(chat.nui_effect_curves(1) == null and chat.nui_effect_curves(0) == null, "Stale chat supplied curves")
	_check(chat.nui_effect_audio(0, 0, 0, 0) == null and chat.nui_audio_history.is_empty(), "Stale chat admitted preview audio")
	chat.free()
	_check_transforms()
	_check_curves()
	_check_audio()
	_check_listed_lights()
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
			{"Type":"5","param1":"0.5","param2":"0.25","param3":"0.5","param4":"1","param5":"1000"},{"Type":"4"},{"Type":"5","param1":"0"}
		]}
	}
	var input := Definition.new()
	var settings := {"quality64":1, "violence40":2}
	for appearance in 3:
		var models: Variant = input.preview(appearance, 0, true, tables, settings)
		_check(models == [["medium","large","huge"][appearance], "impact", "head", 0, 1.0, 0, 1.0, 1.0, 1.0, 1, "", 0, 0], "Model slots or orientation changed")
	_check(input.preview(0, 0, false, tables, settings) == input.preview(0, 0, true, tables, settings), "Sound changed the model selection")
	var sounds := Definition.start_sounds(tables.visualeffects, 0)
	_check(not sounds.SoundImpact.found and sounds.SoundDuration.found and sounds.SoundDuration.value == "loop", "Duration name lost")
	_check(input.preview(0, 0, true, tables, {"quality64":0,"violence40":2}).slice(0,3) == ["reduced","reduced","reduced"], "Low quality selection")
	# The ordinary medium-root lookup only fills an empty root slot on its second pass.
	_check(input.preview(0, 0, true, tables, {"quality64":1,"violence40":1}).slice(0,3) == ["medium","soft","cap"], "Low violence selection")
	_check(input.preview(0, 2, false, tables, settings) == ["","","",1,0.5,1,0.25,0.5,1.0,0,"",0,0], "Constant alpha and vector")
	_check(input.preview(0, 3, false, tables, settings) == ["","","",1,1.0,0,1.0,1.0,1.0,0,"",0,0], "Absent vector")
	_check_pulses(input, tables, settings)
	_check_colors()
	for row in [5,6,7,8]:
		_check(input.preview(0, row, true, tables, settings) == -1, "Unsupported program or empty effect was accepted")
	_check(input.preview(0, 9, true, tables, settings) == null and input.preview(3, 0, true, tables, settings) == null, "Out-of-range lookup")
	for column in ["SoundImpact", "SoundDuration"]:
		tables.visualeffects.orderedRows[8] = {column:"sound"}
		for muted in [false, true]:
			_check(input.preview(0, 8, muted, tables, settings) == ["","","",0,1.0,0,1.0,1.0,1.0,0,"",0,0], "Sound-only admission")
	tables.visualeffects.orderedRows[8] = {"SoundImpact":"****", "SoundDuration":"", "SoundCessation":"end"}
	_check(input.preview(0, 8, false, tables, settings) == -1, "Cessation started a preview")
	tables.visualeffects.orderedRows.append({"ProgFX_Duration":"5"})
	tables.progfx.orderedRows.append({"Type":"1", "param1":"vdu_tex_stone"})
	var stone: Variant = input.preview(0, 9, true, tables, settings)
	_check(stone == ["","","",0,1.0,0,1.0,1.0,1.0,0,"vdu_tex_stone",0,0], "Texture-only program needs its authored resource")
	tables.visualeffects.orderedRows.append({"ProgFX_Duration":"6"})
	tables.progfx.orderedRows.append({"Type":"1"})
	_check(input.preview(0, 10, true, tables, settings) == -1, "A texture program without a texture was admitted")
	quit(1 if failed else 0)
