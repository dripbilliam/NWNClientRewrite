extends RefCounted
# Original CreateItem world-resource rules; used for ground and held/worn items.
var failure:=""
func row(tables: Dictionary,name: String,index: int) -> Dictionary:
	var rows: Array=tables.get(name,{}).get("orderedRows",[])
	return rows[index] if index>=0 and index<rows.size() else {}
func resource_ref(model_type: int,item_class: String,part: int,number: int) -> String:
	var signed: int=(number&65535)-65536 if (number&32768)!=0 else number&65535
	var model:="-"+str(-signed).pad_zeros(2) if signed<0 else str(signed).pad_zeros(3)
	var suffix:="_"+"BMT"[part] if model_type==2 and part>=0 and part<3 else ""
	return (item_class+suffix+"_"+model).left(16).to_lower()

static func model_type_of(original: Dictionary) -> int:
	var value := str(original.get("ModelType", ""))
	return (int(value) & 255) if value.is_valid_int() else -1

# World item dyes use independent metal banks. Icon recipes are separate.
static func master_palette_rows(type: int, colors: Array) -> Array:
	if type not in [1, 3]: return []
	return [0, 256, 512 + int(colors[4]), 768 + int(colors[5]), 1024 + int(colors[2]),
		1024 + int(colors[3]), 1280 + int(colors[0]), 1280 + int(colors[1]), 1536, 1536]

func special_ground_model(type: int, base_item: int, parts: Array, tables: Dictionary, require_row := false) -> String:
	if type == 1 and base_item == 80: return "gi_cloak01"
	if type != 3: return ""
	var chest := row(tables, "parts_chest", int(parts[7]))
	if require_row and chest.is_empty(): return ""
	var text := str(chest.get("ACBonus", "0"))
	var ac := float(text) if text.is_valid_float() else 0.0
	var lower := floori(ac)
	var rounded := ceili(ac) if ac - lower >= 0.5 else lower
	return "gi_armor01" if rounded < 2 else ("gi_armor04" if rounded < 4 else ("gi_armor03" if rounded < 6 else "gi_armor02"))

func plan(item: Dictionary,tables: Dictionary,master_rows: bool=false) -> Dictionary:
	failure=""
	if not item.has("baseItem"): failure="Original item appearance is absent"; return {}
	var original:=row(tables,"baseitems",int(item.baseItem)); var type:=model_type_of(original)
	if type < 0: failure="Original base-item model type is absent"; return {}
	var parts: Array=item.get("parts",[]); var count:=19 if type==3 else (3 if type==2 else 1)
	if parts.size()<count: failure="Original item model parts are incomplete"; return {}
	var palette: Variant=null
	var palette_field := "plt_rows" if master_rows else "palette"
	if type in [1,3]:
		var colors: Array=item.get("colors",[])
		if colors.size()!=6: failure="Original item material colors are incomplete"; return {}
		if master_rows:
			for value in colors:
				if int(value) < 0 or int(value) > 255:
					failure = "Invalid item palette index"
					return {}
			palette = master_palette_rows(type, colors)
		else:
			palette=[0,0,colors[4],colors[5],colors[2],colors[3],colors[0],colors[1],0,0]
	var special := special_ground_model(type, int(item.baseItem), parts, tables)
	if type==3:
		return {"modelType":type,palette_field:palette,"defaultAnimation":false,"models":[{"primary":special,"fallback":null,"probe":false,"selector":255}]}
	if type not in [0,1,2]: failure="Original item model type is unsupported: "+str(type); return {}
	var prefix:=str(original.get("ItemClass","")); var fallback:=str(original.get("DefaultModel","")); var models: Array=[]
	if prefix in ["","****"]: failure="Original item model class is absent"; return {}
	for part in (3 if type==2 else 1):
		models.append({"primary":special if not special.is_empty() else resource_ref(type,prefix,part,int(parts[part])),"fallback":fallback,"probe":true,"selector":255-part})
	return {"modelType":type,palette_field:palette,"defaultAnimation":true,"models":models}
# A CX-owned piece can be named by its LOD file alone. Presence decides
# the appearance choice, then CX identifies the primary for gameplay.
static func model_available(catalog, name: String, alloy: bool) -> bool:
	return catalog.has_resource(name, 2002) or (alloy and catalog.has_resource(name, 2078))

func select(plan_data: Dictionary,catalog,alloy: bool = false) -> Array:
	var output: Array=[]
	for model in plan_data.get("models",[]):
		var name:=str(model.primary); var used_fallback:=false
		if model.probe and not model_available(catalog,name,alloy):
			name=str(model.get("fallback","")); used_fallback=true
			if name.is_empty() or not model_available(catalog,name,alloy): failure="Original item model and fallback are absent: "+str(model.primary); return []
		output.append({"name":name.to_lower(),"selector":model.selector,"fallback":used_fallback})
	return output
