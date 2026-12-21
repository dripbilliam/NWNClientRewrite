extends "res://tools/alloy/cx_creation_feats.gd"
## CG_SPELLS shares the Feats lists, arrows and information modal. The
## active character's spell selection owns levels, budgets and eligibility.
const SPELLS := 28
const LEVEL := 12
const Layout = preload("res://systems/native_data/creation_spells_layout.gd")

func setup(creator, frontend, text, base_catalog) -> void:
	_information_kind = "spell-information"
	setup_lists(creator, frontend, text, base_catalog, SPELLS, "spells")

func _phase_current() -> bool:
	return _creator.phase == "editing" or (_front.spells_applying and \
			(_creator.phase == "spells-opening" or (busy and _creator.phase == "spells-preparing")))

func _caption_slots() -> Array:
	return super._caption_slots() + [22, 23]

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not first: return issue
	for level in Layout.ICONS.size():
		issue = _label(LEVEL + level, Layout.ICONS[level])
		if not issue.is_empty(): return issue
	return ""

func _control_slot(key: String) -> int:
	match key:
		"tguilabel1": return 6
		"cg_spells": return PANEL
		"emptyspelllistlabel": return 22
		"cannotlearn": return 23
		"tguilabel", "cg_feats": return -1
	for level in Layout.ICONS.size():
		if key == "spelllevel" + str(level): return LEVEL + level
	return super._control_slot(key)

func _replace_rows(list: int, value: Dictionary) -> void:
	# On the same level, keep the current spell id and let CX clamp the
	# existing scroll position when a spell moves between lists.
	if value.get("level", -1) != model.get("level", -1):
		selected[KINDS[list]] = -1
		_lists[list].top = 0

func _select_row(kind: String, index: int) -> void:
	selected[kind] = int(model[kind][index].id)

func _selected_index(kind: String) -> int:
	var id: int = selected[kind]
	if id < 0 or not model.get("ready", false): return -1
	for index in model[kind].size():
		if model[kind][index].id == id: return index
	return -1

func _is_button(slot: int) -> bool:
	if slot == 1: return not popup.wanted
	if slot >= LEVEL and slot < LEVEL + Layout.ICONS.size():
		var level := slot - LEVEL
		return not busy and not popup.wanted and model.get("ready", false) \
				and level < model.tabs.size() and model.tabs[level]
	return super._is_button(slot)

func _enabled_mask() -> int:
	var mask := super._enabled_mask()
	for level in Layout.ICONS.size():
		if _is_button(LEVEL + level): mask |= 1 << (LEVEL + level)
	return mask

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	if _is_row_hit(_hint): hover = _hint
	var loaded: bool = model.get("ready", false)
	return ClassDB.class_call_static(BACKEND, &"pre_spells_place", view, x, y, pressed, hover, mask,
			_selected_index("available"), _selected_index("known"), int(busy or popup.wanted),
			int(model.level) if loaded else -1, int(loaded and model.empty), int(loaded and model.cannotLearn))

func _activate(slot: int) -> void:
	if slot >= LEVEL and slot < LEVEL + Layout.ICONS.size():
		if available() and _is_button(slot): action_requested.emit("level", slot - LEVEL, scope.duplicate())
		return
	super._activate(slot)
