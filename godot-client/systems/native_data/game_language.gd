extends RefCounted

const OPTIONS := [["Auto Detect", 0], ["English", 1], ["French", 2], ["German", 3],
	["Spanish", 4], ["Italian", 5], ["Polish", 6]]
const NAMES := ["", "en", "fr", "de", "es", "it", "pl"]
const UI_STRREFS := [2966, 58268, 58269, 58270, 58347, 58346, 3094]
const AUTO_LANGUAGES := ["en", "de", "fr", "es", "it", "pl", "jp", "kr", "cn"]

static func setting(saved: Variant) -> int:
	if not saved is String: return 0
	return maxi(0, NAMES.find(saved.to_lower()))

static func startup(preference: int, environment_language: String, install: String) -> Dictionary:
	# The standalone launcher has no Steamworks or Galaxy language provider.
	# LoadAliases otherwise tries BDX_LANG before falling back to English.
	var selected: String = NAMES[preference] if preference > 0 and preference < NAMES.size() else environment_language.to_lower()
	if not selected in AUTO_LANGUAGES: selected = "en"
	var available := selected == "en" or FileAccess.file_exists(talk_path(install, selected))
	return {"requested": selected, "effective": selected if available else "en", "fallback": not available}

static func talk_path(install: String, language: String, female: bool = false) -> String:
	return install.path_join("lang").path_join(language).path_join("data/dialogf.tlk" if female else "data/dialog.tlk")
