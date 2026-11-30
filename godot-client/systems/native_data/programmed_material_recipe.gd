extends RefCounted
# SharedMaterial::ParseField on the installed Windows build (0x1400849a0).
const HINTS := {"normalandspecmapped":2,"normaltangents":3,"none":1}
const BOOLEAN := {"true":true,"false":false,"1":true,"0":false}

static func parse(text: String) -> Dictionary:
	var recipe := {"textures":{},"render_hint":0,"transparency":false,"twosided":false,"volumetric":false,"sample_framebuffer":0,"custom_program":{},"parameters":[]}
	for row in text.split("\n"):
		var fields:=row.strip_edges().replace("\t"," ").split(" ",false)
		if fields.size()<2: continue
		var key:=fields[0].to_lower()
		var value:=fields[1].to_lower()
		if key=="bitmap": key="texture0"
		if key.begins_with("texture") and key.substr(7) in ["0","1","2","3","4","5","6","7","8","9","10"]:
			recipe.textures[int(key.substr(7))]=value
			continue
		match key:
			"renderhint":
				recipe.render_hint=HINTS.get(value,0)
			"transparency","twosided","volumetric":
				if BOOLEAN.has(value): recipe[key]=BOOLEAN[value]
			"sample_framebuffer":
				if value.is_valid_int(): recipe.sample_framebuffer=int(value)
			"customshadervs","customshaderfs","customshadergs":
				recipe.custom_program[key]=value
			"parameter":
				recipe.parameters.append(fields.slice(1))
	return recipe

static func unavailable(recipe: Dictionary) -> String:
	if recipe.volumetric: return "Volumetric draw pass"
	if int(recipe.sample_framebuffer)!=0: return "Framebuffer sampling pass"
	if not recipe.custom_program.is_empty() or not recipe.parameters.is_empty(): return "Stock custom shader/parameter program"
	for slot: int in recipe.textures:
		if slot!=0 and recipe.textures[slot]!="null": return "Mapped texture slot %d"%slot
	return ""
