extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)

const RESULT_LIMIT := 160

var search: LineEdit
var results: ItemList
var search_status: Label
var jump: Button
var presets: OptionButton
var name_input: LineEdit
var save_preset: Button
var apply_preset: Button
var status: Label
var class_index := -1
var loadout_view: Array = []

func setup(storage: String) -> void:
	configure("Spellbook Tools", "spellbook-enhancements", Vector2(20, 38), storage)
	custom_minimum_size = Vector2(365, 310)
	search = LineEdit.new()
	search.placeholder_text = "Search spells by name"
	search.max_length = 100
	content.add_child(search)
	search.text_changed.connect(func(value): request.emit({"kind":"book-search", "text":value}))
	search.text_submitted.connect(func(_query): _jump_selected())
	results = ItemList.new()
	results.custom_minimum_size = Vector2(350, 126)
	results.size_flags_vertical = Control.SIZE_EXPAND_FILL
	results.item_selected.connect(func(_index): jump.disabled=false)
	results.item_activated.connect(func(_index): _jump_selected())
	content.add_child(results)
	jump = _button(content, "Show spell", _jump_selected)
	jump.disabled = true
	search_status = Label.new()
	content.add_child(search_status)
	var loadout := HBoxContainer.new()
	content.add_child(loadout)
	presets = OptionButton.new()
	presets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	presets.clip_text = true
	presets.item_selected.connect(func(_index):
		if apply_preset.text != "Cancel": apply_preset.disabled = false)
	loadout.add_child(presets)
	apply_preset = _button(loadout, "Apply", func():
		request.emit({"kind":"book-loadout-apply", "classIndex":class_index, "preset":presets.get_selected_id()}))
	var save_row := HBoxContainer.new()
	content.add_child(save_row)
	name_input = LineEdit.new()
	name_input.placeholder_text = "Name this class’s loadout"
	name_input.max_length = 40
	name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_input.text_submitted.connect(func(_text): _save())
	save_row.add_child(name_input)
	save_preset = _button(save_row, "Save", _save)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(status)
	hide()

func _button(parent: Node, label: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _jump_selected() -> void:
	var selected := results.get_selected_items()
	if not selected.is_empty(): request.emit({"kind":"book-search-jump", "location":results.get_item_metadata(selected[0])})

func _save() -> void:
	if not save_preset.disabled:
		request.emit({"kind":"book-loadout-save", "classIndex":class_index, "name":name_input.text})

func show_results(rows: Array, query: String) -> void:
	results.clear()
	jump.disabled = true
	if query.is_empty():
		search_status.text = ""
		return
	for row: Dictionary in rows.slice(0, RESULT_LIMIT):
		var index := results.add_item("%s  ·  %s %d%s" % [row.name, row.className, row.level, " (domain)" if row.domain else ""])
		results.set_item_metadata(index, row)
	search_status.text = "%d matches. Showing the first %d." % [rows.size(), RESULT_LIMIT] if rows.size() > RESULT_LIMIT \
		else ("%d matches" % rows.size() if not rows.is_empty() else "No matching spells.")

func show_loadouts(index: int, entries: Array, available: bool, active: bool, result: String) -> void:
	var next_view := [index, entries, available, active, result]
	if loadout_view == next_view: return
	if loadout_view.is_empty() or index != class_index or entries != loadout_view[1]:
		var previous := presets.get_item_text(presets.selected) if index==class_index and presets.selected>=0 else ""
		class_index = index
		presets.clear()
		for at in entries.size():
			if not entries[at] is Dictionary: continue
			presets.add_item(str(entries[at].get("name", "")), at)
			if not previous.is_empty() and presets.get_item_text(presets.item_count-1) == previous:
				presets.select(presets.item_count-1)
	loadout_view = next_view
	presets.disabled = not available or active or presets.item_count==0
	name_input.editable = available and not active
	save_preset.disabled = not available or active
	apply_preset.text = "Cancel" if active else "Apply"
	apply_preset.disabled = not active and (not available or presets.selected<0)
	show_loadout_status(result)

func show_loadout_status(result: String) -> void:
	status.text = result
