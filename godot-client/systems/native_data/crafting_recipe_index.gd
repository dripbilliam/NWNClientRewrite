extends RefCounted
## Search the offline catalogue. Equal matches retain the source's alphabetical order.
const Data = preload("res://systems/native_data/crafting_recipe_data.gd")
static var _search_text := PackedStringArray()

static func search(query: String, limit := 30) -> Array:
	var tokens := query.to_lower().replace("\t", " ").replace("\r", " ").replace("\n", " ").split(" ", false)
	if tokens.is_empty() or limit <= 0:
		return []
	if _search_text.is_empty():
		for row: Array in Data.RECIPES:
			var group: Array = Data.GROUPS[row[2]]
			_search_text.append(("%s %s %s %s" % [row[1], row[0], group[0], group[1]]).to_lower())

	var needle := " ".join(tokens)
	var exact_id := []
	var exact_name := []
	var prefixes := []
	var other := []
	for i in _search_text.size():
		if not _contains_all(_search_text[i], tokens):
			continue
		var row: Array = Data.RECIPES[i]
		var id := str(row[0])
		var title: String = row[1].to_lower()
		if id == needle:
			exact_id.append(row)
		elif title == needle:
			exact_name.append(row)
		elif title.begins_with(needle) or id.begins_with(needle):
			prefixes.append(row)
		else:
			other.append(row)

	var results := []
	for bucket in [exact_id, exact_name, prefixes, other]:
		for row: Array in bucket:
			var group: Array = Data.GROUPS[row[2]]
			results.append({"name": row[1], "id": row[0], "skillName": group[0], "categoryName": group[1]})
			if results.size() >= limit:
				return results
	return results

static func _contains_all(text: String, tokens: PackedStringArray) -> bool:
	for token in tokens:
		if not text.contains(token):
			return false
	return true
