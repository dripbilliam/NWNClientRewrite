extends RefCounted
## The character creator's skill help uses the active ruleset and language.
const GENERAL := [58250, 58251]
const UNAVAILABLE := [5847, 5848]

static func prefix(value: Dictionary, text) -> String:
	var result := ""
	for part in [[6597, value.rank], [6596, value.modifier], [6598, value.value]]:
		result += text.raw({"strRef":part[0]}) + ": " + str(int(part[1])) + "\n"
	return result
