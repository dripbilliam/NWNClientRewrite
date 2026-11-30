extends RefCounted

const TEXT_COLOR := "#ffffff"
const VALUE_COLOR := "#01ffff"
const DIVIDER := "******************"

static func rows(module_name: String, area_name: String, area_tag: String, player: Vector3, mouse: Variant, terrain: Dictionary) -> Array[Dictionary]:
	var divider := {"text":DIVIDER,"spans":[{"text":DIVIDER,"color":"#ffff01"}]}
	return [divider,
		line(["Module", "Area Name", "Area Tag"], [module_name, area_name, area_tag]),
		line(["Player - Pos", "Grid", "Tile"], position_fields(player, terrain, "Unknown")),
		line(["Mouse - Pos", "Grid", "Tile"], position_fields(mouse, terrain, "No hit")),
		divider]

static func position_fields(point: Variant, terrain: Dictionary, missing_tile: String) -> Array[String]:
	if not point is Vector3 or not point.is_finite(): return ["No hit", "No hit", "No hit"]
	var native_y: float = -point.z
	var coordinates := "%.2f, %.2f, %.2f" % [point.x, native_y, point.y]
	var width := int(terrain.get("width", 0))
	var height := int(terrain.get("height", 0))
	if width<=0 or height<=0 or point.x<0 or native_y<0 or point.x>10*width or native_y>10*height:
		return [coordinates, "-1, -1", missing_tile]
	# Stock searches ascending inclusive cells. A point on a shared edge
	# belongs to the previous cell. The debug report prints Y before X.
	var x := maxi(0, ceili(point.x / 10.0)-1)
	var y := maxi(0, ceili(native_y / 10.0)-1)
	var grid := "%d, %d" % [y, x]
	var tiles: Array = terrain.get("tiles", [])
	var index := y*width+x
	var tile := str(tiles[index].get("model", "")) if index<tiles.size() else ""
	return [coordinates, grid, missing_tile if tile.is_empty() else tile]

static func line(labels: Array[String], values: Array[String]) -> Dictionary:
	var spans: Array[Dictionary] = []
	var plain := ""
	for index in labels.size():
		var prefix := ("" if index==0 else ", ") + labels[index] + ": <"
		spans.append({"text":prefix,"color":TEXT_COLOR})
		spans.append({"text":values[index],"color":VALUE_COLOR})
		spans.append({"text":">","color":TEXT_COLOR})
		plain += prefix + values[index] + ">"
	return {"text":plain,"spans":spans}
