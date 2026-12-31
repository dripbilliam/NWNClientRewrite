extends RefCounted
# LoadVisualEffect14096cf10..14096ed64 selection, from the retained reviewed
# loader. Active native tables and original model-part descriptors only.
const Phases=preload("res://systems/visual_phases.gd")
const Clock=preload("res://systems/visual_clock.gd")
const Numbers=preload("res://systems/native_data/combat_actor.gd")
const Rules=preload("res://systems/native_data/game_ui_rules.gd")
const EffectTransform=preload("res://systems/native_data/effect_transform.gd")
const ActorProgram := preload("res://systems/native_data/actor_gore_program.gd")
const Selection := preload("res://systems/visual_selection.gd")
const CREATURE_ANCHORS := ["root", "impact", "head"]
const CREATURE_LIGHT_HEAD := "headconjure"
const CREATURE_LIGHT_OFFSET := Vector2(0.75, 0.5)
const AlphaProgram := preload("res://systems/native_render/visibility/alpha_program.gd")
const ColorProgram := preload("res://systems/native_data/visual_color_program.gd")
var failure:=""
# Scoped to the world's decoded ProgFX table. Only parsed table cells are
# shared. Every prepare() still builds its own slots, hosts and phase state.
var _program_table: Dictionary
var _programs: Dictionary = {}

func _program(table: Dictionary, id: int) -> Dictionary:
	if not is_same(_program_table, table):
		_program_table = table
		_programs.clear()
	if _programs.has(id):
		return _programs[id]
	var kind := query(table, id, "Type", "integer")
	kind.make_read_only()
	var data := {"id":id, "type":kind}
	for format in ["integer", "float", "string"]:
		var parameters := {}
		for column in 7:
			var name := "param" + str(column + 1)
			var cell := query(table, id, name, format)
			cell.make_read_only()
			parameters[name] = cell
		parameters.make_read_only()
		data[format] = parameters
	var resource_column: String = {4:"param7", 7:"param1", 12:"param2"}.get(int(kind.value) & 255, "")
	if not resource_column.is_empty():
		data.resource = str(data.string[resource_column].value).to_lower()
	data.make_read_only()
	_programs[id] = data
	return data

static func query(table: Dictionary,index: int,column: String,kind: String) -> Dictionary:
	var rows: Array=table.get("orderedRows",[]); var value: Variant=null
	if index>=0 and index<rows.size(): value=Rules.cell(rows[index],column)
	var valid:=value!=null; var text:=str(value) if valid else str(table.get("defaultValue","****"))
	var found:=valid and text not in ["","****"]
	if kind=="string": return {"found":found,"value":"" if text in ["","****"] else text}
	if kind=="integer": return {"found":found,"value":Numbers.parse_integer_prefix(text, not valid)}
	return {"found":found,"value":Phases.f32(Numbers.parse_real_prefix(text))}
static func identity(map: Variant) -> bool:
	if map==null: return true
	if not map is Dictionary or map.get("legacy",false): return false
	var entries: Array=map.get("entries",[]); var keys: Array=map.get("keys",[])
	if entries.is_empty(): return keys.is_empty()
	if entries.size()!=1 or int(entries[0].key)!=0 or keys.size()!=1 or int(keys[0])!=0: return false
	var leaf: Dictionary=entries[0].value
	if leaf.get("identity",false): return true
	var channels: Array=leaf.get("channels",[])
	if channels.size()!=10: return false
	for i in 10:
		if channels[i].value!=(1 if i in [0,1,2,9] else 0) or channels[i].duration!=0: return false
	return true
static func prefix(model: Dictionary,type: int) -> String:
	var name:=str(model.get("loadedName","")).to_lower()
	return name.substr(4) if type==9 else name if type==10 else ""
static func anchor(model: Dictionary,name: String) -> String:
	if model.has("effect"): return name if model.effect.node_for(0, name) != null else "root"
	if name=="root": return name
	if model.has("part_index"): return name if model.part_index.has(name.to_lower()) else "root"
	return name if model.get("parts",[]).any(func(part):return str(part).to_lower()==name.to_lower()) else "root"
# Resolve the original table cells before attaching anything to a target.
# A viewport supplies the actual appearance row without a world object.
static func _select(appearance: int, visual: int, tables: Dictionary, settings: Dictionary) -> Dictionary:
	var table: Dictionary = tables.get("visualeffects", {})
	var integer := func(column): return query(table, visual, column, "integer")
	var string_value:=func(row,column):return str(query(table,row,column,"string").value)
	var orient: Dictionary=integer.call("OrientWithObject")
	var names:=["",string_value.call(visual,"Imp_Impact_Node"),string_value.call(visual,"Imp_HeadCon_Node")]
	for i in [1,2]:
		if str(names[i]).is_empty(): continue
		var low: Dictionary=query(table,visual,"LowQuality","string")
		if int(settings.quality64)==0 and low.found: names[i]=low.value
		if int(settings.violence40)<2:
			low=integer.call("LowViolence")
			if low.found:
				var alternate:=query(table,int(low.value),"Imp_Impact_Node" if i==1 else "Imp_HeadCon_Node","string")
				if i==1 or alternate.found: names[i]=alternate.value
	var size:=3
	if appearance >= 0:
		var category:=query(tables.get("appearance",{}),appearance,"SIZECATEGORY","integer")
		if category.found: size=int(category.value)
	var root_for:=func(row):
		if size>=5: names[0]=string_value.call(row,"Imp_Root_H_Node")
		if size>=4 and str(names[0]).is_empty(): names[0]=string_value.call(row,"Imp_Root_L_Node")
		if size>=1 and str(names[0]).is_empty(): names[0]=string_value.call(row,"Imp_Root_M_Node")
	root_for.call(visual)
	if not str(names[0]).is_empty():
		var low:=query(table,visual,"LowQuality","string")
		if int(settings.quality64)==0 and low.found: names[0]=low.value
		if int(settings.violence40)<2:
			low=integer.call("LowViolence")
			if low.found: root_for.call(int(low.value))
	var programs:=[{"found":false},{"found":false},{"found":false}]
	if str(names[0]).is_empty():
		for i in 3: programs[i]=integer.call(["ProgFX_Impact","ProgFX_Duration","ProgFX_Cessation"][i])
	if visual==999: programs[0]={"found":true,"value":1100}
	return {"names":names, "programs":programs, "orient":int(orient.found and orient.value != 0)}

static func _program_id(cell: Dictionary) -> int:
	return int(cell.value) & 65535 if cell.found else 65535

static func start_sounds(table: Dictionary, visual: int) -> Dictionary:
	return {"SoundImpact":query(table, visual, "SoundImpact", "string"),
		"SoundDuration":query(table, visual, "SoundDuration", "string")}

# Each preview starts at attach, even if another view wears the same row.
# The viewport drives this owner and acknowledges each successful write.
class PreviewPulse extends RefCounted:
	var _program: Dictionary
	var _state: Dictionary
	var _elapsed_ms := 0.0
	var _pending_step := -1

	func _init(program: Dictionary, state: Dictionary) -> void:
		_program = program
		_state = state

	func advance(delta_seconds: float) -> Variant:
		if _pending_step >= 0 or not is_finite(delta_seconds) or delta_seconds < 0.0: return null
		var elapsed := Clock.accumulate_ms(_elapsed_ms, delta_seconds)
		if not is_finite(elapsed): return null
		var step := Clock.whole_step(floorf(elapsed), floorf(_elapsed_ms))
		var result := AlphaProgram.update(_state, _program, step, true)
		if not result.available or result.counter_delta_after_publish == null \
				or result.commands.size() != 1 or result.commands[0].kind != "set_alpha": return null
		var opacity := AlphaProgram.scalar(result.commands[0].alpha_word)
		if not is_finite(opacity): return null
		_elapsed_ms = elapsed
		_state = result.state
		_pending_step = result.counter_delta_after_publish
		return opacity

	func published() -> bool:
		if _pending_step < 0: return false
		var current := AlphaProgram.complete_update(_state, _pending_step)
		if current.is_empty(): return false
		_state = current
		_pending_step = -1
		return true

static func color_targetable(table: Dictionary, appearance: int) -> bool:
	var targetable := query(table, appearance, "Targetable", "integer")
	return targetable.found and int(targetable.value) != 0

class PreviewColor extends RefCounted:
	var _state := Phases.constructor_state()
	var _endpoints: Array[Vector3]
	var _period: int
	var _elapsed_ms := 0.0
	var _pending_step := -1

	func _init(endpoints: Array[Vector3], period: int) -> void:
		_endpoints = endpoints
		_period = period

	func advance(delta_seconds: float) -> Variant:
		if _pending_step >= 0 or not is_finite(delta_seconds) or delta_seconds < 0.0: return null
		var elapsed := Clock.accumulate_ms(_elapsed_ms, delta_seconds)
		if not is_finite(elapsed): return null
		var rgb := ColorProgram.sample(_state, _endpoints[0], _endpoints[1], _period)
		if not rgb.is_finite(): return null
		_pending_step = Clock.whole_step(floorf(elapsed), floorf(_elapsed_ms))
		_elapsed_ms = elapsed
		return rgb

	func published() -> bool:
		if _pending_step < 0: return false
		ColorProgram.complete_update(_state, _pending_step)
		_pending_step = -1
		return true

static func light_fields(state: Dictionary, program: Dictionary) -> void:
	var params: Dictionary = program.get("integer", {})
	state.field110 = int(params.get("param5", {}).get("value", 0))
	state.scope10c = int(params.get("param4", {}).get("value", 0)) & 255
	state.shadow108 = int(int(params.get("param3", {}).get("value", 0)) != 0)

static func _listed_light(program: Dictionary, visual: int, prior: PackedInt32Array) -> Array:
	var model: String = program.resource
	var speed := float(program.float.param2.value)
	if not program.string.param7.found or model.strip_edges().is_empty() or not is_finite(speed) \
			or not program.string.param1.found or str(program.string.param1.value).strip_edges().is_empty() \
			or "." in model or "/" in model or "\\" in model: return []
	var light := {}
	light_fields(light, program)
	# The world camera and controlled actor are not the preview's view.
	# Selected-only lights are discarded by the selector before the gate.
	if int(program.integer.param6.value) != 0 or (light.field110 and not Selection.selected_only(visual)): return []
	var attached := Selection.listed_lights(prior, visual, light.scope10c)
	return [model, program.string.param1.value, speed, CREATURE_ANCHORS[0], CREATURE_LIGHT_HEAD,
		CREATURE_LIGHT_OFFSET.x, CREATURE_LIGHT_OFFSET.y, light.scope10c, attached]

# CX controls whether the preview starts its sounds when the effect is worn.
func preview(appearance: int, visual: int, _mute: bool, tables: Dictionary, settings: Dictionary,
		prior: PackedInt32Array = PackedInt32Array()) -> Variant:
	var table: Dictionary = tables.get("visualeffects", {})
	if visual < 0 or visual >= table.get("orderedRows", []).size() or appearance < 0 \
			or appearance >= tables.get("appearance", {}).get("orderedRows", []).size(): return null
	if prior.size() % 2: return null
	for i in range(0, prior.size(), 2):
		if prior[i] < 0 or prior[i] > 65535 or prior[i] >= table.orderedRows.size() \
				or prior[i + 1] < 0 or prior[i + 1] > 255: return null
	var chosen := _select(appearance, visual, tables, settings)
	var programs: Array = chosen.programs
	if _program_id(programs[0]) != 65535: return -1
	var cessation := _program_id(programs[2])
	var names: Array = chosen.names
	var output := [str(names[0]).to_lower(), str(names[1]).to_lower(), str(names[2]).to_lower(),
		0, 1.0, 0, 1.0, 1.0, 1.0, chosen.orient, "", 0, 0]
	var duration := _program_id(programs[1])
	if duration == 65535:
		if cessation != 65535: return -1
		if names == ["", "", ""]:
			var sounds := start_sounds(table, visual)
			if not sounds.SoundImpact.found and not sounds.SoundDuration.found: return -1
		return output
	var program_table: Dictionary = tables.get("progfx", {})
	if duration >= program_table.get("orderedRows", []).size(): return -1
	var program := _program(program_table, duration)
	if not program.type.found: return -1
	var kind := int(program.type.value) & 255
	if kind == 4:
		# The stock Type 4 stop phase keeps the duration model. CX kills
		# the entire preview set immediately, without playing a stop clip.
		if cessation != 65535:
			if cessation >= program_table.orderedRows.size(): return -1
			var ending := _program(program_table, cessation)
			if not ending.type.found or (int(ending.type.value) & 255) != 4: return -1
		var light := _listed_light(program, visual, prior)
		if light.is_empty(): return -1
		output.append(light)
		return output
	if cessation != 65535: return -1
	if kind == 1:
		var state := ActorProgram.empty()
		ActorProgram.activate(state, program, true)
		var texture: String = state.texture
		if not program.string.param1.found or texture.strip_edges().is_empty() \
				or "." in texture or "/" in texture or "\\" in texture: return -1
		output[10] = texture
		return output
	# A static slot-3 submission has no pulse owner. The two final
	# flags request scene highlight and the creature animation gate.
	if kind == 13:
		output[12] = 1
		return output
	if kind == 3:
		if not color_targetable(tables.appearance, appearance): return -1
		output[5] = 1
		for i in 3:
			var channel: Dictionary = program.float["param" + str(i + 1)]
			if not channel.found or not is_finite(float(channel.value)): return -1
			output[6 + i] = float(channel.value)
		output[11] = 1
		return output
	if kind == 6:
		if not color_targetable(tables.appearance, appearance): return -1
		var period: Dictionary = program.integer.param7
		if not period.found or (int(period.value) & 0xffffffff) == 0: return -1
		for i in 6:
			if not program.float["param" + str(i + 1)].found: return -1
		var endpoints := ColorProgram.endpoints(program)
		if not endpoints[0].is_finite() or not endpoints[1].is_finite(): return -1
		output.append(PreviewColor.new(endpoints, int(period.value)))
		return output
	if kind != 5: return -1
	var parameters := AlphaProgram.duration_parameters(program)
	if parameters.is_empty(): return -1
	var initial := Phases.constructor_state()
	var loaded := AlphaProgram.load_program({"alpha_word":AlphaProgram.word(initial.field100),
		"minimum_word":AlphaProgram.word(initial.field104), "counter_ms":initial.programRemainingCc,
		"phase":initial.alphaPhaseFb}, program)
	if not loaded.available: return -1
	var attached := AlphaProgram.attach(loaded.state, program, true)
	if not attached.available: return -1
	for command in attached.commands:
		match command.kind:
			"set_alpha":
				output[3] = 1
				output[4] = AlphaProgram.scalar(command.alpha_word)
			"set_vector_channel":
				output[5] = 1
				for i in 3: output[6 + i] = AlphaProgram.scalar(command.vector_words[i])
			_: return -1
	if parameters.period != 0: output.append(PreviewPulse.new(program, attached.state))
	return output

func prepare(actor: Dictionary,record: Dictionary,tables: Dictionary,hosts: Dictionary,settings: Dictionary={"quality64":1,"violence40":2}) -> Dictionary:
	failure=""
	var channels: Variant=EffectTransform.root_channels(record.get("networkTransform"))
	if channels==null: failure="Invalid root visual transform"; return {}
	if int(record.get("bodyPart",0))!=0: failure="Native nondefault looping effect body-part routing remains pending"; return {}
	var id:=int(actor.id); var type:=int(actor.objectType)
	if type not in [5,9,10] or not hosts.has(id): failure="Original visual target model is unavailable"; return {}
	var state:=Phases.constructor_state(); var visual:=int(record.visualId)&65535; var table: Dictionary=tables.get("visualeffects",{})
	state.visualF8=visual; state.target54=id; state.source58=int(record.get("sourceId",0x7f000000))
	var integer:=func(column):return query(table,visual,column,"integer")
	var appearance := (int(actor.get("appearance",{}).get("appearance",0)) & 65535) if type == 5 else -1
	var chosen := _select(appearance, visual, tables, settings)
	state.orient120 = chosen.orient
	var names: Array = chosen.names
	var programs: Array = chosen.programs
	var delivery: Dictionary=record.get("delivery",{}); var source_part:=int(delivery.get("sourcePart",0))&255; var target_part:=int(delivery.get("targetPart",0))&255
	var source: Dictionary=hosts.get(int(state.source58),{}); var target: Dictionary=hosts[id]
	var from_type:=int(source.get("type",5)); var from_prefix:=prefix(source,from_type); var to_prefix:=prefix(target,type)
	state.sourceAnchor28=from_prefix+(["_hand","_impact"][source_part] if source_part<2 else "_ground") if from_type==9 else from_prefix+("impc" if source_part<2 else "grnd") if from_type==10 else "handconjure" if source_part==0 else "impact" if source_part==1 else "monster"+str(source_part-2) if source_part<=11 else "root"
	state.targetAnchor38=to_prefix+("_impact" if target_part<2 else "_ground") if type==9 else to_prefix+("impc" if target_part<2 else "grnd") if type==10 else "impact" if target_part<2 else "monster"+str(target_part-2) if target_part<=11 else "root"
	if not source.is_empty(): state.sourceAnchor28=anchor(source,state.sourceAnchor28)
	state.targetAnchor38=anchor(target,state.targetAnchor38)
	state.point48=delivery.get("point",[0,0,0]).map(func(value):return Phases.f32(float(value)))
	state.programsD0=[65535,65535,65535]; state.retiredDc=[1,1,1]; state.durationFc=1 if int(delivery.get("instant",0))==0 else 0
	var resources: Dictionary={}; var model_serial:=0
	for i in 3:
		if i==0 or state.durationFc!=0: state.programsD0[i]=_program_id(programs[i])
		var name:=str(names[i]).to_lower()
		if not name.is_empty():
			model_serial+=1; resources[name]=true; state.models88[i]={"id":model_serial,"resource":name}; state.retiredDc[i]=0
	state.programRemainingCc=1000 if state.programsD0[0]!=65535 else 0 if state.programsD0[1]!=65535 else 1000 if state.programsD0[2]!=65535 else 0
	state.closedEc=1; state.controllers128={"scale":1,"translate":[0,0,0],"rotate":[0,0,0]}
	var definition:={"state":state,"programs":{},"visual":{"integer":{},"float":{},"string":{}},"hosts":{},"resources":resources}
	if not channels.is_empty(): definition.effect_channels=channels
	for program in state.programsD0:
		if int(program)==65535 or definition.programs.has(str(program)): continue
		var data := _program(tables.get("progfx", {}), program)
		# Type 1 uses the target's admitted CX Gob. Type 4 owns its
		# light model in CX. Neither requires a Godot model for that program.
		if settings.get("alloy", false) and (int(data.type.value) & 255) == 1:
			definition.alloy_actor_texture = true
		elif (int(data.type.value) & 255) == 4:
			# A private target has no public scene identity. Never mistake a
			# coincident numeric ID for an admitted actor or prop.
			if int(hosts[id].get("privateToken", 0)) != 0:
				failure="Private visual target has no CX attachment for light program " + str(program)
				return {}
			if not definition.has("alloy_view_programs"): definition.alloy_view_programs = {}
			definition.alloy_view_programs[program] = data
		elif not data.get("resource", "").is_empty(): resources[data.resource]=true
		definition.programs[str(program)]=data
	definition.visual.integer.ShakeType=integer.call("ShakeType")
	for column in ["ShakeDuration","ShakeDelay"]: definition.visual.float[column]=query(table,visual,column,"float")
	definition.visual.string = start_sounds(table, visual)
	for column in ["SoundCessation","Type_FD"]: definition.visual.string[column]=query(table,visual,column,"string")
	for actor_id in [id,int(state.source58)]:
		if hosts.has(actor_id): definition.hosts[str(actor_id)]={"id":actor_id,"type":hosts[actor_id].type,"prefix":prefix(hosts[actor_id],int(hosts[actor_id].type)),"privateToken":int(hosts[actor_id].get("privateToken",0))}
	return definition
