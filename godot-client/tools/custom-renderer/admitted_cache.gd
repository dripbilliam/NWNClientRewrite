extends RefCounted
## The current visible node list is always rebuilt from the live admission
## ledger first. Reuse applies only to the GPU data for that exact list.

class Part:
	var node: MeshInstance3D
	var geometry: Mesh
	var pose: Transform3D
	var transparency: float
	var override: Material
	var skin: Skin
	var binds: int
	var materials: Array[Material] = []

	func capture(source: MeshInstance3D) -> void:
		node = source
		geometry = source.mesh
		pose = source.global_transform
		transparency = source.transparency
		override = source.material_override
		skin = source.skin
		binds = 0 if skin == null else skin.get_bind_count()
		materials.clear()
		if override == null:
			for i in geometry.get_surface_count():
				materials.append(source.get_active_material(i))

class Surface:
	var material: Material
	var color: Color
	var texture: Texture2D
	var transparency: int

	func _init(source: Material) -> void:
		material = source
		color = source.get("albedo_color")
		texture = source.get("albedo_texture")
		transparency = source.get("transparency")

var _parts: Array[Part] = []
var _materials: Array[Surface] = []
var _valid := false
var draws := 0
var surfaces := 0

func matches(nodes: Array[MeshInstance3D], animated := false) -> bool:
	if not _valid or _parts.size() != nodes.size():
		return false
	for i in nodes.size():
		var node := nodes[i]
		var part := _parts[i]
		if node != part.node or node.mesh != part.geometry or (not animated and node.global_transform != part.pose) \
				or node.skin != part.skin or (part.skin != null and (not animated or part.skin.get_bind_count() != part.binds)) \
				or node.transparency != part.transparency or node.material_override != part.override:
			return false
		if part.override == null:
			if part.materials.size() != part.geometry.get_surface_count():
				return false
			for j in part.materials.size():
				if node.get_active_material(j) != part.materials[j]:
					return false
	return materials_match()

func materials_match() -> bool:
	if not _valid:
		return false
	# Native shaders can change properties in place without emitting changed.
	# Test each shared material once rather than reading it on every placement.
	for surface in _materials:
		var material := surface.material
		if material.get("albedo_color") != surface.color or material.get("albedo_texture") != surface.texture \
				or material.get("transparency") != surface.transparency:
			return false
	return true

func capture(nodes: Array[MeshInstance3D], counts: Dictionary) -> void:
	_parts.resize(nodes.size())
	var unique := {}
	for i in nodes.size():
		if _parts[i] == null:
			_parts[i] = Part.new()
		var part := _parts[i]
		part.capture(nodes[i])
		if part.override != null:
			unique[part.override] = true
		else:
			for material in part.materials:
				if material != null:
					unique[material] = true
	_materials.clear()
	for material in unique:
		_materials.append(Surface.new(material))
	draws = counts.draws
	surfaces = counts.surfaces
	_valid = true
