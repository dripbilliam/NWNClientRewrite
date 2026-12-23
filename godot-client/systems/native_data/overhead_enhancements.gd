extends RefCounted
# Legacy preference validation for existing portable profiles only.
const DEFAULTS := {"portraits": true, "titles": true, "fade": true, "overlap": 0, "speech_stack": 1, "click_to_tell": false, "floating_style": 0}

static func clean(value: Dictionary) -> Dictionary:
	if value.get("enabled", false) != true:
		return {}
	var result := DEFAULTS.duplicate()
	for key in ["portraits", "titles", "fade", "click_to_tell"]:
		if value.get(key) is bool:
			result[key] = value[key]
	for row in [["overlap", 0, 2], ["speech_stack", 1, 3], ["floating_style", 0, 2]]:
		var key: String = row[0]
		if value.get(key) is int:
			result[key] = clampi(int(value[key]), int(row[1]), int(row[2]))
	return result
