extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)

var ready_list: ItemList
var radial_list: ItemList
var variant: OptionButton
var cast: Button
var add_slot: Button
var existing: OptionButton
var layout_name: LineEdit
var bind_key: Button
var message: Label
var target_hint: Label
var picker: Array = []
var current_ready: Array = []
var current_layout: Array = []
var current_names: Array = []

func setup(storage: String) -> void:
	configure("Quickcast", "quickcast-panel", Vector2(525, 155), storage)
	custom_minimum_size = Vector2(450, 320)
	var lists := HBoxContainer.new()
	content.add_child(lists)
	ready_list = _list(lists, "Ready Spells")
	radial_list = _list(lists, "Radial Slots")
	ready_list.item_selected.connect(func(_index): request.emit({"kind":"select-ready", "index":_ready_index()}))
	ready_list.item_activated.connect(func(_index): _cast())
	radial_list.item_activated.connect(func(index): request.emit({"kind":"cast-slot", "index":index}))
	var spells := HBoxContainer.new()
	content.add_child(spells)
	variant = OptionButton.new()
	variant.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	variant.clip_text = true
	variant.custom_minimum_size.x = 120
	variant.item_selected.connect(func(at): request.emit({"kind":"select-variant", "index":at}))
	spells.add_child(variant)
	cast = _button(spells, "Cast", _cast)
	add_slot = _button(spells, "Add to Radial", func(): request.emit({"kind":"add-slot", "variant":variant.selected}))
	_button(spells, "Remove", func(): request.emit({"kind":"remove-slot","index":_layout_index()}))
	_button(spells, "Up", func(): request.emit({"kind":"step-slot","index":_layout_index(), "delta":-1}))
	_button(spells, "Down", func(): request.emit({"kind":"step-slot","index":_layout_index(), "delta":1}))
	var layouts := HBoxContainer.new()
	content.add_child(layouts)
	existing = OptionButton.new()
	existing.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	existing.clip_text = true
	existing.item_selected.connect(func(index): request.emit({"kind":"select-layout", "name":existing.get_item_text(index)}))
	layouts.add_child(existing)
	layout_name = LineEdit.new()
	layout_name.placeholder_text = "Layout name"
	layout_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout_name.max_length = 35
	layouts.add_child(layout_name)
	_button(layouts, "Save", func(): request.emit({"kind":"save-layout", "name":layout_name.text}))
	var shortcuts := HBoxContainer.new()
	content.add_child(shortcuts)
	_button(shortcuts, "Open Radial", func(): request.emit({"kind":"open-radial"}))
	bind_key = _button(shortcuts, "Bind radial key", func(): request.emit({"kind":"bind-key"}))
	_button(shortcuts, "Clear Key", func(): request.emit({"kind":"clear-key"}))
	target_hint = Label.new()
	target_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(target_hint)
	message = Label.new()
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(message)
	hide()

func _list(parent: Node, caption: String) -> ItemList:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var heading := Label.new()
	heading.text = caption
	column.add_child(heading)
	var result := ItemList.new()
	result.custom_minimum_size = Vector2(205, 155)
	result.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(result)
	return result

func _button(parent: Node, label: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _ready_index() -> int:
	var selected := ready_list.get_selected_items()
	return selected[0] if not selected.is_empty() else -1

func _layout_index() -> int:
	var selected := radial_list.get_selected_items()
	return selected[0] if not selected.is_empty() else -1

func _cast() -> void:
	if not cast.disabled: request.emit({"kind":"cast-ready", "variant":variant.selected})

func show_lists(ready: Array, slots: Array, names: Array, selected: String, preserve_slot: int) -> void:
	if ready != current_ready:
		current_ready = ready
		ready_list.clear()
		for value: Dictionary in ready:
			var index := ready_list.add_item(str(value.caption))
			ready_list.set_item_tooltip(index, str(value.tooltip))
	if slots != current_layout:
		current_layout = slots
		radial_list.clear()
		for value: Dictionary in slots:
			var index := radial_list.add_item(str(value.caption))
			radial_list.set_item_tooltip(index, str(value.tooltip))
			if not value.available: radial_list.set_item_custom_fg_color(index, Color(0.55, 0.55, 0.55))
		if preserve_slot >= 0 and preserve_slot < radial_list.item_count: radial_list.select(preserve_slot)
	var name_view := [names, selected]
	if name_view != current_names:
		current_names = name_view
		existing.clear()
		for name in names: existing.add_item(str(name))
		existing.select(names.find(selected))

func show_picker(variants: Array, selected: int, available: bool, enabled: bool, hint: String, status: String, binding: String) -> void:
	if variants != picker:
		picker = variants
		variant.clear()
		for row in variants: variant.add_item(str(row.label))
	if variant.selected != selected: variant.select(selected)
	variant.visible = variants.size()>1
	cast.disabled = not available or not enabled
	add_slot.disabled = not available
	target_hint.visible = not hint.is_empty()
	target_hint.text = hint
	message.visible = not status.is_empty()
	message.text = status
	bind_key.text = "Bind Radial Key" if binding.is_empty() else binding
