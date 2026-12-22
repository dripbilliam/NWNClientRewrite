extends "res://tools/alloy/cx_creation_edits.gd"
## CG_ATTRIBUTES and CG_LEVUP_ATTRIB edit their owner's live draft.
## The panel keeps the current input lease and the last requested ability help.

const ATTRIBUTES := 22
const AttributeText = preload("res://systems/native_data/creation_attributes_text.gd")
const Layout = preload("res://systems/native_data/creation_attributes_layout.gd")
const FIRST_NAME := 9
const FIRST_DOWN := 15
const FIRST_UP := 21
const FIRST_SCORE := 32
const GENERAL := 6

var help_index := -1
var recommendation_busy := false
var _status_help := false

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, ATTRIBUTES, "attributes", true, "abilitiesbutton")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array) -> void:
	if _closed: return
	bind_edits(value, recommended, active_text, ticket)
	help_index = -1
	recommendation_busy = false
	_status_help = false

func set_busy(value: bool, message: String = "") -> void:
	if level_stage != "attributes" or not is_current(): return
	cancel_input()
	recommendation_busy = value
	_status_help = not message.is_empty()
	help_prefix = message
	if not _status_help and help_index >= 0 and model.get("ready", false):
		help_prefix = AttributeText.prefix(model, help_index, data_text)
	_shown_help.clear()
	presented = false

func _initialize() -> String:
	if data_text == null: return "Missing CG_ATTRIBUTES text"
	return super._initialize()

func _caption_slots() -> Array:
	if level_stage == "attributes": return [0, 1, 2, 4, 30] + range(FIRST_NAME, FIRST_DOWN)
	return [0, 1, 2, 4, 28, 30] + range(FIRST_NAME, FIRST_DOWN)

func _help_sources() -> Array:
	if _status_help: return [-1, -1]
	if not model.get("ready", false):
		return AttributeText.HELP[GENERAL].duplicate() if level_stage == "attributes" else [-1, -1]
	return AttributeText.HELP[GENERAL if help_index < 0 else help_index].duplicate()

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not (first or _values_dirty): return issue
	var has_values: bool = model.get("ready", false)
	issue = _label(7, str(int(model.points)) if has_values else "")
	if not issue.is_empty(): return issue
	if level_stage.is_empty():
		issue = _label(27, cost if has_values else "")
		if not issue.is_empty(): return issue
	for index in Layout.KEYS.size():
		issue = _label(FIRST_SCORE + index, AttributeText.score(model, index) if has_values else "")
		if not issue.is_empty(): return issue
	_values_dirty = false
	return ""

func show_help(index: int) -> void:
	if index < 0 or index > GENERAL or recommendation_busy or not model.get("ready", false): return
	help_index = index
	_status_help = false
	var prefix := AttributeText.prefix(model, index, data_text)
	if prefix != help_prefix: _shown_help.clear()
	help_prefix = prefix
	if level_stage.is_empty(): cost = AttributeText.cost(model, index)
	_values_dirty = true

func _is_button(slot: int) -> bool:
	if recommendation_busy or not model.get("ready", false): return level_stage == "attributes" and slot == 1
	match slot:
		0: return int(model.points) == 0
		1, 4: return true
		2: return can_recommend
	return (slot >= FIRST_NAME and slot < FIRST_UP + Layout.KEYS.size()) \
			or (slot >= FIRST_SCORE and slot < FIRST_SCORE + Layout.KEYS.size())

func sync() -> String:
	var enabled := 0
	for slot in 3:
		if _is_button(slot): enabled |= 1 << slot
	if not recommendation_busy and model.get("ready", false):
		for slot in range(FIRST_NAME, FIRST_UP + Layout.KEYS.size()): enabled |= 1 << slot
	return place_choice(enabled)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	match key:
		"okbutton": return slot_bounds(0)
		"cancelbutton": return slot_bounds(1)
		"recommendbutton": return slot_bounds(2)
		"ctl_cg_lstbxat": return slot_bounds(3)
		"title": return slot_bounds(4)
		"helptitle": return slot_bounds(5)
		"helpedit", "helpbody": return slot_bounds(DETAIL_VIEWPORT)
		"pointsedit": return slot_bounds(7)
		"cg_attributes": return slot_bounds(PANEL) if level_stage.is_empty() else Rect2()
		"cg_levup_attrib": return slot_bounds(PANEL) if level_stage == "attributes" else Rect2()
		"costedit": return slot_bounds(27) if level_stage.is_empty() else Rect2()
		"tguilabel11": return slot_bounds(28) if level_stage.is_empty() else Rect2()
		"tguilabel1": return slot_bounds(30)
	for index in Layout.KEYS.size():
		var ability: String = Layout.KEYS[index]
		if key == ability + "label": return slot_bounds(FIRST_NAME + index)
		if key == ability + "downbutton": return slot_bounds(FIRST_DOWN + index)
		if key == ability + "upbutton": return slot_bounds(FIRST_UP + index)
		if key == ability + "edit": return slot_bounds(FIRST_SCORE + index)
	return Rect2()

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	# Arrow callbacks belong to press and repeat only.
	match slot:
		0, 1: complete(slot == 0)
		2: action_requested.emit("recommend", -1, scope.duplicate())
		4: show_help(GENERAL)
		_:
			if slot >= FIRST_SCORE: show_help(slot - FIRST_SCORE)
			elif slot < FIRST_DOWN: show_help(slot - FIRST_NAME)

func _arrow(slot: int) -> void:
	if slot < FIRST_DOWN or slot >= FIRST_UP + Layout.KEYS.size(): return
	var up := slot >= FIRST_UP
	var index := slot - (FIRST_UP if up else FIRST_DOWN)
	# Level Up permits one increase and a refund on that same ability.
	# Keep the original arrows active without reissuing a spent choice.
	if level_stage == "attributes":
		if up and int(model.points) == 0: return
		if not up and int(model.selectedAbility) != index: return
	if edit_arrow(slot, up, index): show_help(index)
