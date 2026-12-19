extends RefCounted
# Original ARE + SET data only. No scene construction or JS-produced manifest.
const Gff = preload("res://systems/native_data/gff_document.gd")
const Binary = preload("res://systems/native_data/binary_data.gd")
const Cache = preload("res://systems/native_data/prepared_cache.gd")
const Grass = preload("res://systems/native_data/tileset_grass.gd")
const TwoDA = preload("res://systems/native_data/two_da.gd")
const MAX_TILES := 65536
const LIGHT_FIELDS := {
	"main1":["Tile_MainLight1","28"], "main2":["Tile_MainLight2","29"],
	"source1":["Tile_SrcLight1","2a"], "source2":["Tile_SrcLight2","2b"]
}
var failure := ""
func reject(message: String) -> Dictionary:
	failure = message; return {}
func whole(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value)) and float(value) >= minimum and float(value) <= maximum

# Both clients consume the physical LightColor row. Use the first matching
# column and the 2DA default for a missing row, exactly as at area admission.
static func tile_main_colors(indices: Array, table: Dictionary) -> Array:
	var result := []
	var rows: Array = table.get("orderedRows", [])
	for index in indices:
		var row: Dictionary = rows[index] if index < rows.size() else {}
		var rgb := []
		for column in ["RED", "GREEN", "BLUE"]:
			var selected := ""
			for key in table.get("columns", []):
				if str(key).to_upper() == column:
					selected = str(key)
					break
			var value := str(table.get("defaultValue", "****")) if row.is_empty() or selected.is_empty() else str(row.get(selected, "****"))
			rgb.append(PackedFloat32Array([value.to_float()])[0])
		result.append(rgb)
	return result

# Validate the complete update before touching any tile. Later writes to one
# slot leave the other three intact, including earlier writes in this batch.
func tile_light_changes(area: Dictionary, changes: Array) -> Dictionary:
	failure = ""
	var edits := {}
	for change in changes:
		if not change is Dictionary or change.size() <= 2 or not whole(change.get("x"), 0, area.width - 1) \
				or not whole(change.get("y"), 0, area.height - 1):
			return reject("Invalid tile light coordinates or empty change")
		var index := int(change.y) * int(area.width) + int(change.x)
		if not edits.has(index): edits[index] = {}
		for key in change:
			if not key is String: return reject("Invalid tile light field name")
			if key == "x" or key == "y": continue
			if not LIGHT_FIELDS.has(key) or not whole(change[key], 0, 255):
				return reject("Invalid tile light field at tile " + str(index))
			edits[index][key] = int(change[key])
	return edits

static func set_tile_lights(tile: Dictionary, changes: Dictionary) -> void:
	var fields: Dictionary = tile.fields
	for key in changes:
		var names: Array = LIGHT_FIELDS[key]
		var value: int = changes[key]
		var slot := 0 if key in ["main1", "source1"] else 1
		var source: bool = key in ["source1", "source2"]
		if source: tile.source_lights[slot] = value
		else: tile.main_lights[slot] = value
		if fields.has("wire_fields"): fields.wire_fields[names[1]] = value
		# A serialized ARE stores source colors one-based. The server has
		# already consumed that bias before writing 2a/2b.
		if not source or not fields.has("wire_fields"):
			fields[names[0]] = ((value + 1) & 255) if source else value

func parse_set(text: String) -> Dictionary:
	failure = ""
	var sections := {}; var section := ""
	var grass_fields := {}
	var env_map := ""
	var read_general := false
	var read_grass := false
	var seen_grass := false
	for source_line in text.replace("\r", "").split("\n"):
		var line := source_line.strip_edges()
		if line.is_empty() or line.begins_with(";"): continue
		if line.begins_with("[") and line.ends_with("]"):
			var section_name := line.substr(1,line.length()-2)
			section = section_name.to_upper()
			# CResSET looks up the first exact section and entry name.
			read_general = section == "GENERAL" and not sections.has(section)
			read_grass = section_name == "GRASS" and not seen_grass
			seen_grass = seen_grass or read_grass
			if not sections.has(section): sections[section] = {}
			continue
		var split := line.find("=")
		if split > 0 and not section.is_empty():
			var key := line.left(split).strip_edges()
			var value := line.substr(split+1).strip_edges()
			sections[section][key] = value
			# Preserve the first SET input, including empty names. Only CX
			# decides which texture to acquire and what to do on a miss.
			if read_general and key.nocasecmp_to("EnvMap") == 0:
				env_map = value
				read_general = false
			if read_grass and not grass_fields.has(key):
				grass_fields[key] = value
	var count_text := str(sections.get("TILES",{}).get("Count",""))
	if not count_text.is_valid_int() or not whole(count_text.to_int(),1,MAX_TILES): return reject("Invalid SET tile count")
	var transition_text := str(sections.get("GENERAL",{}).get("Transition","1"))
	if not transition_text.is_valid_float() or not is_finite(transition_text.to_float()) or transition_text.to_float()<0: return reject("Invalid SET height transition")
	var tiles: Array = []
	for index in count_text.to_int():
		var row: Dictionary = sections.get("TILE"+str(index),{})
		tiles.append({"model":str(row.get("Model","")).to_lower(),"fields":row.duplicate(true)})
	return {"transition":transition_text.to_float(),"tiles":tiles,"sections":sections,"env_map":env_map,"grass":Grass.tileset_default(grass_fields)}
func compose(area: Dictionary, tileset: Dictionary, signed_heights: bool=false, network_area: Dictionary={}) -> Dictionary:
	failure = ""
	if not whole(area.get("Width"),1,MAX_TILES) or not whole(area.get("Height"),1,MAX_TILES): return reject("Invalid ARE dimensions")
	var width := int(area.Width); var height := int(area.Height)
	if width*height > MAX_TILES: return reject("ARE tile count exceeds supported bound")
	if not area.get("Tile_List") is Array or area.Tile_List.size()!=width*height: return reject("ARE tile list differs from dimensions")
	var tiles: Array = []; var models := {}
	for index in area.Tile_List.size():
		var source: Variant = area.Tile_List[index]
		if not source is Dictionary or not whole(source.get("Tile_ID"),0,tileset.tiles.size()-1): return reject("ARE tile ID is outside SET")
		if not whole(source.get("Tile_Orientation",0),0,3): return reject("Invalid ARE tile orientation")
		if not whole(source.get("Tile_Height",0),-2147483648 if signed_heights else 0,2147483647): return reject("Invalid ARE tile height")
		var received: bool = source.has("wire_fields")
		var raw: Dictionary = source.wire_fields if received else source
		for key in LIGHT_FIELDS:
			var field: String = LIGHT_FIELDS[key][1 if received else 0]
			if not whole(raw.get(field, 0), 0, 255): return reject("Invalid tile light byte " + field + " at tile " + str(index))
		var source_lights := [int(raw.get("2a", 0)), int(raw.get("2b", 0))] if received else [
			(int(raw.get("Tile_SrcLight1", 1)) - 1) & 255, (int(raw.get("Tile_SrcLight2", 1)) - 1) & 255]
		var model := str(tileset.tiles[int(source.Tile_ID)].model)
		if model.is_empty() or model=="****": return reject("SET tile has no model")
		var orientation := int(source.get("Tile_Orientation",0)); var elevation := int(source.get("Tile_Height",0))
		# Same source tile center and quarter-turn basis as the original-data path.
		var tile := {"index":index,"tile_id":int(source.Tile_ID),"model":model,"orientation":orientation,"height":elevation,"position":Vector3((index%width)*10+5,elevation*float(tileset.transition),-(floori(float(index)/width)*10+5)),"rotation_y":orientation*PI/2,
			"main_lights":[int(source.get("Tile_MainLight1",0)),int(source.get("Tile_MainLight2",0))],
			"source_lights":source_lights,"fields":source}
		tiles.append(tile)
		if not models.has(model): models[model] = []
		models[model].append(index)
	var grass_materials := Grass.area_materials(tileset.get("grass", {}), area, network_area)
	return {"width":width,"height":height,"tiles":tiles,"models":models,"transition":tileset.transition,"area":area,"tileset":tileset,"grass_materials":grass_materials,"scope":"Native terrain definition; replicated actors, behavior, lighting and tile animation still separate"}
func load_original(catalog, name: String, alloy_tile_inputs: bool = false) -> Dictionary:
	failure = ""
	var bytes: PackedByteArray = catalog.get_resource(name,2012)
	if not catalog.failure.is_empty(): return reject(catalog.failure)
	var parser := Gff.new(); var document := parser.parse(bytes,"ARE ")
	if not parser.failure.is_empty(): return reject(parser.failure)
	var set_name := str(document.root.get("Tileset","")).to_lower()
	if set_name.is_empty() or set_name=="****": return reject("ARE has no tileset")
	var set_bytes: PackedByteArray = catalog.get_resource(set_name,2013)
	if not catalog.failure.is_empty(): return reject(catalog.failure)
	var tileset := parse_set(Binary.new(set_bytes).text(0,set_bytes.size()))
	if not failure.is_empty(): return {}
	var definition := compose(document.root,tileset)
	if not failure.is_empty(): return {}
	if alloy_tile_inputs and not _alloy_tile_inputs(catalog, definition.tiles, true): return {}
	definition.merge({"name":name.to_lower(),"tileset_name":set_name,"are_sha256":Cache.digest(bytes),"set_sha256":Cache.digest(set_bytes)})
	return definition
# The server sends zero-based replacement rows. An original ARE uses a
# one-based byte with 1 as the default, including wraparound for explicit 0.
func _alloy_tile_inputs(catalog, tiles: Array, original: bool = false) -> bool:
	var raw: PackedByteArray = catalog.get_resource("replacetexture", 2017)
	if not catalog.failure.is_empty():
		failure = catalog.failure
		return false
	var parser := TwoDA.new()
	var table := parser.parse_reference(Binary.new(raw).text(0, raw.size()), true)
	if not parser.failure.is_empty():
		failure = "replacetexture.2da " + parser.failure
		return false
	var column := -1
	for i in table.columns.size():
		if str(table.columns[i]).to_upper() == "TEXTURENAME":
			column = i
			break
	var loops := ["Tile_AnimLoop1", "Tile_AnimLoop2", "Tile_AnimLoop3"] if original else ["2d", "2e", "2f"]
	for tile in tiles:
		var fields: Dictionary = tile.fields if original else tile.fields.wire_fields
		for field in loops:
			if not whole(fields.get(field, 0), 0, 255):
				failure = "Invalid animation loop byte for tile " + str(tile.index)
				return false
		var row: Variant = fields.get("Tile_ReplaceTex", 1) if original else fields.get("2c", 0)
		if not whole(row, 0, 255):
			failure = "Invalid replacement texture row for tile " + str(tile.index)
			return false
		if original: row = (int(row) - 1) & 255
		var texture: String = table.defaultValue
		if column >= 0 and int(row) < table.orderedCells.size():
			texture = table.orderedCells[int(row)][column]
		tile.replacement_texture = texture.to_lower()
	return true

func load_network(catalog, state: Dictionary, alloy_tile_inputs: bool = false) -> Dictionary:
	failure=""
	var set_name:=str(state.get("tileset","")).to_lower()
	if set_name.is_empty() or not state.get("tiles") is Array: return reject("Raw area packet lacks tileset/tiles")
	var root_data: Dictionary={"Width":state.get("width"),"Height":state.get("height"),"Tile_List":[]}
	for tile in state.tiles:
		if not tile is Dictionary or not tile.get("fields") is Dictionary: return reject("Invalid raw tile packet")
		root_data.Tile_List.append({"Tile_ID":tile.fields.get("14"),"Tile_Height":tile.fields.get("18"),"Tile_Orientation":tile.fields.get("24"),"Tile_MainLight1":tile.fields.get("28",0),"Tile_MainLight2":tile.fields.get("29",0),"wire_fields":tile.fields})
	var raw: PackedByteArray=catalog.get_resource(set_name,2013)
	if not catalog.failure.is_empty(): return reject(catalog.failure)
	var tileset:=parse_set(Binary.new(raw).text(0,raw.size()))
	if not failure.is_empty(): return {}
	var definition:=compose(root_data,tileset,true,state)
	if not failure.is_empty(): return {}
	if alloy_tile_inputs and not _alloy_tile_inputs(catalog, definition.tiles): return {}
	definition.merge({"name":str(state.get("resRef","")),"tileset_name":set_name,"network_area":state,"set_sha256":Cache.digest(raw),"source":"raw-network-area"})
	return definition
