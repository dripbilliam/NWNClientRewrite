extends RefCounted

static func build(actor: Dictionary, rules) -> Array[Dictionary]:
	var classes: Array = actor.get("replicated", {}).get("stats", {}).get("classes", [])
	var books: Dictionary = actor.get("playerState", {}).get("spellbooks", {})
	var results: Array[Dictionary] = []
	var names: Dictionary = {}
	for index: int in rules.spellbook_caster_indices(classes).slice(0, 8):
		var class_label: String = rules.title("classes", int(classes[index].id))
		var known: Array = books.get(str(index), {}).get("known", [])
		for level in 10:
			var seen: Dictionary = {}
			for candidate: Vector2i in rules.known_spell_candidates(classes[index], index, level, 0, known):
				var key := "%d:%d" % [candidate.x, candidate.y]
				if seen.has(key): continue
				seen[key] = true
				_append(results, rules, names, class_label, index, level, candidate.x, candidate.y != 0, [])
	return results

static func _append(results: Array[Dictionary], rules, names: Dictionary, class_label: String, index: int,
		level: int, id: int, domain: bool, family_path: Array) -> void:
	if not names.has(id): names[id] = rules.title("spells", id)
	results.append({"name":str(names[id]), "spellId":id, "className":class_label, "classIndex":index, "level":level,
		"domain":domain, "family_path":family_path})
	var branch := family_path.duplicate()
	branch.append(id)
	for child: int in rules.spell_children(id, family_path):
		if not branch.has(child):
			_append(results, rules, names, class_label, index, level, child, domain, branch)
