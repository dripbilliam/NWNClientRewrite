extends RefCounted
## Verify the current admission ledger before reusing any GPU records.
## Camera exclusion alone leaves a rigid actor's pose slots resident.

class Part:
	var node: MeshInstance3D
	var geometry: Mesh
	var pose: Transform3D
	var transparency: float
	var override: Material
	var skin: Skin
	var binds: int
	var cast: int
	var materials: Array[Material] = []
	# Borrow the previous immutable draw only while regrouping a rigid part.
	var previous_draw: int

	func capture(source: MeshInstance3D) -> void:
		node = source
		geometry = source.mesh
		cast = source.cast_shadow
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
	var offsets := PackedInt32Array()
	var opacity := PackedFloat32Array()
	var indices := PackedInt32Array()
	var used := 0

	func _init(source: Material) -> void:
		material = source
		color = source.get("albedo_color")
		texture = source.get("albedo_texture")
		transparency = source.get("transparency")

var _parts: Array[Part] = []
var _materials: Array[Surface] = []
var _tints := {}
var _changed: Array[Surface] = []
var _valid := false
var draws := 0
var surfaces := 0
var miss := ""
var modes := PackedInt32Array()
var mode_changes := PackedInt32Array()

func matches(nodes: Array[MeshInstance3D], animated := false, packet = null) -> bool:
	miss = "membership"
	if not _valid or _parts.size() != nodes.size() or (packet != null and packet.membership_changed):
		return false
	var partial: bool = packet != null and packet.valid
	for index in (packet.manual_parts.size() if partial else nodes.size()):
		var i: int = packet.manual_parts[index] if partial else index
		var node := nodes[i]
		var part := _parts[i]
		if node != part.node:
			return false
		if node.mesh != part.geometry or node.cast_shadow != part.cast or (not animated and node.global_transform != part.pose) \
				or node.skin != part.skin or (part.skin != null and (not animated or part.skin.get_bind_count() != part.binds)) \
				or node.transparency != part.transparency or node.material_override != part.override:
			miss = "part"
			return false
		if part.override == null:
			if part.materials.size() != part.geometry.get_surface_count():
				miss = "surface"
				return false
			for j in part.materials.size():
				if node.get_active_material(j) != part.materials[j]:
					miss = "override"
					return false
	return materials_match(animated)

func materials_match(animated := false) -> bool:
	_changed.clear()
	mode_changes.clear()
	if not _valid:
		return false
	# Native shaders can change properties in place without emitting changed.
	# Test each shared material once rather than reading it on every placement.
	for surface in _materials:
		var material := surface.material
		var color: Color = material.get("albedo_color")
		var transparency: int = material.get("transparency")
		if color != surface.color or transparency != surface.transparency:
			if not animated or surface.used == 0 or transparency not in [BaseMaterial3D.TRANSPARENCY_DISABLED,
					BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR]:
				miss = "color_or_blend"
				return false
			surface.color = color
			surface.transparency = transparency
			_changed.append(surface)
		if material.get("albedo_texture") != surface.texture:
			miss = "texture"
			return false
	return true

func track_tint(material: Material, offset: int, opacity: float, mode: int) -> void:
	if material != null:
		var surface: Surface = _tints[material]
		var slot := surface.used
		surface.used += 1
		if slot == surface.indices.size():
			surface.indices.append(modes.size())
			surface.offsets.append(offset)
			surface.opacity.append(opacity)
		else:
			surface.indices[slot] = modes.size()
			surface.offsets[slot] = offset
			surface.opacity[slot] = opacity
	modes.append(mode)

func update_tints(poses: PackedFloat32Array) -> int:
	for surface in _changed:
		var color := surface.color
		for i in surface.used:
			var row := surface.offsets[i]
			poses[row] = color.r
			poses[row + 1] = color.g
			poses[row + 2] = color.b
			poses[row + 3] = color.a * surface.opacity[i]
			var index := surface.indices[i]
			var mode := 2 if surface.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR else 0
			if surface.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA or color.a * surface.opacity[i] < 1.0:
				mode = 1
			if modes[index] != mode:
				modes[index] = mode
				mode_changes.append(index)
	return _changed.size()

func part_at(index: int) -> Part:
	return _parts[index]

func capture(nodes: Array[MeshInstance3D], counts: Dictionary, retained := {}, refreshed := false) -> void:
	var previous := _parts
	if not retained.is_empty():
		# Never overwrite a survivor needed later in the new source order.
		_parts = []
	_parts.resize(nodes.size())
	var previous_tints := _tints
	_tints = {}
	_materials.clear()
	_changed.clear()
	modes.clear()
	mode_changes.clear()
	for i in nodes.size():
		if retained.has(nodes[i]):
			_parts[i] = previous[retained[nodes[i]].x]
		else:
			if _parts[i] == null:
				_parts[i] = Part.new()
			_parts[i].capture(nodes[i])
		var part := _parts[i]
		if part.override != null:
			if not _tints.has(part.override):
				_add_surface(part.override, previous_tints, refreshed)
		else:
			for material in part.materials:
				if material != null and not _tints.has(material):
					_add_surface(material, previous_tints, refreshed)
	draws = counts.draws
	surfaces = counts.surfaces
	_valid = true

func _add_surface(material: Material, previous: Dictionary, refreshed: bool) -> void:
	# materials_match has just checked all three live material properties.
	# Only the destinations are stale. Drop departed materials entirely.
	var surface: Surface = previous.get(material) if refreshed else null
	if surface == null:
		surface = Surface.new(material)
	else:
		# Reuse the slot arrays. Only freshly registered destinations are live.
		surface.used = 0
	_materials.append(surface)
	_tints[material] = surface
