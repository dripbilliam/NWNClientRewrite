extends RefCounted

const Preparation = preload("res://systems/native_data/spell_preparation.gd")
const DEFAULT_PATH := "user://native-spellbook-loadouts.cfg"
const SPELL_FIELDS := 3
const MAX_NAME_LENGTH := 40
const MAX_PROFILES := 20
const TIMEOUT_MS := 15000

var path := DEFAULT_PATH
var identity := ""
var cached_presets: Dictionary = {}
var active_scope: Array = []
var remaining: Array[Dictionary] = []
var awaiting: Dictionary = {}
var waiting_at := 0
var request_id := -1
var applied := 0
var status := ""

func set_identity(value: String) -> void:
	if identity == value: return
	stop()
	identity = value
	cached_presets.clear()
	status = ""

func active() -> bool: return not active_scope.is_empty()

static func class_rules(actor: Dictionary, rules, index: int) -> Dictionary:
	var classes: Array = actor.get("replicated", {}).get("stats", {}).get("classes", [])
	if index < 0 or index >= classes.size(): return {}
	var cls: Dictionary = classes[index]
	var row: Dictionary = rules.row("classes", int(cls.id))
	if rules.number(rules.cell(row, "MemorizesSpells"), 0) == 0: return {}
	return {"classRow":cls, "book":actor.get("playerState", {}).get("spellbooks", {}).get(str(index), {}),
		"school":int(cls.get("school", 0)), "domains":cls.get("domains", []).duplicate(), "index":index}

func _load() -> ConfigFile:
	var config := ConfigFile.new()
	config.load(path)
	return config

func presets(class_id: int) -> Array:
	if identity.is_empty() or class_id < 0: return []
	if not cached_presets.has(class_id):
		var value: Variant = _load().get_value(identity.sha256_text(), str(class_id), [])
		cached_presets[class_id] = value if value is Array else []
	return cached_presets[class_id]

func save(name: String, actor: Dictionary, rules, index: int) -> String:
	var resolved := class_rules(actor, rules, index)
	if identity.is_empty() or resolved.is_empty(): return "This character’s memorization loadouts are unavailable."
	name = name.strip_edges()
	if name.is_empty() or name.length() > MAX_NAME_LENGTH: return "Enter a loadout name up to %d characters." % MAX_NAME_LENGTH
	var memory: Dictionary = resolved.book.get("memorized", {})
	var slots: Array = []
	for level in 10:
		var pool: Array = memory.get(str(level), [])
		for index_at in mini(256, pool.size()):
			var row := {"classIndex":index, "level":level, "slot":index_at}
			slots.append({"level":level, "slot":index_at, "spell":Preparation.slot(actor, row).slice(0, SPELL_FIELDS)})
	if slots.is_empty(): return "Wait for the server to send this class’s preparation slots."
	var class_id := int(resolved.classRow.id)
	var config := ConfigFile.new()
	var read_error := config.load(path)
	if read_error != OK and read_error != ERR_FILE_NOT_FOUND: return "Saved spellbook loadouts are unreadable."
	var section := identity.sha256_text()
	var key := str(class_id)
	var entries: Variant = config.get_value(section, key, [])
	if not entries is Array: return "Saved spellbook loadouts are unreadable."
	var existing: int = entries.find_custom(func(row): return row is Dictionary and str(row.get("name", "")).nocasecmp_to(name)==0)
	if existing == -1 and entries.size() >= MAX_PROFILES: return "A class can have up to %d memorization loadouts." % MAX_PROFILES
	var record := {"name":name, "school":resolved.school, "domains":resolved.domains, "slots":slots}
	if existing == -1: entries.append(record)
	else: entries[existing] = record
	config.set_value(section, key, entries)
	var temp := path + ".tmp"
	var result := config.save(temp)
	if result == OK:
		result = DirAccess.rename_absolute(temp, path)
	if result != OK: return "Could not save the memorization loadout."
	cached_presets[class_id] = entries
	return ""

func preflight(actor: Dictionary, rules, index: int, preset: Dictionary) -> Dictionary:
	var resolved := class_rules(actor, rules, index)
	var result := {"writes":[] as Array[Dictionary], "error":""}
	if resolved.is_empty() or int(preset.get("school", -1)) != int(resolved.school) or preset.get("domains") != resolved.domains:
		result.error = "This loadout requires the class, school and domains it was saved with."
		return result
	var desired_rows: Variant = preset.get("slots")
	if not desired_rows is Array or desired_rows.is_empty() or desired_rows.size() > 2560:
		result.error = "This memorization loadout is incomplete."
		return result
	var seen: Dictionary = {}
	var available: Dictionary = {}
	var feats: Array = rules.feats(actor)
	for row in desired_rows:
		if not row is Dictionary or not row.get("level") is int or not row.get("slot") is int:
			result.error = "A saved preparation slot is invalid."
			return result
		var level := int(row.level)
		var slot := int(row.slot)
		var location := {"classIndex":index, "level":level, "slot":slot}
		var key := Preparation.key(location)
		var now := Preparation.slot(actor, location)
		if level < 0 or level >= 10 or slot < 0 or slot > 255 or seen.has(key) or now.is_empty():
			result.error = "A saved preparation slot is no longer available."
			return result
		seen[key] = true
		var desired: Variant = row.get("spell")
		if not desired is Array or desired.size() != SPELL_FIELDS or not desired[0] is int or not desired[1] is int or not desired[2] is bool:
			result.error = "A saved preparation is invalid."
			return result
		if now.slice(0, SPELL_FIELDS) == desired: continue
		var write: Dictionary
		if int(desired[0]) == -1:
			write = Preparation.command(location, int(now[0]), int(now[1]), bool(now[2]), rules.meta_cost)
			write.clear = true
		else:
			var meta := int(desired[1])
			var meta_feat: int = {0:0, 1:11, 2:12, 4:25, 8:29, 16:33, 32:37}.get(meta, -1)
			var base_level: int = level - int(rules.meta_cost(meta))
			var candidate_key := Vector2i(base_level, meta)
			if not available.has(candidate_key):
				available[candidate_key] = rules.known_spell_candidates(resolved.classRow, index, base_level, meta, resolved.book.get("known", []))
			var choice := Vector2i(int(desired[0]), int(desired[2]))
			if int(desired[0]) < 0 or meta_feat < 0 or meta_feat != 0 and not feats.has(meta_feat) \
					or bool(desired[2]) and base_level < 1 or not available[candidate_key].has(choice):
				result.error = "A saved spell is no longer available for its slot."
				return result
			write = Preparation.command(location, int(desired[0]), meta, bool(desired[2]), rules.meta_cost)
		result.writes.append({"write":write, "before":now.slice(0, SPELL_FIELDS), "expected":desired.duplicate()})
	return result

func begin(actor: Dictionary, rules, index: int, preset: Dictionary, scope: Array) -> void:
	var plan := preflight(actor, rules, index, preset)
	if not str(plan.error).is_empty():
		status = plan.error
		return
	if plan.writes.is_empty():
		status = "This loadout already matches the server’s slots."
		return
	applied = 0
	active_scope = scope.duplicate()
	remaining.assign(plan.writes)
	status = "Applying memorization loadout…"

func advance(actor: Dictionary, scope: Array, preparation, now: int) -> Dictionary:
	if not active(): return {}
	if scope != active_scope:
		stop("Character or area changed.")
		return {}
	if not awaiting.is_empty():
		var actual := Preparation.slot(actor, awaiting.write).slice(0, SPELL_FIELDS)
		if actual == awaiting.expected:
			applied += 1
			awaiting.clear()
			request_id = -1
			status = "Confirmed %d slot changes…" % applied
		elif actual != awaiting.before or now - waiting_at >= TIMEOUT_MS:
			stop("The server did not confirm the requested slot.")
			return {}
		else: return {}
	if remaining.is_empty():
		stop("Loadout applied.")
		return {}
	var next: Dictionary = remaining.pop_front()
	if Preparation.slot(actor, next.write).slice(0, SPELL_FIELDS) != next.before:
		stop("Preparation slots changed on the server.")
		return {}
	var outcome: Dictionary = preparation.submit(actor, scope, [next.write], now)
	if not str(outcome.error).is_empty() or outcome.requests.size() != 1:
		stop(str(outcome.get("error", "Preparation is unavailable.")))
		return {}
	awaiting = next
	waiting_at = now
	request_id = int(outcome.requests[0].requestId)
	return outcome.requests[0]

func reject(id: int, scope: Array, reason: String) -> void:
	if active() and scope == active_scope and id == request_id: stop(reason)

func stop(reason: String = "") -> void:
	if active() and not reason.is_empty():
		status = "%s Confirmed %d slot changes." % [reason, applied]
	active_scope.clear()
	remaining.clear()
	awaiting.clear()
	request_id = -1
