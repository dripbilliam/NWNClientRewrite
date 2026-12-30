extends RefCounted

# Received CNWCCreatureStats fields and physical rules rows. CX owns the class
# and domain walks, spell aggregation, targeting and all spellbook controls.
const BACKEND := &"NwnAlloy"
const DropTrace = preload("res://tools/alloy/frame_drop.gd")
const INVALID := 0x7f000000
const ABSENT_BYTE := 255
const Classes = preload("res://systems/native_data/creation_class_metadata.gd")
const Columns = preload("res://systems/native_data/creation_feat_tables.gd")
const Spells = preload("res://systems/native_data/creation_spells_snapshot.gd")
const Skills = preload("res://systems/native_data/pregame_skills.gd")
const Creature = preload("res://systems/native_data/creature_radial.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Interaction = preload("res://systems/native_interaction_policy.gd")

var ready := false
var world_input
var unassigned_known: Array = []
var _desktop
var _generation := -1
var _view := -1
var _player := INVALID
var _lifetime: Array = []
var _revision := -1
var _published: Array = []
var _text
var _spell_refs := {}
var _class_refs := {}
var _labels_changed := false

func setup(desktop) -> void:
	clear()
	_desktop = desktop

func clear() -> void:
	if _text != null:
		_text.override_changed.disconnect(_override_changed)
		_text = null
	_spell_refs.clear()
	_class_refs.clear()
	_labels_changed = false
	ready = false
	_generation = -1
	_view = -1
	_player = INVALID
	_lifetime.clear()
	_revision = -1
	_published.clear()
	unassigned_known.clear()

func _watch(text) -> void:
	_text = text
	text.override_changed.connect(_override_changed)

func _override_changed(ref: int) -> void:
	if _spell_refs.has(ref): _labels_changed = true
	if _class_refs.has(ref): _published.clear()

# A catalog replacement clears CX's native caches and retires its class array.
# Its labels use fetch_reference, which never expands custom tokens.
func _catalog_changed(text) -> bool:
	if _labels_changed or text.family_revision > _revision: return true
	if text.tables_revision <= _revision: return false
	for name in ["spells", "classes", "domains", "ruleset"]:
		if text.table_revision(name) > _revision: return true
	return false

func _player_tables_changed(text, actor: Dictionary) -> bool:
	if text.tables_revision <= _revision: return false
	if text.table_revision("racialtypes") > _revision: return true
	for name in _desktop.spell_rules.dependencies(actor):
		if text.table_revision(name) > _revision: return true
	return false

func sync(generation: int, view: int, actor: Dictionary) -> String:
	ready = false
	if not is_instance_valid(_desktop) or _desktop.closed or generation != _desktop.generation:
		return "Stale CX spellbook area"
	var ui = _desktop.owner_ui
	if actor.is_empty() or not ui.tables_ready: return ""
	if actor.get("id") != _desktop.actor_id or actor.get("objectType") != 5 \
			or not Interaction.eligible(actor, _desktop.area_id) or not Lifetime.matches(_desktop.actor(), Lifetime.token(actor)):
		return "Stale CX spellbook player"
	if _generation != generation or _view != view:
		clear()
		_watch(ui.text)
		_generation = generation
		_view = view
		_player = _desktop.actor_id
		_lifetime = Lifetime.token(actor)
	elif _player != _desktop.actor_id or not Lifetime.matches(actor, _lifetime):
		return "CX spellbook player changed without retiring the view"
	var data: Variant = actor.get("replicated", {})
	if not data is Dictionary: return "Malformed CX spellbook actor record"
	if not data.has("position") or not data.has("stats") or not actor.has("playerState"): return ""
	if not player_position().is_finite(): return "Invalid CX spellbook player position"
	if not data.stats is Dictionary or not actor.playerState is Dictionary: return "Malformed CX spellbook stats"
	var stats: Dictionary = data.stats
	if not stats.has("classes"): return ""
	if not stats.classes is Array or stats.classes.size() > 255: return "Invalid CX spellbook class list"
	var tables: Dictionary = ui.text.tables
	for key in ["spells", "classes", "domains", "ruleset", "racialtypes"]:
		if tables.get(key, {}).get("orderedRows", []).is_empty(): return "Unavailable CX spellbook table " + key
	for cls in stats.classes:
		if not cls is Dictionary: return "Malformed CX spellbook class"
		if not cls.has("id") or not cls.has("level"): return ""
		if not Creature.integer(cls.id, 255) or cls.id >= tables.classes.orderedRows.size() or not Creature.integer(cls.level, 255):
			return "Invalid CX spellbook class %s" % str(cls)
	if not _desktop.ensure_ability_tables(): return ""
	var state: Dictionary = actor.playerState
	var cache: Variant = actor.get("clientAbilityCache", {})
	var abilities: Variant = state.get("abilities")
	if not cache is Dictionary or abilities != null and not abilities is Dictionary:
		return "Malformed CX spellbook ability cache"
	var base: Variant = cache.get("base", abilities.get("base") if abilities is Dictionary else null)
	var bonus: Variant = cache.get("bonuses", [])
	var race: Variant = stats.get("racialType", stats.get("fieldD20"))
	var books: Variant = state.get("spellbooks", {})
	var feats: Variant = state.get("feats", [])
	var extra: Variant = state.get("bonusFeats", [])
	if not books is Dictionary or not feats is Array or not extra is Array: return "Malformed CX spellbook player pools"
	var catalog := ClassDB.class_has_method(BACKEND, &"cx_spell_catalog")
	var current: Variant = cache.get("current", abilities.get("current") if abilities is Dictionary else null)
	var facts := [stats.classes, race, base, bonus, feats, extra, books]
	if catalog: facts.append_array([current, cache.get("dex")])
	var replace_catalog := _catalog_changed(ui.text)
	if not replace_catalog and facts == _published and not _player_tables_changed(ui.text, actor):
		_revision = ui.text.revision
		ready = true
		return ""
	for id in feats + extra:
		if not Creature.integer(id, 65535): return "Malformed CX spellbook feat ID"
	var class_columns := Columns.columns(tables.classes)
	for cls in stats.classes:
		var caster := Columns.integer(tables.classes, int(cls.id), "SpellCaster", class_columns)
		if not caster.ready or not caster.ok: return "Missing SpellCaster for class %d" % int(cls.id)
		if int(caster.value) == 0 or not catalog and _exempt(int(cls.id)): continue
		if catalog:
			if current == null: return ""
			if not current is Array or current.size() != 6: return "Malformed CX spell gain abilities"
		if base == null or race == null: return ""
		if not Creature.integer(race, 65535): return "Malformed CX spellbook racial type"
		if not base is Array or base.size() != 6 or not bonus is Array or cache.has("bonuses") and bonus.size() != 6:
			return "Malformed CX spellbook casting abilities"
		for component in base + bonus + (current if catalog else []):
			if not (component is int or component is float) or not Creature.integer(component, 255) and not Creature.integer(-float(component), 128):
				return "Invalid CX spellbook ability byte"
		for source in stats.classes:
			var gain := Skills.table_name(tables.classes.orderedRows[int(source.id)], "StatGainTable")
			if not gain.is_empty() and tables.get(gain, {}).get("orderedRows", []).is_empty():
				return "Missing CX spellbook stat gains " + gain
		break
	var error := ""
	if replace_catalog:
		DropTrace.mark(DropTrace.SPELL_CATALOG if _revision < 0 else DropTrace.SPELL_RELOAD)
		error = _table(ui.text)
		if not error.is_empty(): return error
		_labels_changed = false
	_revision = ui.text.revision
	DropTrace.mark(DropTrace.SPELL_PLAYER)
	# The host starts a fresh class array. A failed refresh also invalidates
	# the old receipt, even if the next player record matches it exactly.
	_published.clear()
	_class_refs.clear()
	error = ClassDB.class_call_static(BACKEND, &"cx_spell_player", generation, view,
			PackedInt32Array(feats), PackedInt32Array(extra), stats.classes.size())
	if not error.is_empty(): return error
	unassigned_known.clear()
	for index in stats.classes.size():
		var book: Variant = books.get(str(index), books.get(index, {}))
		if not book is Dictionary: return "Malformed CX spellbook for class index %d" % index
		error = publish_class(actor, index, stats.classes[index], book, class_columns, _send_class)
		if not error.is_empty(): return "CX spellbook class index %d: %s" % [index, error]
	_published = facts.duplicate(true)
	DropTrace.mark(DropTrace.SPELLBOOK)
	ready = true
	return ""

# Physical spell rows, including empty sub-radial slots. CX owns the
# master and child checks. Retained builds consume the original 15 words.
static func spell_rows(text, labels: Array, fields: PackedInt32Array, with_feats: bool, refs: Dictionary = {}) -> String:
	var table: Dictionary = text.tables.spells
	var lookup := Columns.columns(table)
	for id in table.orderedRows.size():
		for key in ["Name", "SpellDesc"]:
			var ref := Columns.integer(table, id, key, lookup)
			if not ref.ready: return "Unresolved spell %d %s" % [id, key]
			if ref.ok:
				var strref := int(ref.value) & 0xffffffff
				refs[strref] = true
				labels.append(text.fetch_reference(strref).text)
			else: labels.append("")
		for key in ["IconResRef", "Range", "VS"]:
			var cell := Columns.cell(table, id, key, lookup)
			labels.append("" if cell.text == "****" else str(cell.text))
		var school := Columns.cell(table, id, "School", lookup)
		fields.append(Spells.SCHOOL_BYTES.get(str(school.text).left(1), ABSENT_BYTE))
		for key in ["TargetType", "Innate", "MetaMagic", "HostileSetting", "SpontaneouslyCast", "Master"]:
			var value := Columns.integer(table, id, key, lookup)
			if not value.ready: return "Unresolved spell %d %s" % [id, key]
			match key:
				"Master": fields.append(int(value.value) if value.ok else -1)
				"Innate": fields.append(int(value.value) & 255 if value.ok else ABSENT_BYTE)
				"TargetType": fields.append(int(value.value) & 65535)
				"MetaMagic": fields.append(int(value.value) & 255)
				_: fields.append(int(value.value))
		for slot in range(1, 9):
			var child := Columns.integer(table, id, "SubRadSpell%d" % slot, lookup)
			if not child.ready: return "Unresolved spell %d SubRadSpell%d" % [id, slot]
			fields.append(int(child.value) if child.ok else -1)
		if with_feats:
			var feat := Columns.integer(table, id, "FeatID", lookup)
			if not feat.ready: return "Unresolved spell %d FeatID" % id
			fields.append(int(feat.value) if feat.ok else 0)
	return ""

func _table(text) -> String:
	var labels: Array = []
	var fields := PackedInt32Array()
	var domains := PackedInt32Array()
	var costs := PackedInt32Array()
	var catalog := ClassDB.class_has_method(BACKEND, &"cx_spell_catalog")
	_spell_refs.clear()
	var error := spell_rows(text, labels, fields, catalog, _spell_refs)
	if not error.is_empty(): return error
	var table: Dictionary = text.tables.domains
	var lookup := Columns.columns(table)
	for id in table.orderedRows.size():
		for level in 10:
			var spell := Columns.integer(table, id, "Level_%d" % level, lookup)
			if not spell.ready: return "Unresolved domain %d spell level %d" % [id, level]
			domains.append(int(spell.value) if spell.ok else -1)
	for bit in [1, 2, 4, 8, 16, 32]: costs.append(_desktop.rules.meta_cost(bit))
	if catalog:
		return ClassDB.class_call_static(BACKEND, &"cx_spell_catalog", _generation, _view,
				labels, fields, costs, domains, text.tables.classes.orderedRows.size())
	return ClassDB.class_call_static(BACKEND, &"cx_spell_table", _generation, _view, labels, fields, costs, domains)

# The native minimum-ability getter exempts the same class enum as
# src/spell_book.js spellMinAbilityMet, before looking at SpellCaster.
static func _exempt(id: int) -> bool:
	return id >= 11 and id <= 26

func publish_class(actor: Dictionary, index: int, cls: Dictionary, book: Dictionary, lookup: Dictionary, send: Callable) -> String:
	var text = _desktop.rules.text
	var tables: Dictionary = text.tables
	var id := int(cls.id)
	var info := Classes.resolve(tables.classes, id, lookup)
	var catalog := ClassDB.class_has_method(BACKEND, &"cx_spell_catalog")
	var required := ["MemorizesSpells", "SpellbookRestricted", "PickDomains", "PickSchool"]
	if not catalog: required.append("MinCastingLevel")
	for key in required:
		if info.unknown.has(key): return "Unresolved class field " + key
	var row: Dictionary = info.fields
	var caster := Columns.integer(tables.classes, id, "SpellCaster", lookup)
	var player := Columns.integer(tables.classes, id, "PlayerClass", lookup)
	var ref := Columns.integer(tables.classes, id, "Name", lookup)
	if not caster.ready or not caster.ok or not player.ready or not ref.ready: return "Unresolved class metadata"
	if ref.ok: _class_refs[int(ref.value) & 0xffffffff] = true
	var title: String = text.fetch_reference(int(ref.value) & 0xffffffff).text if ref.ok else ""
	var school: Variant = cls.get("school", ABSENT_BYTE)
	var domains: Variant = cls.get("domains", [ABSENT_BYTE, ABSENT_BYTE])
	if not Creature.integer(school, 255) or int(row.PickSchool) != 0 and not cls.has("school"):
		return "Missing or malformed received school"
	if not domains is Array or domains.size() != 2 or not Creature.integer(domains[0], 255) \
			or not Creature.integer(domains[1], 255) or int(row.PickDomains) != 0 and not cls.has("domains"):
		return "Missing or malformed received domains"
	var fields := PackedInt32Array([id, int(cls.level), int(school), int(domains[0]), int(domains[1]), int(caster.value),
			int(row.MemorizesSpells), int(row.SpellbookRestricted), int(row.PickDomains)])
	if not catalog: fields.append(int(row.MinCastingLevel))
	var spell_levels := PackedInt32Array()
	var uses := PackedInt32Array()
	var known := PackedInt32Array()
	var slots := PackedInt32Array()
	var score := -1
	for key in ["slots", "usesLeft", "memorized"]:
		if not book.get(key, {}) is Dictionary: return "Invalid received " + key
	if not book.get("known", []) is Array: return "Invalid received known list"
	if int(caster.value) != 0:
		if catalog:
			var gain := Skills.table_name(tables.classes.orderedRows[id], "SpellGainTable")
			if not gain.is_empty() and tables.get(gain, {}).get("orderedRows", []).is_empty():
				return "Missing CX spell gain table " + gain
		if not _exempt(id):
			var ability := Classes.ABILITIES.find(row.SpellcastingAbil)
			score = _desktop.spell_rules.casting_score(actor, ability)
			if score < 0: return "Unresolved native casting ability for class %d" % id
		var columns := Columns.columns(tables.spells)
		for spell in tables.spells.orderedRows.size():
			var value := Spells.level(tables.spells, spell, row.SpellTableColumn, true, int(player.value) != 0, columns)
			if not value.ready: return "Unresolved spell %d column %s" % [spell, row.SpellTableColumn]
			spell_levels.append(int(value.value))
		# The server's GUI-known delta is a flat, ordered list. Each received
		# entry belongs to its active class column, including repeated entries.
		for spell in book.get("known", []):
			if not Creature.integer(spell, 0xffffffff) or int(spell) >= spell_levels.size():
				return "Missing active known spell %s" % str(spell)
			var level := spell_levels[int(spell)]
			if level == ABSENT_BYTE:
				unassigned_known.append([index, int(spell)])
				continue
			if level >= 10: return "Invalid known spell %d level %d" % [int(spell), level]
			known.append(level)
			known.append(int(spell))
	for level in 10:
		var key := str(level)
		var left: Variant = book.get("usesLeft", {}).get(key, 0)
		var count: Variant = book.get("slots", {}).get(key, 0)
		var memory: Variant = book.get("memorized", {}).get(key, [])
		if not Creature.integer(left, 255): return "Invalid remaining uses at level %d" % level
		if not Creature.integer(count, 255) or not memory is Array or memory.size() != int(count):
			return "Prepared count differs from received slots at level %d" % level
		uses.append(int(left))
		uses.append(int(_exempt(id) or score >= 0 and _desktop.spell_rules.casting_minimum_met(score, level)))
		if catalog and int(caster.value) != 0:
			var getter = _desktop.spell_rules
			getter.errors.clear()
			uses.append(getter.spell_gain(actor, index, level))
			if not getter.errors.is_empty(): return str(getter.errors[0])
		for slot in memory.size():
			var value: Variant = memory[slot]
			if value == null:
				slots.append_array(PackedInt32Array([level, slot, -1, 0, 0, 0]))
				continue
			if not value is Dictionary or value.get("index") != slot or value.get("level") != level \
					or not Creature.integer(value.get("spell"), 0xffffffff) or not Creature.integer(value.get("metamagic"), 255) \
					or not _bit(value.get("domain")) or not _bit(value.get("ready")):
				return "Malformed prepared spell at level %d slot %d" % [level, slot]
			slots.append_array(PackedInt32Array([level, slot, int(value.spell), int(value.metamagic), int(value.domain), int(value.ready)]))
	return send.call(index, title, fields, spell_levels, uses, known, slots)

func _send_class(index: int, title: String, fields: PackedInt32Array, spell_levels: PackedInt32Array,
		uses: PackedInt32Array, known: PackedInt32Array, slots: PackedInt32Array) -> String:
	return ClassDB.class_call_static(BACKEND, &"cx_spell_class", _generation, _view, index, title,
			fields, spell_levels, uses, known, slots)

static func _bit(value: Variant) -> bool:
	return value is bool or Creature.integer(value, 1)

func _current() -> bool:
	return is_instance_valid(_desktop) and not _desktop.closed and _desktop.generation == _generation \
			and _desktop.actor_id == _player and Lifetime.matches(_desktop.actor(), _lifetime) \
			and Interaction.eligible(_desktop.actor(), _desktop.area_id)

static func _position(source: Dictionary) -> Vector3:
	if not source.get("replicated") is Dictionary: return Vector3.INF
	var position: Variant = source.replicated.get("position")
	if not position is Array or position.size() != 3: return Vector3.INF
	for axis in position:
		if not (axis is int or axis is float) or not is_finite(axis): return Vector3.INF
	return Vector3(position[0], position[1], position[2])

func player_position() -> Vector3:
	return _position(_desktop.actor()) if _current() else Vector3.INF

func hovered_id() -> int:
	if not ready or not _current() or not is_instance_valid(world_input) \
			or world_input.registry != _desktop.owner_ui.world_registry:
		return INVALID
	var hover := int(world_input.presented_hover)
	return hover if hover >= 0 else INVALID

func window_key(name: String) -> int:
	if not _current(): return -1
	var key := OS.find_keycode_from_string(name)
	return 0 if key == KEY_UNKNOWN else int(key)

func window_key_down(code: int) -> int:
	return int(_current() and code > 0 and code != KEY_UNKNOWN and Input.is_physical_key_pressed(code))

func window_key_name(code: int) -> Variant:
	if not _current(): return null
	return OS.get_keycode_string(code) if code > 0 and code != KEY_UNKNOWN else ""

func target(id: int) -> Array:
	if not ready or not _current() or id == INVALID or id <= 0: return []
	var ui = _desktop.owner_ui
	var source: Dictionary = _desktop.objects.get(id, {})
	if source.get("id") != id or not Interaction.eligible(source, _desktop.area_id): return []
	var type := int(source.objectType)
	if id != _player:
		var registry = ui.world_registry
		if not is_instance_valid(registry) or not registry._owner_pickable(id) \
				or registry.entities[id].get("type") != type or not registry.target_reveal_admitted(id, registry.native_owners[id]):
			return []
	var position := _position(source)
	if not position.is_finite(): return []
	if type == 5 and id != _player and not source.replicated.has("reaction"): return []
	var reaction: Variant = source.replicated.get("reaction", 0)
	if not Creature.integer(reaction, 255): return []
	var title: String = ui.text.name(null, id) if type != 5 else ""
	if type == 5:
		var stored: Dictionary = ui.actor_names.name(source, ui.actor_name_context())
		title = str(stored.get("name", ""))
	return [type, int(reaction), title, position]
