extends RefCounted

const LEVELS := [1, 2, 4, 8, 16]
const DEFAULT := 1
const MATERIAL_FILTER := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
const EXCLUDED := "stock_anisotropy_excluded"
const PARTICLE_SAMPLERS := &"native_particle_sampler_owners"

static func available() -> bool:
	return RenderingServer.get_rendering_device() != null

static func apply(viewport: Viewport, level: int) -> bool:
	if not is_instance_valid(viewport) or not available(): return false
	var mode := LEVELS.find(level)
	if mode < 0: return false
	# The viewport owns the samplers of already published and future materials.
	# Vulkan disables anisotropy in the sampler if the adapter lacks the feature.
	viewport.anisotropic_filtering_level = mode as Viewport.AnisotropicFiltering
	if viewport.is_inside_tree():
		for owner in viewport.get_tree().get_nodes_in_group(PARTICLE_SAMPLERS):
			if owner.get_viewport() == viewport: owner.set_anisotropy(level)
	return true

static func eligible(mode: int, raster: Dictionary) -> bool:
	return mode == MATERIAL_FILTER and not raster.is_empty() and not raster.get(EXCLUDED, false)

static func shader_filter(enabled: bool) -> String:
	return "filter_linear_mipmap_anisotropic" if enabled else "filter_linear_mipmap"

static func filter_for_raster(mode: int, raster: Dictionary) -> int:
	if mode == MATERIAL_FILTER and raster.get(EXCLUDED, false):
		return BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return mode
