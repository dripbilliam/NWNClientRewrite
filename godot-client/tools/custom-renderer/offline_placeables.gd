extends RefCounted
## Offline module fixture only. A live game must take its object set and poses
## from the server. Never populate the live scene from the module's GIT.
const Gff = preload("res://systems/native_data/gff_document.gd")
const Binary = preload("res://systems/native_data/binary_data.gd")
const TwoDA = preload("res://systems/native_data/two_da.gd")
const AREA_ID := 1

var objects: Array[Dictionary] = []
var by_model := {}
var transforms := {}
var model_names := {}

func read_area(catalog, area: String) -> String:
	var data: PackedByteArray = catalog.get_resource(area, 2023)
	if not catalog.failure.is_empty():
		return catalog.failure
	var parser := Gff.new()
	var git := parser.parse(data, "GIT ")
	if not parser.failure.is_empty():
		return parser.failure
	var entries: Variant = git.root.get("Placeable List")
	if not entries is Array or entries.is_empty():
		return "Area has no authored placeables"
	var raw: PackedByteArray = catalog.get_resource("placeables", 2017)
	if not catalog.failure.is_empty():
		return catalog.failure
	var table := TwoDA.new()
	var rules := table.parse(Binary.new(raw).text(0, raw.size()))
	if not table.failure.is_empty():
		return table.failure
	var rows: Array = rules.orderedRows
	for entry: Dictionary in entries:
		var id := objects.size() + 1
		var appearance := int(entry.get("Appearance", -1))
		if appearance < 0 or appearance >= rows.size():
			return "Invalid appearance for placeable %d" % id
		var row: Dictionary = rows[appearance]
		var model := str(row.get("ModelName", row.get("Model", ""))).to_lower()
		if model.is_empty() or model == "****":
			return "No placeable model for appearance %d" % appearance
		var p := Vector3(entry.get("X", NAN), entry.get("Y", NAN), entry.get("Z", NAN))
		var bearing := float(entry.get("Bearing", 0.0))
		if not p.is_finite() or not is_finite(bearing):
			return "Invalid transform for placeable %d" % id
		var pose := Transform3D(Basis(Vector3.UP, bearing), Vector3(p.x, p.z, -p.y))
		if not by_model.has(model):
			by_model[model] = []
		by_model[model].append(pose)
		transforms[id] = pose
		model_names[id] = model
		# Give ObjectStream the original positions and a heading, so its own
		# placement and appearance code runs independently of the custom draw.
		var state := {"position":[p.x, p.y, p.z], "orientation":{"yaw":rad_to_deg(bearing)}, "appearance":appearance}
		var object := {"id":id, "areaId":AREA_ID, "objectType":9}
		object["staticState" if entry.get("Static", 0) else "replicated"] = state
		objects.append(object)
	return ""
