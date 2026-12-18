extends RefCounted
## The scene chooses the filter on each material. Its viewport controls
## mip bias and the strength of anisotropic filters, even on resident draws.
const Native = preload("res://systems/native_render/native_model_material.gd")
const DEFAULT := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
const ANISO := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
const CLAMP := 8

static func policy(material: Material, texture: Texture2D) -> int:
	if texture == null:
		return DEFAULT
	if material is BaseMaterial3D:
		return int(material.texture_filter) | (0 if material.texture_repeat else CLAMP)
	if material is Native:
		var mode: int = material.filter_mode
		if mode >= BaseMaterial3D.TEXTURE_FILTER_NEAREST and mode <= ANISO:
			return mode
	return DEFAULT

static func bias(viewport: Viewport) -> float:
	var value := viewport.texture_mipmap_bias + log(minf(viewport.scaling_3d_scale, 1.0)) / log(2.0)
	if viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA:
		value -= 0.25
	return value

static func anisotropic(key: int) -> bool:
	return (key & ~CLAMP) in [BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC, ANISO]

class Slot:
	var sampler: RID
	var sets := {}

	func release(rd: RenderingDevice) -> void:
		for binding: RID in sets.values():
			if binding.is_valid() and rd.uniform_set_is_valid(binding):
				rd.free_rid(binding)
		sets.clear()
		if sampler.is_valid():
			rd.free_rid(sampler)

var _slots := {}
var _rd: RenderingDevice
var _shader: RID
var _level := 1
var _bias := 0.0
var _nearest_mip := bool(ProjectSettings.get_setting("rendering/textures/default_filters/use_nearest_mipmap_filter", false))

func configure(rd: RenderingDevice, shader: RID, level: int, mip_bias: float) -> void:
	_rd = rd
	_shader = shader
	if level == _level and mip_bias == _bias:
		return
	# A different descriptor RID invalidates the packed commands for the
	# affected textures, including off-camera alpha-tested shadow casters.
	for key: int in _slots.keys():
		if (level != _level and anisotropic(key)) or (mip_bias != _bias and _uses_mips(key)):
			_slots[key].release(_rd)
			_slots.erase(key)
	_level = level
	_bias = mip_bias

static func _uses_mips(key: int) -> bool:
	return (key & ~CLAMP) >= BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS

func _create(key: int) -> Slot:
	var mode := key & ~CLAMP
	var nearest := mode in [BaseMaterial3D.TEXTURE_FILTER_NEAREST, BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS,
			BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC]
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST if nearest else RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = state.mag_filter
	if _uses_mips(key):
		state.mip_filter = RenderingDevice.SAMPLER_FILTER_NEAREST if _nearest_mip else RenderingDevice.SAMPLER_FILTER_LINEAR
		state.lod_bias = _bias
	else:
		state.max_lod = 0.0
	if anisotropic(key):
		state.use_anisotropy = true
		state.anisotropy_max = float(_level)
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE if (key & CLAMP) != 0 else RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	state.repeat_v = state.repeat_u
	state.repeat_w = state.repeat_u
	var slot := Slot.new()
	slot.sampler = _rd.sampler_create(state)
	_slots[key] = slot
	return slot

func sampler(key: int) -> RID:
	var slot: Slot = _slots[key] if _slots.has(key) else _create(key)
	return slot.sampler

func bind_texture(texture: Texture2D, key: int) -> RID:
	var handle := RenderingServer.texture_get_rd_texture(texture.get_rid())
	var slot: Slot = _slots[key] if _slots.has(key) else _create(key)
	if not handle.is_valid() or not slot.sampler.is_valid():
		return RID()
	if not slot.sets.has(handle) or not _rd.uniform_set_is_valid(slot.sets[handle]):
		# A draw can mix native raw albedo and standard source_color.
		# Bind both views once so the GPU decodes sRGB before filtering.
		var uniforms: Array[RDUniform] = []
		for view: RID in [handle, RenderingServer.texture_get_rd_texture(texture.get_rid(), true)]:
			var binding := RDUniform.new()
			binding.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
			binding.binding = uniforms.size()
			binding.add_id(slot.sampler)
			binding.add_id(view)
			uniforms.append(binding)
		slot.sets[handle] = _rd.uniform_set_create(uniforms, _shader, 0)
	return slot.sets[handle]

func release() -> void:
	for slot: Slot in _slots.values():
		slot.release(_rd)
	_slots.clear()
