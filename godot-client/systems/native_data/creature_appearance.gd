extends RefCounted
# Native selection from original physical 2DA rows and raw creature replication.
# This prepares names, anchors and colors only; the native model owner consumes
# the plan. No JS-created scene or geometry is part of the contract.
const BODY=["ArmorPart_RFoot","BodyPart_LFoot","BodyPart_RShin","BodyPart_LShin","BodyPart_LThigh","BodyPart_RThigh","BodyPart_Pelvis","BodyPart_Torso","BodyPart_Belt","BodyPart_Neck","BodyPart_RFArm","BodyPart_LFArm","BodyPart_RBicep","BodyPart_LBicep","BodyPart_RShoul","BodyPart_LShoul","BodyPart_RHand","BodyPart_LHand","BodyPart_Robe"]
const MATERIALS=["Leather1","Leather2","Cloth1","Cloth2","Metal1","Metal2"]
const CHANNELS=[6,7,4,5,2,3]
# A world PLT scheme selects a row in the seven-bank master image.
# Each bank reserves 256 rows, even when its TGA fills fewer rows.
const WORLD_BANKS = [0,1,2,3,4,4,5,5,6,6]
const WORN_BANKS = [0,1,2,2,4,4,5,5,6,6]
const Items = preload("res://systems/native_data/item_appearance.gd")
var failure:=""
var warnings: Array=[]
func row(tables: Dictionary, name: String, index: int) -> Dictionary:
	var rows: Array=tables.get(name,{}).get("orderedRows",[])
	return rows[index] if index>=0 and index<rows.size() else {}
func equipped(object: Dictionary, slot: int) -> Dictionary:
	for entry in object.get("appearance",{}).get("equipment",[]):
		if int(entry.get("slot",-1))==slot: return entry
	return {}
func appearance(object: Dictionary) -> Dictionary:
	var armor: Dictionary=equipped(object,2).get("item",{})
	if int(armor.get("modelType",-1))==3:
		return _appearance(object, armor.get("parts",[]), armor.get("colors",[]))
	return _appearance(object, [], [])

func _appearance(object: Dictionary, parts: Array, colors: Array) -> Dictionary:
	var a: Dictionary=object.get("appearance",{})
	if not a.has("appearance"): return {}
	var stats: Dictionary=object.get("replicated",{}).get("stats",{})
	var data:={"Appearance_Type":int(a.appearance),"Appearance_Head":int(a.get("head",0)),"Phenotype":int(a.get("phenotype",0)),"Gender":int(a.get("gender",0)),"Race":int(stats.get("racialType",stats.get("fieldD20",0))),"Color_Skin":int(a.get("skin",0)),"Color_Hair":int(a.get("hair",0)),"Color_Tattoo1":int(a.get("tattoo1",0)),"Color_Tattoo2":int(a.get("tattoo2",0))}
	for part in a.get("bodyParts",[]):
		var index:=int(part.get("index",-1))
		if index>=0 and index<BODY.size(): data[BODY[index]]=int(part.value)
	for index in mini(BODY.size(),parts.size()): data[BODY[index]]=int(parts[index])
	for index in mini(MATERIALS.size(),colors.size()): data["Color_"+MATERIALS[index]]=int(colors[index])
	return data
func number(value: Variant, fallback: float=1.0) -> float:
	var text:=str(value)
	return float(text) if text.is_valid_float() and is_finite(float(text)) else fallback
func append_tail_wings(result: Dictionary, a: Dictionary, original: Dictionary, tables: Dictionary, colors: Array, palette_field: String) -> void:
	for pair in [["fieldAA4","tailmodel","tail",253],["fieldAA8","wingmodel","wings",252]]:
		var id:=int(a.get(pair[0],0))
		if id==0: continue
		var original_part:=row(tables,pair[1],id)
		if original_part.is_empty(): warnings.append("Original "+pair[1]+" row is unavailable: "+str(id)); continue
		var name:=str(original_part.get("MODEL","")).to_lower().left(16)
		if name in ["","****"]: continue
		result.attachments.append({"model":name,"node":pair[2],"optional_appearance_anchor":true,"nativeVisualScope":pair[3],palette_field:colors.duplicate(),"scale":number(original.get("WING_TAIL_SCALE","1")),"pltCandidates":[name]})
func plan(object: Dictionary, tables: Dictionary, render_cloaks: bool=true, master_rows: bool=false) -> Dictionary:
	var armor: Dictionary=equipped(object,2).get("item",{})
	return _plan(object, tables, render_cloaks, master_rows, appearance(object), armor.get("partColors",[]))

func _plan(object: Dictionary, tables: Dictionary, render_cloaks: bool, master_rows: bool,
		data: Dictionary, per_part: Array, body_only := false, cloak_override := -1,
		override_colors: Array = []) -> Dictionary:
	failure=""; warnings=[]
	if data.is_empty(): failure="Raw creature appearance is unavailable"; return {}
	var original:=row(tables,"appearance",int(data.Appearance_Type)); var race:=str(original.get("RACE","")).to_lower()
	if original.is_empty() or race.is_empty() or race=="****": failure="Original creature appearance row is unavailable"; return {}
	var palette_field := "plt_rows" if master_rows else "paletteColors"
	var colors: Array[int] = []
	var worn: Array[int] = []
	for name in ["Skin","Hair","Metal1","Metal2","Cloth1","Cloth2","Leather1","Leather2","Tattoo1","Tattoo2"]:
		var layer := colors.size()
		var value := int(data.get("Color_"+name,0))
		if master_rows and (value < 0 or value > 255):
			failure = "Invalid creature palette index for " + name
			return {}
		colors.append(WORLD_BANKS[layer] * 256 + value if master_rows else value)
		worn.append(WORN_BANKS[layer] * 256 + value if master_rows else value)
	var result:={"model":race,"parts":[],palette_field:colors,"attachments":[]}
	if object.has("id"): result.sourceIndex = int(object.id)
	var a: Dictionary=object.appearance
	if str(original.get("MODELTYPE",""))!="P":
		if not body_only: append_tail_wings(result,a,original,tables,colors,palette_field)
		return result
	var gender:=str(row(tables,"gender",int(data.Gender)).get("GENDER","")).to_lower()
	if gender.is_empty() or gender=="****" or row(tables,"racialtypes",int(data.Race)).is_empty(): failure="Original creature race/gender rules are unavailable"; return {}
	var pheno:=str(row(tables,"phenotype",int(data.Phenotype)).get("DefaultPhenoType",str(data.Phenotype)))
	var prefix:="p"+gender+race
	result.model=prefix+str(data.Phenotype); result.fallbackModel=prefix+pheno
	if equipped(object,1).is_empty() and int(data.Appearance_Head)>0:
		var suffix:="_head"+str(data.Appearance_Head).pad_zeros(3)
		var head_palettes: Array=[]
		for name in [result.model+suffix,result.fallbackModel+suffix,"p"+gender+"h"+str(data.Phenotype)+suffix,"p"+gender+"h"+pheno+suffix]:
			if not head_palettes.has(name): head_palettes.append(name)
		result.parts.append({"model":result.model+suffix,"fallbackModel":result.fallbackModel+suffix,"pltCandidates":head_palettes,"node":"head_g","nativeVisualScope":254,palette_field:colors.duplicate()})
	var robe:=int(data.get("BodyPart_Robe",0))
	# CreateBodyParts applies appearance.2da ENVMAP to the modular body before loading its parts.
	var body_environment:=str(original.get("ENVMAP","")).strip_edges().to_lower().left(16)
	for index in BODY.size():
		var id:=int(data.get(BODY[index],0))
		if index==18:
			if id<=2: continue
		elif robe>2:
			var columns: Array=tables.get("parts_robe",{}).get("columns",[])
			var hide: Variant=row(tables,"parts_robe",robe).get(columns[index+2]) if columns.size()>index+2 else null
			if hide==null or not str(hide).is_valid_int() or int(hide)==1: continue
		if id==0: continue
		var capart:=row(tables,"capart",index); var name:=str(capart.get("MDLNAME","")); var anchor:=str(capart.get("NODENAME",""))
		if name in ["","****"] or anchor in ["","****"]: failure="Original CAPart model/anchor is unavailable: "+str(index); return {}
		var suffix:="_"+name.to_lower()+str(id).pad_zeros(3); var palette:=worn.duplicate()
		if index<per_part.size() and per_part[index] is Array:
			for channel in mini(CHANNELS.size(),per_part[index].size()):
				var value:=int(per_part[index][channel])
				if value == 255: continue # Only part overrides reserve 255 for inheritance.
				if master_rows and (value < 0 or value > 255):
					failure = "Invalid body part palette index"
					return {}
				var layer: int = CHANNELS[channel]
				palette[layer] = WORN_BANKS[layer] * 256 + value if master_rows else value
		var part:={"model":(str(result.model)+suffix).left(16),"fallbackModel":(str(result.fallbackModel)+suffix).left(16),"pltCandidates":candidates(result.model,result.fallbackModel,gender,pheno,suffix),"node":null if index==18 else anchor,"partIndex":index,palette_field:palette}
		if not master_rows: part.metalPalette = "pal_armor01"
		if index==18: part.nativeVisualScope=18
		if body_environment not in ["","****","null"]:
			part.reflectionAlpha=true
			part.reflectionMap=body_environment
		result.parts.append(part)
	if body_only: return result
	var cloak_index := cloak_override
	var item_colors := override_colors
	if render_cloaks and cloak_index < 0:
		var cloak: Dictionary = equipped(object, 64).get("item", {})
		var cloak_parts: Array = cloak.get("parts", [])
		if not cloak_parts.is_empty(): cloak_index = int(cloak_parts[0])
		item_colors = cloak.get("colors", [])
	var cloak_row := row(tables, "cloakmodel", cloak_index) if render_cloaks and cloak_index >= 0 else {}
	var cloak_model:=int(cloak_row.get("MODEL",0))
	if cloak_model>0:
		var cloak_suffix:="_cloak_"+str(cloak_model).pad_zeros(3)
		var cloak_texture:=int(cloak_row.get("TEXTURE",0))
		var cloak_palette:=worn.duplicate()
		if item_colors.size()==6:
			for channel in MATERIALS.size():
				var layer: int = CHANNELS[channel]
				var value := int(item_colors[channel])
				if master_rows and (value < 0 or value > 255):
					failure = "Invalid cloak palette index"
					return {}
				cloak_palette[layer] = WORN_BANKS[layer] * 256 + value if master_rows else value
		# Stock passes DEFAULT when ENVMAP is missing. The literal NULL clears it.
		var environment_map:=str(cloak_row.get("ENVMAP","default")).strip_edges().to_lower().left(16)
		if environment_map in ["","****"]: environment_map="default"
		var hidden_scopes: Array[int]=[]
		for rule in [["HIDESHOR",14],["HIDESHOL",15],["HIDEWING",252],["HIDETAIL",253]]:
			if int(number(cloak_row.get(rule[0],"0"),0))!=0: hidden_scopes.append(rule[1])
		var cloak_piece := {"model":(str(result.model)+cloak_suffix).left(16),"fallbackModel":(str(result.fallbackModel)+cloak_suffix).left(16),"node":"","nativeVisualScope":243,palette_field:cloak_palette,"reflectionAlpha":environment_map!="null","reflectionMap":environment_map,"pltCandidates":["cloak_"+str(cloak_texture).pad_zeros(3)] if cloak_texture>0 else [],"hiddenScopes":hidden_scopes}
		if not master_rows: cloak_piece.metalPalette = "pal_armor01"
		result.attachments.append(cloak_piece)
	append_tail_wings(result,a,original,tables,colors,palette_field)
	return result
func candidates(primary: String, fallback: String, gender: String, pheno: String, suffix: String) -> Array:
	var output: Array=[]
	for name in [primary+suffix,fallback+suffix,"p"+gender+"h"+pheno+suffix,"pmh0"+suffix]:
		var bounded: String=name.left(16)
		if not output.has(bounded): output.append(bounded)
	return output

# Physical names and anchor rules are shared by world bodies and the private
# character creation draft. The draft has no world ID or gameplay rig.
static func body_pieces(body: Dictionary, native_materials: bool) -> Array:
	var root := {"model":body.model,"fallbackModel":body.get("fallbackModel",""),"anchor":"","follow":true}
	if native_materials: root.plt_rows = body.plt_rows
	var pieces := [root]
	for part in body.parts:
		var piece: Dictionary = part.duplicate()
		piece.anchor = part.get("node","") if part.get("node") != null else ""
		piece.follow = int(part.get("partIndex",-1)) == 18
		if native_materials and not str(piece.anchor).is_empty(): piece.graft = true
		pieces.append(piece)
	return pieces

# A missing cloak must leave both the body and the optional attachments intact.
func append_attachments(body: Dictionary, pieces: Array, catalog, native_materials: bool) -> Array:
	var hidden: Array = []
	for part: Dictionary in body.attachments:
		var piece := part.duplicate()
		piece.anchor = part.node
		piece.follow = true
		if int(piece.get("nativeVisualScope", -1)) == 243:
			if available_model(piece, catalog, native_materials).is_empty():
				warnings.append("Original worn-cloak model is unavailable: " + str(piece.model))
				continue
			hidden = piece.hiddenScopes
		pieces.append(piece)
	return hidden

# NuiModelTarget.Blank supplies only an appearance row. No creature, equipment
# or body parts are implied. _appearance reads the other fields as zero.
static func blank_appearance(appearance_id: int) -> Dictionary:
	return {"appearance":{"appearance":appearance_id}}

# CX chose the overrides. Only a live wearer has an existing admission.
func armored_models(wearer: Variant, tables: Dictionary, catalog, admitted: Array,
		armor_parts: PackedInt32Array, armor_colors: PackedInt32Array, part_colors: PackedInt32Array,
		cloak_row := -1, cloak_colors := PackedInt32Array(), render_cloaks := true, appearance_id := -1) -> Array:
	failure = ""
	warnings = []
	var chest := not armor_parts.is_empty()
	var cloak := cloak_row >= 0
	var blank: bool = wearer == null
	if blank:
		if appearance_id < 0 or appearance_id > 0xffff or not admitted.is_empty():
			failure = "Invalid blank appearance source"
			return []
	elif not wearer is Dictionary or not wearer.has("id") or admitted.is_empty() or (not chest and not cloak) \
			or (appearance_id >= 0 and wearer.get("appearance", {}).get("appearance") != appearance_id):
		failure = "Invalid armor wearer"
		return []
	var object: Dictionary = blank_appearance(appearance_id) if blank else wearer
	if not is_instance_valid(catalog) \
			or armor_parts.size() != (BODY.size() if chest else 0) or armor_colors.size() != (MATERIALS.size() if chest else 0) \
			or part_colors.size() != (BODY.size() * CHANNELS.size() if chest else 0) \
			or cloak_row < -1 or cloak_row > 0xffff or cloak_colors.size() != (MATERIALS.size() if cloak else 0):
		failure = "Incomplete native dressing inputs"
		return []
	for value in armor_parts:
		if value < 0 or value > 0xffff:
			failure = "Invalid armor part number"
			return []
	for value in part_colors:
		if value < 0 or value > 0xff:
			failure = "Invalid armor part color"
			return []
	var per_part: Array = []
	var data: Dictionary
	if chest:
		for index in BODY.size():
			var offset := index * CHANNELS.size()
			per_part.append(Array(part_colors.slice(offset, offset + CHANNELS.size())))
		data = _appearance(object, Array(armor_parts), Array(armor_colors))
	else:
		data = appearance(object)
		per_part = equipped(object, 2).get("item", {}).get("partColors", [])
	var body := _plan(object, tables, render_cloaks, true, data, per_part, not cloak, cloak_row, Array(cloak_colors))
	if body.is_empty(): return []

	# A new cloak can uncover parts omitted from the admitted world outfit.
	var inputs := body_pieces(body, true)
	var hidden: Array = []
	if cloak:
		hidden = append_attachments(body, inputs, catalog, true)
	else:
		for piece: Dictionary in admitted:
			if piece.has("hiddenScopes"): hidden = piece.hiddenScopes
	var pieces: Array = []
	var by_part := {}
	var parents := {}
	for piece: Dictionary in inputs:
		if int(piece.get("partIndex", piece.get("nativeVisualScope", -1))) in hidden: continue
		# The blank root must be the authored model, as in blank_body.
		var model := available_model(piece, catalog, true, not blank or not pieces.is_empty())
		if model.is_empty():
			if optional_body_part(piece):
				warnings.append("Original creature body part and fallback are absent: " + str(piece.model))
				continue
			failure = "Unavailable worn model " + str(piece.model)
			return []
		var index := pieces.size()
		if piece.has("partIndex"):
			by_part[piece.partIndex] = index
		elif not blank and not piece.has("hiddenScopes") and not piece.get("optional_appearance_anchor", false):
			# Root and any bare head precede all modular parts. Both use
			# the new master palette but must match the current wearer.
			if index >= admitted.size() or admitted[index].model != model or admitted[index].anchor != piece.anchor:
				failure = "Changed armor wearer"
				return []
			parents[index] = index
		piece.model = model
		select_bitmap(piece, catalog)
		piece.parent_model = -1 if index == 0 else 0
		pieces.append(piece)

	# The actor already resolved physical attachment ownership, including
	# nested wings/tail anchors and the secondary models of a held bow.
	for index in admitted.size():
		if parents.has(index): continue
		var source: Dictionary = admitted[index]
		if source.has("partIndex"):
			if by_part.has(source.partIndex): parents[index] = by_part[source.partIndex]
			continue
		if cloak and (source.has("hiddenScopes") or source.get("optional_appearance_anchor", false)): continue
		var parent: int = source.get("parent_model", -1)
		if not parents.has(parent):
			if source.get("optional_appearance_anchor", false): continue
			failure = "Missing attachment parent after armor change"
			return []
		var kept := source.duplicate()
		kept.parent_model = parents[parent]
		parents[index] = pieces.size()
		pieces.append(kept)
	return pieces

# A blank appearance has only its row. The normal planner supplies the
# zero-valued fields. The caller can own exactly one model and no attachments.
func blank_body(appearance_id: int, tables: Dictionary, catalog) -> String:
	var body := plan(blank_appearance(appearance_id), tables, false, true)
	if body.is_empty(): return ""
	var pieces := body_pieces(body, true)
	if pieces.size() != 1 or not body.attachments.is_empty() or not warnings.is_empty():
		failure = "Blank appearance requires additional pieces"
		return ""
	return available_model(pieces[0], catalog, true, false)

# Missing modular meshes leave the rest of a wearable body usable.
# The robe, skeleton, head and other attachments have their own rules.
static func optional_body_part(piece: Dictionary) -> bool:
	var index := int(piece.get("partIndex", -1))
	return index >= 0 and index < 18

static func available_model(piece: Dictionary, catalog, native_materials: bool, allow_fallback := true) -> String:
	var name := str(piece.model)
	if not Items.model_available(catalog, name, native_materials):
		if not allow_fallback: return ""
		name = str(piece.get("fallbackModel", ""))
		if name.is_empty() or not Items.model_available(catalog, name, native_materials): return ""
	return name

static func select_bitmap(piece: Dictionary, catalog) -> void:
	piece.bitmap = ""
	piece.is_plt = false
	for candidate: String in piece.get("pltCandidates", []):
		if not catalog.has_resource(candidate, 6): continue
		# Worn body and cloak replacement may use an ordinary image with
		# the same name. The catalog chooses its actual format.
		var worn: bool = piece.has("partIndex") or int(piece.get("nativeVisualScope",-1)) == 243
		piece.bitmap = candidate
		piece.is_plt = not worn or catalog.raster_type(candidate) == 0
		break
