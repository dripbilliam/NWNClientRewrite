extends RefCounted

const KEY := "ui.large-font"
const DEFAULT := true
const NORMAL_HEIGHT := 14
const HIGH_RESOLUTION_HEIGHT := 16
const FLOATY_ALIAS := "fnt_floaty_smal"

static func font_name(high_resolution: bool, pixel_height: int = 0) -> String:
	# The installed CTlkTable selects separate TrueType resources at 14 or 16 px.
	var resource := "fnt_default_hr" if high_resolution else "fnt_default"
	var stock_height := HIGH_RESOLUTION_HEIGHT if high_resolution else NORMAL_HEIGHT
	return "ttf %s %d" % [resource, pixel_height if pixel_height > 0 else stock_height]

static func stock_font_name(requested: String, high_resolution: bool) -> String:
	# CTlkTable::RemapFontName leaves the explicit TrueType prefix intact.
	if requested.begins_with("ttf"):
		return requested
	match requested.to_lower():
		FLOATY_ALIAS:
			return font_name(high_resolution)
		"fnt_galahad14":
			return "ttf fnt_maintext 17"
		_:
			return font_name(false)
