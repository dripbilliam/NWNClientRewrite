extends RefCounted
## Verify the current admission ledger before reusing any GPU records.
## Camera exclusion alone leaves a rigid actor's pose slots resident.

const Native = preload("res://systems/native_render/native_model_material.gd")
const Sampling = preload("res://tools/custom-renderer/admitted_sampling.gd")

class Part:
	var node: MeshInstance3D
	var geometry: Mesh
	var pose: Transform3D
	var transparency: float
	var override: Material
	var surface: Surface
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
		surface = null
		skin = source.skin
		binds = 0 if skin == null else skin.get_bind_count()
		materials.clear()
		if override == null:
			for i in geometry.get_surface_count():
				materials.append(source.get_active_material(i))

class Surface:
	var material: Material
	var native: Native
	var base: BaseMaterial3D
	var base_terms := Vector3.ZERO
	var godot_surface := false
	var ambient := Vector3.ONE
	var emission := Vector3.ZERO
	var quality := 0
	var reflection_mask := false
	var revision := -1
	var poll_emission := false
	var color: Color
	var texture: Texture2D
	var sampling: int
	var coverage: Vector2
	var unshaded := false
	var transparency: int
	var offsets := PackedInt32Array()
	var opacity := PackedFloat32Array()
	var indices := PackedInt32Array()
	var used := 0
	var roster := 0

	func _init(source: Material) -> void:
		material = source
		color = source.get("albedo_color")
		texture = source.get("albedo_texture")
		sampling = Sampling.policy(source, texture)
		transparency = source.get("transparency")
		native = source as Native
		base = source as BaseMaterial3D
		coverage = coverage_input()
		if base != null:
			read_base_lighting()
		if native != null:
			revision = native.surface_revision
			poll_emission = native.emission_enabled
			godot_surface = native.uses_godot_surface()
			if not godot_surface:
				read_lighting()

	# Rule 0 is the standard material threshold on effective alpha. Ordinary
	# native cutouts test the raw texel (1). Garment cutouts use the stock
	# inclusive comparison on effective alpha (2) or just opacity (3).
	func coverage_input() -> Vector2:
		if native != null:
			if native.garment_blend == "punchthrough" or native.garment_blend == "additive":
				return Vector2(0.2, 3 if native.reflection_alpha else 2)
			return Vector2(0.035 if native.scissor else 0.0, 1)
		if material is BaseMaterial3D:
			return Vector2(material.alpha_scissor_threshold, 0)
		return Vector2(0.2, 2)

	func base_parameters() -> Vector3:
		var specular := base.metallic_specular
		if base.specular_mode == BaseMaterial3D.SPECULAR_DISABLED: specular = -1.0
		if base.specular_mode == BaseMaterial3D.SPECULAR_TOON: specular = -2.0
		return Vector3(base.roughness, base.metallic, specular)

	func base_emission() -> Vector3:
		if not base.emission_enabled:
			return Vector3.ZERO
		var linear := base.emission.srgb_to_linear()
		return Vector3(linear.r, linear.g, linear.b) * base.emission_energy_multiplier

	func read_base_lighting() -> bool:
		var next_unshaded := base.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		var next_terms := base_parameters()
		var next_emission := base_emission()
		var changed := next_unshaded != unshaded or next_terms != base_terms or next_emission != emission \
				or quality != base.diffuse_mode
		unshaded = next_unshaded
		base_terms = next_terms
		emission = next_emission
		quality = base.diffuse_mode
		return changed

	func read_emission() -> Vector3:
		var value: Variant = native.get_shader_parameter(&"native_emission")
		return value if value is Vector3 else Vector3.ZERO

	func read_lighting() -> bool:
		var next_ambient := native.ambient_color
		var next_emission := read_emission() if poll_emission else Vector3.ZERO
		# An ordinary reflection mask lives in the existing diffuse texture.
		# Named environments and mapped normals need additional bindings.
		var standard := native.standard_specular and native._stock_normal.is_empty() and not native.named_reflection()
		var next_quality := native.standard_quality if standard else 0
		var changed := next_ambient != ambient or next_emission != emission or next_quality != quality \
				or native.reflection_alpha != reflection_mask
		reflection_mask = native.reflection_alpha
		quality = next_quality
		ambient = next_ambient
		emission = next_emission
		return changed

var _parts: Array[Part] = []
var _materials: Array[Surface] = []
var _roster := 0
var _tints := {}
# One entry per changed native material, plus the surfaces that always
# need polling. The retained draw order is independent of update order.
var _pending := {}
var _changed: Array[Surface] = []
var _valid := false
var native_materials := 0
var standard_materials := 0 # Enhanced native materials with specular enabled.
var base_lit_materials := 0
var base_unshaded_materials := 0
var anisotropic_materials := 0
var emission_readers := 0
var _lighting := PackedFloat32Array()
var _light_changes: Array[Surface] = []
var draws := 0
var surfaces := 0
var miss := ""
var modes := PackedInt32Array()
var mode_changes := PackedInt32Array()

func matches(nodes: Array[MeshInstance3D], animated := false, packet = null, prop_tints := false) -> bool:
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
			if not animated:
				if node.mesh != part.geometry:
					miss = "mesh"
				elif node.material_override != part.override:
					miss = "material"
				elif node.transparency != part.transparency:
					miss = "opacity"
				elif node.cast_shadow != part.cast:
					miss = "casting"
				elif node.global_transform != part.pose:
					miss = "pose"
			return false
		if part.override == null:
			if part.materials.size() != part.geometry.get_surface_count():
				miss = "surface"
				return false
			for j in part.materials.size():
				if node.get_active_material(j) != part.materials[j]:
					miss = "override"
					return false
	return materials_match(animated or prop_tints)

func _on_surface_revised(material: ShaderMaterial) -> void:
	_pending[material] = _tints[material]

func materials_match(can_tint := false) -> bool:
	_changed.clear()
	_light_changes.clear()
	mode_changes.clear()
	if not _valid:
		return false
	if _pending.is_empty():
		return true
	# Snapshot the small work list. Retire a notification only after validating
	# its whole surface. Keep polling enabled emission for raw uniform writes.
	for surface: Surface in _pending.values():
		var native := surface.native
		var color: Color
		var texture: Texture2D
		var transparency: int
		if native != null:
			if surface.revision == native.surface_revision:
				# Uniform-only writes can change emission without changing
				# the sampler, texture, tint or any other surface property.
				if surface.poll_emission and not surface.godot_surface:
					var emission := surface.read_emission()
					if emission != surface.emission:
						surface.emission = emission
						_light_changes.append(surface)
				continue
			if surface.coverage != surface.coverage_input():
				miss = "coverage"
				return false
			if surface.sampling != Sampling.policy(native, native.albedo_texture):
				miss = "sampler"
				return false
			color = native.albedo_color
			if not surface.godot_surface:
				emission_readers += int(native.emission_enabled) - int(surface.poll_emission)
			surface.poll_emission = native.emission_enabled
			if native.uses_godot_surface() != surface.godot_surface:
				miss = "shader"
				return false
			var previous := surface.quality
			if not surface.godot_surface and surface.read_lighting():
				_light_changes.append(surface)
				standard_materials += int(surface.quality > 0) - int(previous > 0)
			transparency = native.transparency
			texture = native.albedo_texture
		else:
			color = surface.material.get("albedo_color")
			transparency = surface.material.get("transparency")
			texture = surface.material.get("albedo_texture")
			var old_unshaded := surface.unshaded
			if surface.base != null and surface.read_base_lighting():
				var delta := int(surface.unshaded) - int(old_unshaded)
				base_unshaded_materials += delta
				base_lit_materials -= delta
				_light_changes.append(surface)
			if surface.coverage != surface.coverage_input():
				miss = "coverage"
				return false
			if surface.sampling != Sampling.policy(surface.material, texture):
				miss = "sampler"
				return false
		if color != surface.color or transparency != surface.transparency:
			if not can_tint or surface.used == 0 or transparency not in [BaseMaterial3D.TRANSPARENCY_DISABLED,
					BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR]:
				miss = "color_or_blend"
				if not can_tint:
					miss = "blend" if transparency != surface.transparency else "tint"
				return false
			surface.color = color
			surface.transparency = transparency
			_changed.append(surface)
		if texture != surface.texture:
			miss = "texture"
			return false
		if native != null:
			surface.revision = native.surface_revision
			if surface.godot_surface or not surface.poll_emission:
				_pending.erase(native)
	return true

# Test-only check against the values behind the revision, after preparation.
func verify_materials() -> bool:
	var readers := 0
	for surface in _materials:
		var native := surface.native
		if surface.coverage != surface.coverage_input() or surface.sampling != Sampling.policy(surface.material, surface.texture):
			return false
		if native == null:
			var base := surface.base
			if base != null and (surface.unshaded != (base.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED) \
					or surface.quality != base.diffuse_mode or surface.base_terms != surface.base_parameters() \
					or surface.emission != surface.base_emission()):
				return false
			continue
		if not native.surface_revised.is_connected(_on_surface_revised):
			return false
		if surface.poll_emission and not surface.godot_surface:
			readers += 1
			if surface.read_emission() != surface.emission:
				return false
		if surface.revision != native.surface_revision or surface.color != native.albedo_color \
				or surface.poll_emission != native.emission_enabled or surface.texture != native.albedo_texture \
				or surface.transparency != native.transparency or surface.godot_surface != native.uses_godot_surface():
			return false
	return readers == emission_readers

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

# Keep the existing two vec4s per material instance. Store the threshold
# alongside ambient and an exact small integer alongside emission. Flags
# are the native model in bits 0–1, quality or diffuse mode in 2–3,
# cutout rule in 4–5 and standard shading (1 unshaded, 2 lit) in 6–7.
func _write_response(surface: Surface) -> void:
	var shaded := surface.native != null and not surface.godot_surface
	var flags := (int(surface.coverage.y) << 4) | (surface.quality << 2)
	var terms := surface.ambient
	if surface.base != null:
		flags |= (1 if surface.unshaded else 2) << 6
		terms = surface.base_terms
	elif shaded:
		flags |= 2 if surface.reflection_mask else 1
	for i in surface.used:
		var offset := ((surface.offsets[i] - 12) >> 4) * 8
		_lighting[offset + 3] = surface.coverage.x
		_lighting[offset + 7] = float(flags)
		if shaded or surface.base != null:
			_lighting[offset] = terms.x
			_lighting[offset + 1] = terms.y
			_lighting[offset + 2] = terms.z
			_lighting[offset + 4] = surface.emission.x
			_lighting[offset + 5] = surface.emission.y
			_lighting[offset + 6] = surface.emission.z

func capture_response(pose_floats: int) -> PackedByteArray:
	_lighting.resize(((pose_floats + 15) >> 4) * 8)
	_lighting.fill(0.0)
	for surface in _materials:
		_write_response(surface)
	return _lighting.to_byte_array()

func refresh_response() -> PackedByteArray:
	for surface in _light_changes:
		_write_response(surface)
	return _lighting.to_byte_array()

func update_tints(poses: PackedFloat32Array) -> int:
	for surface in _changed:
		var color := surface.color
		for i in surface.used:
			var row := surface.offsets[i]
			var old_alpha := poses[row + 3]
			poses[row] = color.r
			poses[row + 1] = color.g
			poses[row + 2] = color.b
			poses[row + 3] = color.a * surface.opacity[i]
			var index := surface.indices[i]
			var mode := 2 if surface.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR else 0
			if surface.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA or color.a * surface.opacity[i] < 1.0:
				mode = 1
			# Cutout coverage also depends on alpha within an unchanged mode.
			if modes[index] != mode or (mode == 2 and old_alpha != poses[row + 3]):
				modes[index] = mode
				mode_changes.append(index)
	return _changed.size()

func part_at(index: int) -> Part:
	return _parts[index]

func capture(nodes: Array[MeshInstance3D], retained := {}, refreshed := false) -> void:
	var previous := _parts
	if not retained.is_empty():
		# Never overwrite a survivor needed later in the new source order.
		_parts = []
	_parts.resize(nodes.size())
	# When the complete material check succeeded, keep the live index,
	# subscriptions and polling list. Only draw destinations change for a
	# survivor. A different shader or sampler still forces fresh records.
	_roster += 1
	var prior := _materials
	_materials = []
	if not refreshed:
		_tints.clear()
		_pending.clear()
		native_materials = 0
		standard_materials = 0
		base_lit_materials = 0
		base_unshaded_materials = 0
		anisotropic_materials = 0
		emission_readers = 0
	_light_changes.clear()
	_lighting.clear()
	_changed.clear()
	modes.clear()
	mode_changes.clear()
	for i in nodes.size():
		var old: Variant = retained.get(nodes[i])
		if old != null:
			var survivor: Part = previous[old.x]
			_parts[i] = survivor
			if refreshed:
				# The native packet validates a single override for this part.
				# An earlier arrival may already have reused the same material.
				var surface := survivor.surface
				if surface.roster != _roster:
					surface.roster = _roster
					surface.used = 0
					_materials.append(surface)
				continue
		else:
			if _parts[i] == null:
				_parts[i] = Part.new()
			_parts[i].capture(nodes[i])
		var part := _parts[i]
		if part.override != null:
			part.surface = _include_surface(part.override)
		else:
			for material in part.materials:
				if material != null:
					_include_surface(material)
	for surface in prior:
		if refreshed:
			if surface.roster == _roster:
				continue
			_tints.erase(surface.material)
			_pending.erase(surface.material)
			_count_surface(surface, -1)
		elif _tints.has(surface.material):
			continue
		if surface.native != null:
			surface.native.surface_revised.disconnect(_on_surface_revised)
	_valid = true

func _include_surface(material: Material) -> Surface:
	var surface: Surface = _tints.get(material)
	if surface == null:
		surface = Surface.new(material)
		_tints[material] = surface
		if surface.native != null and not surface.native.surface_revised.is_connected(_on_surface_revised):
			surface.native.surface_revised.connect(_on_surface_revised)
		if surface.native == null or (surface.poll_emission and not surface.godot_surface):
			_pending[material] = surface
		_count_surface(surface, 1)
	if surface.roster != _roster:
		surface.roster = _roster
		surface.used = 0
		_materials.append(surface)
	return surface

func _count_surface(surface: Surface, delta: int) -> void:
	if surface.native != null and not surface.godot_surface:
		native_materials += delta
		emission_readers += delta * int(surface.poll_emission)
		standard_materials += delta * int(surface.quality > 0)
	elif surface.base != null:
		base_unshaded_materials += delta * int(surface.unshaded)
		base_lit_materials += delta * int(not surface.unshaded)
	anisotropic_materials += delta * int(Sampling.anisotropic(surface.sampling))

func sampling_for(material: Material) -> int:
	return _tints[material].sampling if material != null else Sampling.DEFAULT
