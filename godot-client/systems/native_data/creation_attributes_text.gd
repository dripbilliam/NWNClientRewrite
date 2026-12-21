extends RefCounted
## CG_ATTRIBUTES text shared by the two startup-selected views. The draft
## owns costs, modifiers, scores and the remaining points.
const HELP = [[473, 459], [474, 460], [475, 461], [477, 463], [476, 462], [479, 478], [261, 457]]

static func signed_value(value: int) -> String:
	return ("+" if value >= 0 else "") + str(value)

static func score(model: Dictionary, index: int) -> String:
	return str(int(model.scores[index])) + " (" + signed_value(int(model.modifiers[index])) + ")"

static func cost(model: Dictionary, index: int) -> String:
	return "0" if index == 6 else str(int(model.costs[index]))

static func prefix(model: Dictionary, index: int, text) -> String:
	if index == 6: return ""
	var parts := [[61919, str(int(model.raw[index]))], [6273, signed_value(int(model.racial[index]))],
			[144, str(int(model.gains[index]))], [6275, str(int(model.scores[index]))],
			[6274, signed_value(int(model.modifiers[index]))]]
	var result := ""
	for part in parts:
		result += text.raw({"strRef":part[0]}) + ": " + str(part[1]) + "\n"
	return result + "\n"
