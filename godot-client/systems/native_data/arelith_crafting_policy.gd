extends RefCounted
## Identify the action from the workstation prompt and live offers only.
const BY_ID := "create new production by id. enter id before selecting"

static func root_details(rich: Dictionary) -> Dictionary:
	var lines := _lines(rich)
	if not lines.is_empty() and lines[0] == "select action":
		lines.remove_at(0)
	if lines.size() not in [1, 2]:
		return {}
	var rank := _counter(lines[0], "your skill rank")
	var points := _counter(lines[1], "remaining daily crafting points") if lines.size() == 2 else -1
	if rank < 0 or (lines.size() == 2 and points < 0):
		return {}
	return {"rank": rank, "points": points}

static func production_reply(rich: Dictionary, replies: Array) -> int:
	if root_details(rich).is_empty(): return -1
	var found := -1
	var ids := {}
	for row in replies:
		if not row is Dictionary or not row.get("rich") is Dictionary: return -1
		if not row.get("offered", true): continue
		var id: Variant = row.get("id")
		if not (id is int or id is float) or not is_finite(id) or id < 0 or id >= 0xffffffff or id != floor(id):
			return -1
		if ids.has(int(id)): return -1
		ids[int(id)] = true
		if _normalize(str(row.rich.get("text", ""))).trim_suffix(".") != BY_ID: continue
		if found >= 0 or row.get("available") != true: return -1
		found = int(id)
	return found

static func _counter(line: String, key: String) -> int:
	var parts := line.split(":")
	if parts.size() != 2 or parts[0].strip_edges() != key:
		return -1
	var value := parts[1].strip_edges()
	return value.to_int() if value.length() <= 9 and value.is_valid_int() else -1

static func _lines(rich: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	if rich.get("text") is String:
		for raw in rich.text.replace("\r", "\n").split("\n", false):
			var line := _normalize(raw)
			if not line.is_empty():
				lines.append(line)
	return lines

static func _normalize(raw: String) -> String:
	var text := raw.strip_edges()
	if text.begins_with("[") and text.ends_with("]"):
		text = text.substr(1, text.length() - 2)
	return " ".join(text.replace("\t", " ").split(" ", false)).to_lower()
