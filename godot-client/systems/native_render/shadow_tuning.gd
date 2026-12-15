extends RefCounted
# Forward+ uses the source size for contact hardening and the filter
# quality for the sample budget. Defaults retain the project's settings.

const FILTER_CHOICES := [["Original", 0], ["Hard", 1], ["Low", 2], ["Medium", 3], ["High", 4]]
const ROWS := {
	"shadow_sun_distance": {"key":"sun-distance", "label":"Sun shadow distance", "default":100.0, "min":20.0, "max":400.0, "step":5.0, "unit":" m"},
	"shadow_sun_angle": {"key":"sun-angular-size", "label":"Sun angular size", "default":0.0, "min":0.0, "max":5.0, "step":0.05, "unit":"°"},
	"shadow_point_distance": {"key":"point-distance", "label":"Point-light shadow distance", "default":0.0, "min":0.0, "max":200.0, "step":5.0, "unit":" m"},
	"shadow_point_size": {"key":"point-source-radius", "label":"Point-light shadow softness", "default":0.0, "min":0.0, "max":0.5, "step":0.025, "unit":" m"},
	"shadow_filter_quality": {"key":"forward-filter-quality", "label":"Shadow filter quality", "default":0, "min":0, "max":4},
}
const FILTERS := [RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_LOW,
	RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, RenderingServer.SHADOW_QUALITY_SOFT_HIGH]
const FILTER_DIRECTIONAL := "rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality"
const FILTER_POSITIONAL := "rendering/lights_and_shadows/positional_shadow/soft_shadow_filter_quality"

static func clean(field: String, value: Variant) -> Variant:
	var row: Dictionary = ROWS[field]
	if (not value is float and not value is int) or not is_finite(float(value)):
		return row.default
	var bounded := clampf(float(value), row.min, row.max)
	return roundi(bounded) if field == "shadow_filter_quality" else bounded

static func apply_filter(selected: int) -> void:
	if selected == 0:
		RenderingServer.directional_soft_shadow_filter_set_quality(int(ProjectSettings.get_setting(FILTER_DIRECTIONAL)))
		RenderingServer.positional_soft_shadow_filter_set_quality(int(ProjectSettings.get_setting(FILTER_POSITIONAL)))
	else:
		var quality: int = FILTERS[selected - 1]
		RenderingServer.directional_soft_shadow_filter_set_quality(quality)
		RenderingServer.positional_soft_shadow_filter_set_quality(quality)

