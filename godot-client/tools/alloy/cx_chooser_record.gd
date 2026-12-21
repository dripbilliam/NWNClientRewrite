extends Node
## PRE_PLAYMOD's selected character. Only the approved preview ticket and
## active game tables supply the pregame record worker. CX owns its controls.
const BACKEND := &"NwnAlloy"
const Worker = preload("res://systems/native_data/character_picker_work.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Values = preload("res://systems/native_data/character_record_values.gd")
const Details = preload("res://systems/native_data/pregame_record_details.gd")
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Summary = preload("res://systems/native_data/character_summary_layout.gd")
const DETAIL_FONT := "ttf fnt_default 14"
const Entries = preload("res://systems/native_data/character_record_entries.gd")

# An original summary row changes the radio selection while retaining the
# last real spell's description and scroll. Keep those two indices separate.
class Page:
	var selected := -1
	var help_index := -1
	var detail_top := 0
	var list_top := 0

var entries: Array = []
var selected: int:
	get: return _pages[_page].selected if _page > 0 else -1
var help_index: int:
	get: return _pages[_page].help_index if _page > 0 else -1
var revision := 0
var _pages: Array[Page] = [Page.new(), Page.new(), Page.new(), Page.new()]
var _select_dirty := false
var _help_dirty := false

var work := Worker.new()
var _chooser
var _lobby
var _view := -1
var _page := -1
var _source: Array = []
var _dirty := false

func setup(chooser) -> void:
	_chooser = chooser
	_lobby = chooser.owner_ui
	add_child(work)
	work.completed.connect(_prepared)

func _reset_pages() -> void:
	revision += 1
	for index in _pages.size(): _pages[index] = Page.new()
	entries.clear()
	_select_dirty = false
	_help_dirty = false

func retire() -> void:
	_reset_pages()
	work.retire()
	_source.clear()
	_view = -1
	_page = -1
	_dirty = false

func close() -> void:
	retire()
	work.close()
	_chooser = null
	_lobby = null

func _current() -> bool:
	return is_instance_valid(_chooser) and _chooser.is_current() and _chooser.page_index == 0

func _scope() -> Array:
	return [_lobby.connection, _chooser._data_epoch, _lobby.state.get("selected"), _chooser.interaction_epoch,
			_lobby.native_preview.accepted]

func _preview() -> Dictionary:
	if _chooser._selected < 0: return {}
	var packet: Variant = _lobby.state.get("preview")
	if not packet is Dictionary: return {}
	if packet.get("format") == "native-bic-file-v1":
		var reader = _lobby.native_preview
		if not reader.error.is_empty() or reader.accepted != reader.wanted or reader.accepted.size() != 6 \
				or reader.accepted[0] != _lobby.connection or reader.accepted[1] != _lobby.state.get("selected") \
				or reader.accepted[2] != packet.get("sha256") or reader.accepted[3] != reader.language \
				or reader.accepted[4] != packet.get("path") or reader.accepted[5] != packet.get("bytes"): return {}
	return _lobby.record_preview()

func _row() -> Dictionary:
	return _chooser._choices[_chooser._selected] if _chooser._selected >= 0 else {}

func refresh() -> void:
	if not _current():
		if not _source.is_empty():
			work.retire()
			_source.clear()
		return
	var text = _chooser.text_owner
	var scope := _scope()
	var value := _preview()
	var next := [scope, text.revision, _row(), value]
	if next == _source: return
	_reset_pages()
	_chooser._lists[1].top = 0
	_chooser._lists[2].top = 0
	_source = next
	work.observe(scope, value, text.tables, text.revision)
	_dirty = true

func _prepared() -> void:
	if not _current() or work.wanted.is_empty():
		work.retire()
		_source.clear()
		return
	if work.wanted[0] != _scope() or work.wanted[1] != _chooser.text_owner.revision:
		refresh()
		return
	var ui = _chooser._session.gameplay_ui
	for name in work.result.get("dependencies", []):
		if ui.text.tables.has(name) or ui.table_jobs.values().has(name): continue
		ui.request_startup_table(name)
		if ui.table_jobs.get(-1) == name:
			_chooser._fail("requesting a character record table")
			return
	_dirty = true

func _available() -> int:
	# PRE_PLAYMOD admits the Feats tab even for an empty list.
	var mask := (1 << 0) | (1 << 2)
	if work.result.get("skills", {}).get("ready", false): mask |= 1 << 1
	if work.result.get("spells", {}).get("ready", false): mask |= 1 << 3
	return mask

func enabled() -> int:
	if not _current() or not _lobby.can_select() or not _lobby.native_selection.is_empty(): return 0
	return _available()

func choose_page(index: int) -> void:
	if index < 0 or index > 3 or _chooser.record_index == index or not (enabled() & (1 << index)): return
	_chooser.record_index = index
	_chooser.presented = false

func admits(index: int) -> bool:
	return _page > 0 and _view == _chooser.view and _page == _chooser.record_index and not _dirty \
			and index >= 0 and index < entries.size() and (enabled() & (1 << _page)) != 0 \
			and not _source.is_empty() and _source[0] == _scope() and _source[1] == _chooser.text_owner.revision

func select(index: int) -> void:
	if not _chooser._interactive() or not admits(index): return
	_pages[_page].selected = index
	_select_dirty = true
	if not entries[index].get("summary", false):
		_pages[_page].help_index = index
		_help_dirty = true
		_chooser._lists[1].top = 0

func _word(ref: int) -> String:
	return _chooser.text_owner.raw({"strRef":ref})

func hint(slot: int) -> String:
	return _word(Summary.TAB_REFS[slot - 16]) if slot in [16, 17, 18, 19] and _current() else ""

func _field(hook: String, value: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_record_field", _view, hook, value)

func _heading(value: Dictionary, model: Dictionary) -> String:
	var classes := PackedStringArray()
	if model.get("ready", false):
		var race_name: String = model.subrace
		if race_name.is_empty(): race_name = _chooser.rules.title("racialtypes", int(model.race))
		var compact: bool = model.classes.size() > 3
		for item in model.classes:
			var caption: String = _chooser.class_caption(int(item.id), compact)
			classes.append(caption + " " + str(item.level) if compact else caption + " (" + str(item.level) + ")")
		return race_name + ", " + _word(int(model.alignmentRef)) + "\n" + (", " if compact else "\n").join(classes) + "\n"
	var race := str(value.get("subrace", ""))
	if race.is_empty() and value.has("race") and _chooser.text_owner.tables.has("racialtypes"):
		race = _chooser.rules.title("racialtypes", int(value.race))
	if value.has_all(["lawChaos", "goodEvil"]):
		var law := int(value.lawChaos)
		var good := int(value.goodEvil)
		var alignment := _word(112 + (2 if law < 31 else 0 if law > 69 else 1) * 3 + (2 if good < 31 else 0 if good > 69 else 1))
		if not alignment.is_empty(): race = alignment if race.is_empty() else race + ", " + alignment
	if not race.is_empty(): classes.append(race)
	for item in value.get("classes", []):
		var level := Values.integer_text(item.get("level"))
		var caption: String = _chooser.class_caption(int(item.id))
		classes.append(caption + ("" if level.is_empty() else " (" + level + ")"))
	return "\n".join(classes)

func _abilities(value: Dictionary, model: Dictionary) -> String:
	var source: Dictionary = value.get("abilities", {})
	for i in Values.KEYS.size():
		var key: String = Values.KEYS[i]
		var prefix := key.to_lower()
		var score: Variant = source.get(key)
		var modifier: Variant = null
		if model.get("ready", false):
			if model.abilities.size() != Values.KEYS.size() or model.abilities[i].key != key:
				return "Invalid pregame character ability slots"
			score = model.abilities[i].score
			modifier = model.abilities[i].modifier
		elif score != null:
			modifier = Values.modifier(int(score), _chooser.text_owner.tables)
		var error := _field("l" + Rules.ABILITIES[i].to_lower(), _word(Values.LABEL_REFS[i]))
		if not error.is_empty(): return error
		error = _field(prefix + "stat", Values.integer_text(score))
		if not error.is_empty(): return error
		error = _field(prefix + "mod", Values.integer_text(modifier))
		if not error.is_empty(): return error
	return ""

func _vitals(value: Dictionary, model: Dictionary) -> String:
	var imported: Dictionary = model if model.get("ready", false) else value.get("recordSource", {})
	var hp := ""
	if imported.has_all(["currentHP", "maximumHP"]):
		hp = Values.integer_text(imported.currentHP) + "/" + Values.integer_text(imported.maximumHP)
	elif value.has_all(["currentHitPoints", "hitPoints"]):
		hp = Values.integer_text(value.currentHitPoints) + "/" + Values.integer_text(value.hitPoints)
	var error := _field("hitpoints", hp)
	if not error.is_empty(): return error
	error = _field("armorclass", Values.integer_text(imported.get("armorClass", value.get("armorClass"))))
	if not error.is_empty(): return error
	error = _field("lac", "" if value.is_empty() else _word(321))
	if not error.is_empty(): return error
	error = _field("lhp", "" if value.is_empty() else _word(320))
	if not error.is_empty(): return error
	var xp := Values.integer_text(model.get("experience", value.get("experience")))
	error = _field("experience", "" if xp.is_empty() else _word(314) + ": " + xp)
	if not error.is_empty(): return error
	var next := Values.integer_text(model.get("nextExperience"))
	if int(model.get("nextMaximumRef", -1)) >= 0: next = _word(model.nextMaximumRef)
	return _field("nextlevel", "" if next.is_empty() else _word(315) + ": " + next)

func _statistics(value: Dictionary, model: Dictionary) -> String:
	var error := _field("racealignclass", _heading(value, model))
	if not error.is_empty(): return error
	error = _abilities(value, model)
	if not error.is_empty(): return error
	error = _vitals(value, model)
	if not error.is_empty(): return error
	var body := ""
	if model.get("ready", false):
		body = "\n".join(Details.markup(model.details, _word))
	elif value.has("description"):
		body = _chooser.text_owner.resolve(value.description, -1)
	var encoded := Encoding.encode(body, 0, true, true)
	if not encoded.ready or encoded.bytes.has(0): return "Invalid character chooser details in the active code page"
	return ClassDB.class_call_static(BACKEND, &"pre_record_details", _view, DETAIL_FONT, encoded.bytes)

func _entries() -> Array:
	var rules = _chooser.rules
	match _page:
		1:
			var skills: Dictionary = work.result.get("skills", {})
			if not skills.get("ready", false): return []
			return rules.decorate_record_entries(skills.entries.duplicate(true), "skills", 1, true)
		2:
			var value := _preview()
			return rules.record_feat_entries(value.get("feats", []), value.get("bonusFeats", []), true)
		3:
			var spells: Dictionary = work.result.get("spells", {})
			if not spells.get("ready", false): return []
			var rows: Array = spells.entries.duplicate(true)
			for entry in rows:
				if entry.summary:
					entry.name = _word(int(entry.nameRef))
					entry.description = PackedByteArray()
				else:
					var id := int(entry.id)
					var spell: Dictionary = rules.row("spells", id)
					entry.name = _word(Rules.number(Rules.cell(spell, "Name"), 4294967295))
					entry.icon = rules.icon("spells", id)
					entry.description = rules.record_description("spells", id, true)
			return Entries.ordered(rows)
	return []

func _description(index: int) -> String:
	if index < 0 or index >= entries.size(): return "Stale character record selection"
	var entry: Dictionary = entries[index]
	if not entry.description is PackedByteArray or entry.description.has(0):
		return "Invalid pregame character description in the active code page"
	return ClassDB.class_call_static(BACKEND, &"pre_record_description", _view, _page, index,
			int(entry.id), entry.description)

func _submit_selection() -> String:
	if _page <= 0 or not _select_dirty: return ""
	# Restore original help first when returning to a selected summary.
	if _help_dirty and help_index != selected:
		var error := _description(help_index)
		if not error.is_empty(): return error
	_help_dirty = false
	_select_dirty = false
	return _description(selected)

func _publish_entries() -> String:
	entries = _entries()
	var error: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", _view, 2, entries.size(), -1)
	if not error.is_empty(): return error
	for index in entries.size():
		var entry: Dictionary = entries[index]
		var icon := str(entry.icon)
		var score := Values.integer_text(entry.value) if _page == 1 else ""
		error = ClassDB.class_call_static(BACKEND, &"pre_record_row", _view, _page, index,
				int(entry.id), str(entry.name), "" if icon == "****" else icon, score, int(entry.get("lostAbilities", false)))
		if not error.is_empty(): return error
	_select_dirty = selected >= 0
	_help_dirty = help_index >= 0
	error = _submit_selection()
	if not error.is_empty(): return error
	return _chooser.prepare_scroll(2)

func sync(view: int) -> String:
	var page: int = _chooser.record_index if _chooser.page_index == 0 else -1
	if _page == page and _view == view and (page == -1 or not _dirty): return _submit_selection()
	# Replacing this record retires its own native controls and their picks.
	_chooser.presented = false
	revision += 1
	if _page >= 0:
		_pages[_page].detail_top = _chooser._lists[1].top
		_pages[_page].list_top = _chooser._lists[2].top
	_view = view
	_page = page
	_dirty = false
	entries.clear()
	if page < 0: return ClassDB.class_call_static(BACKEND, &"pre_record_begin", view, -1, 0, "", "")
	_chooser._lists[1].top = _pages[page].detail_top
	_chooser._lists[2].top = _pages[page].list_top
	var value := _row().duplicate()
	value.merge(_preview(), true)
	var title := ""
	if not value.is_empty():
		var player: String = _chooser.text_owner.name({"firstName":value.get("firstName", {}),
				"lastName":value.get("lastName", {})}, -1)
		if player.is_empty(): player = str(value.get("label", ""))
		title = _word(0xf182) + ", " + player
	var portrait: String = _chooser.rules.portrait({"replicated":value}, 4) if page == 0 else ""
	var error: String = ClassDB.class_call_static(BACKEND, &"pre_record_begin", view, page, _available(), title, portrait)
	if not error.is_empty(): return error
	if page == 0: error = _statistics(value, work.result.get("record", {}))
	else: error = _publish_entries()
	if not error.is_empty(): return error
	return _chooser.prepare_scroll(1)
