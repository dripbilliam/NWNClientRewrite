extends RefCounted
## Compare the public crafting page with CraftingMenu's five GETs. Page data URLs
## use its website build and the "2 Ingot (Bronze)" Smithing recipe.
const HOSTS := ["nwnarelith.com", "astrolabe.nwnarelith.com"]
const PAGES := "/_next/data/dUq4pBnh_8dy1C2Nz3to_/crafting"
enum { SKILLS, RECIPES, INPUTS, CATEGORIES, DETAIL, PAGE }
const ROUTES := [
	["Skills", "/api/crafting/skills", "Skill IDs, names and recipe counts"],
	["Recipes", "/api/crafting/recipes", "Recipe IDs, skills, categories, costs, inputs and outputs"],
	["Ingredients", "/api/crafting/inputs", "Ingredient names"],
	["Smithing categories", PAGES + "/4.json?skillID=4", "Category IDs, names and recipe counts for Smithing"],
	["Recipe details", PAGES + "/4/121/1076.json?skillID=4&categoryID=121&recipeID=1076",
		"Recipe 1076, category name and item quantities"],
	["Crafting page", "/crafting", "The Crafting Compendium web page (HTML)"],
]
const PREVIEW_LIMIT := 3000

static func url(index: int, host: int) -> String:
	return "https://" + HOSTS[0 if index == PAGE else host] + ROUTES[index][1]

static func inspect(index: int, code: int, body: String) -> Dictionary:
	if code < 200 or code >= 300:
		var message := "The site returned an HTTP error."
		if code == 403:
			message = "Forbidden. The site refused this request."
			if body.contains("<title>Just a moment"):
				message = "Forbidden. The site returned a browser challenge."
		if code == 404 and index in [CATEGORIES, DETAIL]:
			message = "Page data not found. The website build or sample ID may have changed."
		return failure(message, body)
	if index == PAGE:
		if not body.contains("Crafting Compendium") or not body.contains("<html"):
			return failure("Could not find the Crafting Compendium in the response.", body)
		return {"ok": true, "message": "Found the Crafting Compendium page.", "preview": preview(body)}
	var json := JSON.new()
	if json.parse(body) != OK:
		return failure("Expected JSON but received an empty or invalid document.", body)
	var data: Variant = json.data
	if index in [CATEGORIES, DETAIL]:
		var key := "categories" if index == CATEGORIES else "recipe"
		if not data is Dictionary or not data.get("pageProps") is Dictionary or not data.pageProps.has(key):
			return failure("Missing pageProps." + key, body)
		data = data.pageProps[key]
	if index == DETAIL:
		if not data is Dictionary or data.get("id") != 1076 or data.get("skill") != 4 or data.get("category") != 121:
			return failure("Expected Smithing recipe 1076 in category 121.", body)
		if not named(data) or not data.get("categoryName") is String:
			return failure("Recipe name or categoryName is missing.", body)
		for key in ["input", "output"]:
			if not data.get(key) is Array or data[key].is_empty():
				return failure("Missing or empty recipe." + key, body)
			for item in data[key]:
				if not named(item) or not number(item.get("quantity")):
					return failure("Expected a name and quantity on each " + key + ".", body)
		return success("Recipe 1076 includes input and output quantities.", data)
	if not data is Array or data.is_empty():
		return failure("Expected a nonempty list.", body)
	for i in data.size():
		var problem := row_problem(index, data[i])
		if not problem.is_empty():
			return failure("Record %d: %s" % [i + 1, problem], JSON.stringify(data[i], "  ", false))
	var count: int = mini(data.size(), 2 if index == RECIPES else 8)
	var summary := "%d records match the expected fields." % data.size()
	if count < data.size(): summary += " Showing the first %d." % count
	return success(summary, data.slice(0, count))

static func named(row: Variant) -> bool:
	return row is Dictionary and row.get("name") is String and not row.name.strip_edges().is_empty()

static func number(value: Variant) -> bool:
	return value is float or value is int

static func row_problem(index: int, row: Variant) -> String:
	if not named(row): return "Missing or empty name."
	if index == INPUTS: return ""
	if not number(row.get("id")): return "Expected a numeric id."
	if index == RECIPES:
		for field in ["skill", "category", "cp", "dc", "value"]:
			if not number(row.get(field)): return "Expected a numeric " + field + "."
		for field in ["inputs", "outputs"]:
			if not row.get(field) is Array: return "Expected an array of " + field + "."
			for item in row[field]:
				if not item is String and not named(item): return "Expected item names in " + field + "."
	elif not number(row.get("count")):
		return "Expected a numeric count."
	return ""

static func failure(message: String, body: String) -> Dictionary:
	return {"ok": false, "message": message, "preview": preview(body)}

static func success(message: String, data: Variant) -> Dictionary:
	return {"ok": true, "message": message, "preview": preview(JSON.stringify(data, "  ", false))}

static func preview(body: String) -> String:
	if body.is_empty(): return "(empty body)"
	return body if body.length() <= PREVIEW_LIMIT else body.left(PREVIEW_LIMIT) + "\n[preview truncated]"
