extends RefCounted
# Stock programmed effects: 0x14096b630, 0x140970070, 0x14096a2eb and
# ApplyChunk 0x1409693d0. This holds local visual state only.
const DUMMY_MODEL := "c_dummy"
const COLORS := {"R":[121,122],"G":[123,124],"Y":[125,126],"W":[236,236]}

static func empty() -> Dictionary:
	return {"programs":[],"rows":{},"texture":"","parameter2":"","chunk_regular":0,"chunk_small":0}

static func activate(state: Dictionary,program: Dictionary,creature: bool) -> void:
	var id := int(program.id)
	state.texture=field(program,"string","param1","")
	if not state.programs.has(id): state.programs.append(id)
	state.rows[id]=program
	if creature:
		state.parameter2=field(program,"string","param2","")
		state.chunk_regular=field(program,"integer","param3",0)
		state.chunk_small=field(program,"integer","param4",0)

static func deactivate(state: Dictionary,id: int) -> int:
	# The stop function restores texture and replays the last remaining
	# program. Without another program it leaves the stored creature fields.
	state.texture=""
	state.programs.erase(id)
	state.rows.erase(id)
	return int(state.programs.back()) if not state.programs.is_empty() else 0

static func unload_admitted(violence: int,creature: bool,state: Dictionary) -> bool:
	return violence>=2 or (creature and int(state.get("chunk_regular",0))!=0)

static func chunk_visual(violence: int,within_area: bool,creature: bool,size: int,blood: String,state: Dictionary) -> int:
	if not within_area or not creature or not unload_admitted(violence,true,state) or size==5: return -1
	var small := size<3
	var override := int(state.get("chunk_small" if small else "chunk_regular",0))
	if override!=0: return override&65535
	if blood.is_empty() or not COLORS.has(blood[0]): return -1
	return int(COLORS[blood[0]][0 if small else 1])

static func field(program: Dictionary,kind: String,name: String,fallback: Variant) -> Variant:
	return program.get(kind,{}).get(name,{}).get("value",fallback)
