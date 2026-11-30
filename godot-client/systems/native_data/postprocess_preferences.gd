extends RefCounted

const CONTRAST_BIT := 4
const VIBRANCE_BIT := 8
const SHARPEN_BIT := 1
const TOON_BIT := 32
const NUMERIC_STEP := 0.01
const DOF_FOCUS_TYPES := ["Player Character", "Camera Pitch", "Dynamic", "Mouse"]
const ROWS := {
	"hdr_bloom_enabled": {section="graphics.fbo.hdr-bloom", key="enabled", label="HDR Bloom", initial=true, engine_key="hdr_bloom"},
	"ssao_enabled": {section="graphics.fbo.ssao", key="enabled", label="Enable Ambient Occlusion", initial=true, engine_key="ssao"},
	"contrast_enabled": {section="graphics.fbo.high-contrast", key="enabled", label="Enable High Contrast", initial=true, engine_key="mask"},
	"contrast_intensity": {section="graphics.fbo.high-contrast", key="intensity", label="High Contrast Intensity", initial=0.15, engine_key="intensity", maximum=1.0},
	"contrast_midpoint": {section="graphics.fbo.high-contrast", key="midpoint", label="High Contrast Midpoint", initial=0.4, engine_key="midpoint", maximum=1.0},
	"vibrance_enabled": {section="graphics.fbo.vibrance", key="enabled", label="Enable Vibrance", initial=true, engine_key="mask"},
	"vibrance_amount": {section="graphics.fbo.vibrance", key="amount", label="Vibrance Amount", initial=0.7, engine_key="vibrance", maximum=2.0},
	"dof_enabled": {section="graphics.fbo.dof", key="enabled", label="Enable Depth of Field", initial=false, engine_key="dof"},
	"dof_amount": {section="graphics.fbo.dof", key="amount", label="Dof Amount", initial=1.0, engine_key="dof", maximum=5.0},
	"dof_deadzone": {section="graphics.fbo.dof", key="deadzone", label="Dof Deadzone", initial=3.0, engine_key="dof", maximum=10.0},
	"dof_vignette": {section="graphics.fbo.dof", key="vignette", label="Dof Vignette", initial=1.0, engine_key="dof", maximum=10.0},
	"dof_never_blur_pc": {section="graphics.fbo.dof", key="never-blur-pc", label="Dof Never Blur Pc", initial=true, engine_key="dof"},
	"dof_focus_type": {section="graphics.fbo.dof", key="focus-type", label="Dof Focus Type", initial="Camera Pitch", engine_key="dof", choices=DOF_FOCUS_TYPES},
	"sharpen_enabled": {section="graphics.fbo.sharpen", key="enabled", label="Enable Sharpen", initial=true, engine_key="mask"},
	"toon_enabled": {section="graphics.fbo.toon", key="enabled", label="Toon Rendering", initial=false, engine_key="mask"},
	"toon_depth": {section="graphics.fbo.toon", key="depth-edge-threshold", label="Toon Depth Edge Threshold", initial=0.02, engine_key="mask", maximum=1.0},
	"toon_color": {section="graphics.fbo.toon", key="color-edge-threshold", label="Toon Color Edge Threshold", initial=1.0, engine_key="mask", maximum=2.0},
	"toon_hardness": {section="graphics.fbo.toon", key="edge-hardness", label="Toon Edge Hardness", initial=0.8, engine_key="mask", maximum=1.0},
	"force_pass": {section="graphics.fbo", key="run-shader-even-with-no-effects", label="Run Shader Even With No Effects", initial=true, engine_key="force_pass"}
}

static func normalize(field: String, value: Variant) -> Variant:
	var row: Dictionary = ROWS[field]
	if row.initial is bool:
		return value if value is bool else row.initial
	if row.has("choices"):
		return value if value is String and value in row.choices else row.initial
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), 0.0, row.maximum)
	return row.initial

static func apply(base: Dictionary, values: Dictionary, fields: PackedStringArray) -> Dictionary:
	var result := base.duplicate()
	if "mask" in fields:
		var mask := int(result.mask) & ~(CONTRAST_BIT | VIBRANCE_BIT | SHARPEN_BIT | TOON_BIT)
		if values.contrast_enabled: mask |= CONTRAST_BIT
		if values.vibrance_enabled: mask |= VIBRANCE_BIT
		if values.sharpen_enabled: mask |= SHARPEN_BIT
		if values.toon_enabled:
			mask |= TOON_BIT
			for field in ["toon_depth", "toon_color", "toon_hardness"]: result[field] = values[field]
		else:
			for field in ["toon_depth", "toon_color", "toon_hardness"]: result.erase(field)
		result.mask = mask
	if "force_pass" in fields:
		result.force_pass = values.force_pass
	if "dof" in fields and values.dof_enabled:
		result.dof = {
			"amount": values.dof_amount, "deadzone": values.dof_deadzone, "vignette": values.dof_vignette,
			"protect_player": values.dof_never_blur_pc, "mode": DOF_FOCUS_TYPES.find(values.dof_focus_type)
		}
	else:
		result.erase("dof")
	for field: String in ["contrast_intensity", "contrast_midpoint", "vibrance_amount"]:
		var engine_key: String = ROWS[field].engine_key
		if engine_key in fields:
			result[engine_key] = values[field]
	return result
