extends "res://tools/alloy/cx_creation_edits.gd"
## CG_SKILLS keeps the model's localized ordering. Only the skill's 2DA id
## goes to the draft callback, regardless of its position in that order.
const SKILLS := 24
const SkillText = preload("res://systems/native_data/creation_skill_text.gd")
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "", "title",
		"helptitle", "helpbody", "skillsbuttonbox", "cg_skills", "ptsremainingbox",
		"costbox", "tguilabel", "tguilabel2", "tguilabel3"]
const VIEWPORT := 28
const SKILL_DOWN := 2000
const SKILL_UP := 3000
const RANK := 4000

var busy := false
var _status_help := false
var selected := -1
var _rows_dirty := true
var _rank_changes: Dictionary = {}

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, SKILLS, "skills", true, "package-configuration")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_edits(value, recommended, active_text, ticket)
	if level_stage.is_empty(): catalog = _creator.ui.catalog
	selected = -1

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and is_instance_valid(_creator.ui) \
			and catalog == _creator.ui.catalog

func _phase_current() -> bool:
	return super._phase_current() or (busy and _creator.phase == "skills-preparing" and _front.skills_applying)

func dismiss() -> void:
	super.dismiss()
	busy = false
	_status_help = false
	_lists[0].top = 0
	_rank_changes.clear()

func set_busy(value: bool, message: String = "") -> void:
	if not is_current() or busy == value: return
	retire_input()
	busy = value
	if level_stage == "skills":
		_status_help = not message.is_empty()
		help_prefix = message
		if not _status_help: show_help()
		_shown_help.clear()
		presented = false

func _blocked() -> bool:
	# Level Up retains Cancel and Escape during recommendation.
	return (busy and level_stage.is_empty()) or super._blocked()

func update_model(value: Dictionary) -> void:
	if not is_current(): return
	if not value.get("ready", false) or not model.get("ready", false) or model.entries != value.entries:
		presented = false
		selected = -1
		cost = ""
		help_prefix = ""
		_lists[0].top = 0
		_rows_dirty = true
	elif not _rows_dirty:
		for index in value.entries.size():
			var id: int = value.entries[index].id
			if model.details[id].rank != value.details[id].rank: _rank_changes[index] = true
	super.update_model(value)

func _initialize() -> String:
	if data_text == null: return "Missing CG_SKILLS text"
	var issue := super._initialize()
	if not issue.is_empty(): return issue
	_rows_dirty = true
	return prepare_scroll(0)

func _caption_slots() -> Array:
	return [0, 1, 2, 4, 11, 12, 13]

func _help_sources() -> Array:
	if _status_help or not model.get("ready", false): return [-1, -1]
	if selected < 0: return SkillText.GENERAL.duplicate()
	var entry: Dictionary = model.entries[selected]
	return [int(entry.title), int(entry.description)] if entry.enabled else SkillText.UNAVAILABLE.duplicate()

func show_help() -> void:
	if selected < 0 or not model.get("ready", false): return
	_status_help = false
	var entry: Dictionary = model.entries[selected]
	var prefix := ""
	if entry.enabled:
		var detail: Dictionary = model.details[entry.id]
		prefix = SkillText.prefix(detail, data_text)
		cost = str(int(detail.cost))
		_values_dirty = true
	if prefix != help_prefix: _shown_help.clear()
	help_prefix = prefix

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not (first or _values_dirty): return issue
	var ready: bool = model.get("ready", false)
	issue = _label(9, str(int(model.points)) if ready else "")
	if not issue.is_empty(): return issue
	issue = _label(10, cost if ready else "")
	if issue.is_empty(): _values_dirty = false
	return issue

func _rank(index: int) -> String:
	return str(int(model.details[model.entries[index].id].rank))

func _publish_rows() -> String:
	var issue: String
	if _rows_dirty:
		presented = false
		var count: int = model.entries.size() if model.get("ready", false) else 0
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, count, selected)
		if not issue.is_empty(): return issue
		for index in count:
			var entry: Dictionary = model.entries[index]
			issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index,
					int(entry.enabled), entry.name, entry.icon, _rank(index), "", "", "")
			if not issue.is_empty(): return issue
		_rows_dirty = false
	else:
		for index in _rank_changes:
			issue = _label(RANK + index, _rank(index))
			if not issue.is_empty(): return issue
	_rank_changes.clear()
	return ""

func sync() -> String:
	if view <= 0 or admitted_revision != revision or not is_current(): return "Stale CG_SKILLS placement"
	var issue := _publish_rows()
	if not issue.is_empty(): return issue
	var enabled := 0
	for slot in 3:
		if _is_button(slot): enabled |= 1 << slot
	issue = place_choice(enabled)
	if not issue.is_empty(): return issue
	return _window(0, VIEWPORT, THUMB)

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_skills_place", view, x, y, pressed, hover, mask, selected, int(busy))

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key.is_empty(): return Rect2()
	if key in ["helpbox", "helpbody"]: return slot_bounds(DETAIL_VIEWPORT)
	var pair := key.split(":", false, 1)
	if pair.size() != 2: return slot_bounds(TAGS.find(key))
	if not model.get("ready", false) or not pair[1].is_valid_int(): return Rect2()
	var id := int(pair[1])
	if pair[0] in ["row", "rank"] and id >= 0 and id < model.entries.size():
		return slot_bounds((ROW if pair[0] == "row" else RANK) + id)
	if pair[0] in ["up", "down"]:
		for index in model.entries.size():
			if model.entries[index].id == id:
				return slot_bounds((SKILL_UP if pair[0] == "up" else SKILL_DOWN) + index)
	return Rect2()

func _list_index(slot: int) -> int:
	if slot >= ROW or slot in [7, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	return super._list_index(slot)

func _is_button(slot: int) -> bool:
	if busy or not model.get("ready", false): return level_stage == "skills" and slot == 1
	if slot in [0, 1]: return true
	if slot == 2: return can_recommend
	if slot < ROW or slot >= RANK + model.entries.size(): return false
	var index := slot % ROW
	# The rank label requests help even for an unavailable skill.
	return index < model.entries.size() and (slot >= RANK or model.entries[index].enabled)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	match slot:
		0, 1: complete(slot == 0)
		2: action_requested.emit("recommend", -1, scope.duplicate())
		_:
			if slot < SKILL_DOWN or slot >= RANK:
				selected = slot % ROW
				show_help()

func _arrow(slot: int) -> void:
	if slot < SKILL_DOWN or slot >= RANK: return
	selected = slot % ROW
	if edit_arrow(slot, slot >= SKILL_UP, model.entries[selected].id): show_help()
