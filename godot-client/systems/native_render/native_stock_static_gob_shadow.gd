extends RefCounted

const Bounds := preload("res://systems/native_render/native_stock_gob_bounds.gd")
const ModelMat := preload("res://systems/native_render/native_model_material.gd")
const Lod := preload("res://systems/native_render/native_model_lod_instance.gd")

# Retain only the exact shadow geometry of the ordinary static model. The
# template still publishes and clones the original visual nodes/materials.
static func template_data(bundle: Dictionary) -> Dictionary:
	var model: Dictionary = bundle.value
	var source: Dictionary = model.get("stock_static_gob", {})
	if source.is_empty():
		return {}
	var parents := PackedInt32Array()
	var names := PackedStringArray()
	var shapes: Array[Dictionary] = []
	for part: Dictionary in model.nodes:
		var index := parents.size()
		parents.append(part.parent)
		names.append(part.name)
		var mesh: Dictionary = part.mesh
		var text_shape: Dictionary = part.get("stock_ascii_shadow", {}).get("shape", {}) if model.get("stock_static_ascii_gob",false) else {}
		var shape: Dictionary = text_shape if not text_shape.is_empty() else mesh.get("stock_shadow", {})
		if shape.is_empty():
			continue
		var bitmap := str(mesh.textures[0]).to_lower() if not mesh.textures.is_empty() else ""
		var raster: Dictionary = bundle.get("textures", {}).get(bitmap, {})
		var compiled_dangly: bool = model.classification_flags == 2 and part.flags == 289
		if ((part.flags != 33 and not compiled_dangly and text_shape.is_empty()) or not mesh.render or not shape.casts_shadow
				or str(mesh.get("material_name", "")).to_lower() not in ["", "null"]
				or raster.has("stock_bumpy_shiny")):
			return {}
		# Text shadow corners use authored position IDs, separate from the draw mesh corners.
		var entry := {"index":index, "faces":shape.faces, "vertices":shape.get("vertices",mesh.vertices), "alpha":float(part.alpha)}
		entry.make_read_only()
		shapes.append(entry)
	if shapes.is_empty():
		return {}
	shapes.make_read_only()
	var data := {"sha":str(bundle.sha256), "model":str(model.name), "shapes":shapes, "parents":parents,
		"names":names, "definitions":source.definitions, "radius":source.radius, "flags":model.classification_flags}
	data.make_read_only()
	return data

static func capture_tiers(placement: Node3D, lod: Lod, primary: Dictionary, topologies: Dictionary, helper_class: StringName) -> Array[Dictionary]:
	if lod.placement!=placement or lod.trees.size()!=3 or lod.static_shadow_templates.size()!=2:
		return []
	if placement.get_child_count()==0 or lod.trees[0]!=placement.get_child(0):
		return []
	var sources: Array[Dictionary]=[capture(placement,primary,topologies,helper_class),{},{}]
	for index in [1,2]:
		var alternate: Node3D=lod.trees[index]
		if not is_instance_valid(alternate) or alternate.get_parent()!=placement or alternate.transform!=Transform3D.IDENTITY:
			continue
		sources[index]=capture(alternate,lod.static_shadow_templates[index-1],topologies,helper_class)
	return sources

static func capture(placement: Node3D, data: Dictionary, topologies: Dictionary, helper_class: StringName) -> Dictionary:
	if data.is_empty() or placement.get_child_count()==0 or placement.parts.size()!=data.parents.size():
		return {}
	var parts: Array[WeakRef] = []
	var root: Node3D = placement.get_child(0) as Node3D
	if root==null or root.transform!=Transform3D.IDENTITY:
		return {}
	for index in data.parents.size():
		var part: Node3D = placement.parts[index]
		var parent: int = data.parents[index]
		var physical_parent: Node3D = root if parent<0 else placement.parts[parent]
		if (part.get_meta("native_part_index", -1)!=index or part.get_meta("native_part_name", "")!=data.names[index]
				or part.get_parent()!=physical_parent or part.scale!=Vector3.ONE):
			return {}
		parts.append(weakref(part))
	var published := {}
	for mesh: MeshInstance3D in placement.meshes:
		var source: Dictionary = mesh.get_meta("native_mesh_source", {})
		var index: int = source.get("part_index", -1)
		if index<0 or index>=parts.size() or published.has(index):
			return {}
		var part: Node3D = placement.parts[index]
		if mesh!=part and (mesh.get_parent()!=part or mesh.transform!=Transform3D.IDENTITY):
			return {}
		published[index]=mesh
	var shapes: Array[Dictionary] = []
	for entry: Dictionary in data.shapes:
		var mesh: MeshInstance3D = published.get(entry.index)
		if mesh==null:
			return {}
		var material: Material = mesh.material_override
		if not (material is StandardMaterial3D or material is ModelMat) or material.albedo_color.a!=entry.alpha:
			return {}
		var key := str(data.sha)+":"+str(entry.index)
		var helper: RefCounted = topologies.get(key)
		if helper==null:
			helper=ClassDB.instantiate(helper_class)
			if helper==null or not helper.configure(entry.faces, entry.vertices, Vector3.ZERO):
				return {}
			topologies[key]=helper
		shapes.append({"mesh":weakref(mesh), "index":entry.index, "helper":helper,
			"fixed_material":weakref(material), "fixed_alpha":entry.alpha})
	var cached := Bounds.new()
	if not cached.seed(data.definitions, parts, data.radius):
		return {}
	return {"flags":data.flags, "parts":parts, "defs":data.definitions, "bounds":cached, "shapes":shapes,
		"parents":data.parents, "source_sha":data.sha, "model":data.model, "model_index":0,
		"attachments":{}, "fixed_effect":false, "static_placement":true}
