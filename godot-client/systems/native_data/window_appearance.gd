extends RefCounted

# These windows use flexible client controls. Authored stock panels keep their
# own layouts and theme paths. Dialogue uses its separate content adapter.
const WINDOW_KEYS = ["chat-settings", "chat-tools", "entity-inspector", "spellbook-enhancements", "quickcast-panel"]
const META = &"nwn_window_appearance"
const DELAY_META = &"nwn_window_tooltip_delay"
const DIALOGUE_DEFAULTS = {"width": 540, "height": 430, "placement": 0, "portrait": 0, "numbers": true, "gutter": 24, "reply_gap": 4, "outline": 0, "transition": false}
const WINDOWS_DEFAULTS = {"palette": 0, "font": 0, "opacity": 100, "snap": 0, "tooltip_delay": -1}
const ENABLE_LABEL = "Enable custom window appearance"
const LABELS = {
	"dialogue": {
		"width": "Width", "height": "Maximum height",
		"placement": ["Placement", ["Remember last position", "Top left", "Top center", "Center", "Bottom center"]],
		"portrait": ["Portrait", ["Left", "Compact", "Hidden", "Right"]],
		"numbers": "Show reply numbers", "gutter": "Reply number gutter", "reply_gap": "Reply spacing",
		"outline": "Text outline", "transition": "Fade in when opening",
	},
	"windows": {
		"palette": ["Palette", ["Original", "Slate", "High contrast", "Amber"]],
		"font": ["Font", ["Original", "Sans serif", "Serif", "Monospace"]],
		"opacity": "Panel opacity (%)", "snap": "Snap spacing (0 disables)",
		"tooltip_delay": "Tooltip delay (ms, -1 uses the current delay)",
	},
}
const PALETTES = [
	[Color("090a08f5"), Color("ac824a"), Color("eee6d2"), Color("9db9ec")],
	[Color("141d2cf5"), Color("788bb6"), Color("ecf2ff"), Color("a9d8ff")],
	[Color("091215ff"), Color("61cecff0"), Color.WHITE, Color("ffe178")],
	[Color("1a1410f5"), Color("ab784f"), Color("fff1d6"), Color("f9bb82")],
]
const NUMBER_BOUNDS = {"width": [360, 850], "height": [260, 760], "placement": [0, 4], "portrait": [0, 3], "gutter": [18, 64], "reply_gap": [0, 24], "outline": [0, 5], "palette": [0, 3], "font": [0, 3], "opacity": [35, 100], "snap": [0, 48], "tooltip_delay": [-1, 3000]}
static var prior_base: WeakRef
static var prior_settings: Dictionary = {}
static var prior_theme: Theme
static var system_fonts: Dictionary = {}

static func clean(values: Dictionary) -> Dictionary:
	var result := {"enabled": values.get("enabled", false) == true}
	for name in ["dialogue", "windows"]:
		var defaults: Dictionary = DIALOGUE_DEFAULTS if name == "dialogue" else WINDOWS_DEFAULTS
		var section: Variant = values.get(name, {})
		var normalized := defaults.duplicate()
		if section is Dictionary:
			for key in defaults:
				var value: Variant = section.get(key)
				if defaults[key] is bool:
					if value is bool:
						normalized[key] = value
				elif (value is int or value is float) and is_finite(float(value)) and floor(float(value)) == float(value):
					var bounds: Array = NUMBER_BOUNDS[key]
					normalized[key] = clampi(int(clampf(float(value), bounds[0], bounds[1])), bounds[0], bounds[1])
		result[name] = normalized
	return result

static func export_preset(settings: Dictionary) -> String:
	var preset := clean(settings)
	preset.version = 1
	return JSON.stringify(preset, "\t", true)

static func import_preset(source: String) -> Dictionary:
	if source.is_empty() or source.length() > 8192:
		return {}
	var preset: Variant = JSON.parse_string(source)
	if not preset is Dictionary or preset.get("version") != 1.0 or not preset.get("enabled") is bool:
		return {}
	for name in ["dialogue", "windows"]:
		if not preset.get(name) is Dictionary:
			return {}
		var defaults: Dictionary = DIALOGUE_DEFAULTS if name == "dialogue" else WINDOWS_DEFAULTS
		for key in preset[name]:
			if not defaults.has(key):
				return {}
			var value: Variant = preset[name][key]
			if defaults[key] is bool:
				if not value is bool:
					return {}
			elif not (value is int or value is float) or not is_finite(float(value)) or floor(float(value)) != float(value) or float(value) < NUMBER_BOUNDS[key][0] or float(value) > NUMBER_BOUNDS[key][1]:
				return {}
	return clean(preset)

static func font(index: int) -> Font:
	if index == 0:
		return null
	if not system_fonts.has(index):
		var value := SystemFont.new()
		var families := [["Segoe UI", "Arial", "Liberation Sans"], ["Georgia", "Times New Roman", "Liberation Serif"], ["Consolas", "Courier New", "Liberation Mono"]]
		value.font_names = PackedStringArray(families[index - 1])
		system_fonts[index] = value
	return system_fonts[index]

static func panel_box(settings: Dictionary, padding: float = 14.0) -> StyleBoxFlat:
	var palette: Array = PALETTES[int(settings.palette)]
	var style := StyleBoxFlat.new()
	style.bg_color = palette[0]
	style.bg_color.a *= float(settings.opacity) * 0.01
	style.border_color = palette[1]
	style.set_border_width_all(1)
	style.set_content_margin_all(padding)
	return style

static func theme(base: Theme, settings: Dictionary) -> Theme:
	if settings.is_empty() or (settings.palette == 0 and settings.font == 0 and settings.opacity == 100):
		return base
	if prior_base != null and prior_base.get_ref() == base and prior_settings == settings:
		return prior_theme
	var result := base.duplicate() as Theme
	var palette: Array = PALETTES[int(settings.palette)]
	if settings.palette != 0:
		var roles := ["Label", "Button", "CheckBox", "OptionButton", "LineEdit", "Tree", "TooltipLabel", "TextEdit", "TabBar", "RichTextLabel"]
		for role in roles:
			for text_key in ["font_color", "default_color", "font_hover_color", "font_focus_color", "font_selected_color", "font_pressed_color"]:
				result.set_color(text_key, role, palette[2])
			result.set_color("font_unselected_color", role, palette[3])
		var panel := panel_box(settings, 8)
		result.set_stylebox("panel", "TooltipPanel", panel)
	if settings.palette != 0 or settings.opacity != 100:
		result.set_stylebox("panel", "PanelContainer", panel_box(settings, 16))
	var face := font(settings.font)
	if face != null:
		result.default_font = face
		for role in ["Label", "Button", "CheckBox", "OptionButton", "LineEdit", "Tree", "TooltipLabel", "TextEdit", "TabBar"]:
			result.set_font("font", role, face)
		for key in ["normal_font", "bold_font", "italics_font", "bold_italics_font", "mono_font"]:
			result.set_font(key, "RichTextLabel", face)
	prior_base = weakref(base)
	prior_settings = settings.duplicate()
	prior_theme = result
	return result

static func tool_delay(control: Control) -> int:
	while is_instance_valid(control):
		if control.has_meta(DELAY_META):
			return int(control.get_meta(DELAY_META))
		control = control.get_parent() as Control
	return -1

static func snap(position: Vector2, distance: int) -> Vector2:
	return position.snapped(Vector2.ONE * float(distance)) if distance > 0 else position
