extends "res://systems/arelith_dialog_panel.gd"
## The workstation has its own presentation, but choices are always the
## current server offers. The conversation owner handles input and sending.
signal recipe_selected(id: int)
const RecipeIndex = preload("res://systems/native_data/crafting_recipe_index.gd")
const PAGE_SIZE := 30

var header := HBoxContainer.new()
var _search := LineEdit.new()
var _results := VBoxContainer.new()
var _result_buttons: Array[Button] = []
var _busy := false
var _summary := ""
var _matches: Array = []
var _offset := 0
var _previous := Button.new()
var _next := Button.new()
var _stats := HBoxContainer.new()
var _prompt_card: PanelContainer
var _prompt: RichTextLabel
var _rank := Label.new()
var _points := Label.new()
var _points_card: PanelContainer
var _scroll := ScrollContainer.new()
var _list: VBoxContainer
var _caption: Label
var _footer := HBoxContainer.new()
var _status := Label.new()
var _buttons: Array[Button] = []

func setup(search_only := false) -> void:
	setup_surface()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	add_child(column)
	header.mouse_filter = Control.MOUSE_FILTER_STOP
	header.add_theme_constant_override("separation", 9)
	column.add_child(header)
	var icon := Control.new()
	icon.custom_minimum_size = Vector2(28, 28)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(_draw_anvil.bind(icon))
	header.add_child(icon)
	var heading := Label.new()
	heading.text = tr("Crafting")
	heading.add_theme_font_size_override("font_size", 18)
	heading.add_theme_color_override("font_color", IVORY)
	header.add_child(heading)
	_stats.add_theme_constant_override("separation", 8)
	column.add_child(_stats)
	_add_stat(_stats, tr("Skill rank"), _rank)
	_points_card = _add_stat(_stats, tr("Daily points left"), _points)

	_search.name = "RecipeSearch"
	_search.placeholder_text = tr("Search recipes by name, ID, skill or category")
	_search.clear_button_enabled = true
	_search.custom_minimum_size.y = 36
	_search.max_length = 128
	_search.text_changed.connect(_filter)
	_search.gui_input.connect(_search_input)
	column.add_child(_search)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	if not search_only:
		_list = VBoxContainer.new()
		_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_scroll.add_child(_list)
		_caption = Label.new()
		_caption.add_theme_color_override("font_color", BRASS)
		_list.add_child(_caption)
		_caption.text = tr("Choose an action")
		_prompt_card = _card(Color("22231b"), Color("504932"))
		_list.add_child(_prompt_card)
		_prompt = ServerText.label({}, 0)
		_prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_prompt_card.add_child(_prompt)
	_results.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_results.add_theme_constant_override("separation", 5)
	_scroll.add_child(_results)
	var rule := ColorRect.new()
	rule.custom_minimum_size.y = 1
	rule.color = Color("5c4d34")
	column.add_child(rule)
	column.add_child(_footer)
	_footer.add_theme_constant_override("separation", 6)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_footer.add_child(_status)
	for button in [_previous, _next]:
		button.text = tr("Prev") if button == _previous else tr("Next")
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(54, 32)
		_style_button(button, ButtonTone.SECONDARY)
		button.pressed.connect(_turn_page.bind(-1 if button == _previous else 1))
		_footer.add_child(button)
	add_resize_grip(_footer)

func _add_stat(parent: HBoxContainer, caption: String, value: Label) -> PanelContainer:
	var card := _card(Color("22231b"), Color("504932"))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 1)
	card.add_child(column)
	var label := Label.new()
	label.text = caption
	label.add_theme_color_override("font_color", MUTED)
	column.add_child(label)
	value.add_theme_color_override("font_color", IVORY)
	value.add_theme_font_size_override("font_size", 18)
	column.add_child(value)
	return card

func render(details: Dictionary, prompt: Dictionary, rows: Array, busy: bool) -> void:
	_stats.visible = details.root
	_search.visible = details.root
	if details.root:
		_rank.text = str(details.rank)
		_points.text = str(details.points)
		_points_card.visible = int(details.points) >= 0
	_search.text = ""
	_filter("")
	if _list == null:
		set_busy(busy)
		return
	var compact := not bool(details.root) and rows.size() > 6
	_list.add_theme_constant_override("separation", 3 if compact else 6)
	_caption.visible = details.root
	_prompt_card.visible = not details.root and not str(prompt.get("text", "")).is_empty()
	if not details.root: ServerText.set_text(_prompt, prompt)
	for button in _buttons:
		button.get_parent().remove_child(button)
		button.queue_free()
	_buttons.clear()
	for row: Dictionary in rows:
		if not row.get("offered", true): continue
		var text := str(row.rich.text).strip_edges().trim_prefix("[").trim_suffix("]").strip_edges()
		if text.to_lower() == "preview properties": continue
		var index := _buttons.size()
		var done := text.to_lower() == "done"
		if text.ends_with(" products)") or text.ends_with(" product)"):
			var count_start := text.rfind("(")
			if count_start > 0:
				text = text.left(count_start).strip_edges() + "   " + text.substr(count_start)
		var shortcut := "%d.   " % ((index + 1) % 10) if index < 10 else ""
		var button := _button(shortcut + text)
		button.name = "Reply%d" % index
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size.y = 30 if compact and not done else 38
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER if done else HORIZONTAL_ALIGNMENT_LEFT
		_style_button(button, ButtonTone.SECONDARY)
		if done:
			button.custom_minimum_size.x = 102
			button.size_flags_horizontal = Control.SIZE_SHRINK_END
			_footer.add_child(button)
			_footer.move_child(button, _resize_grip.get_index())
		else:
			if details.root: button.size_flags_vertical = Control.SIZE_EXPAND_FILL
			_list.add_child(button)
		button.set_meta("offered", bool(row.available))
		button.pressed.connect(_choose.bind(button, int(row.id)))
		_buttons.append(button)
	set_busy(busy)

func activate_shortcut(index: int) -> bool:
	# Use the visible button order, since some server offers are hidden.
	if _search.visible and not _search.text.strip_edges().is_empty(): return false
	if index < 0 or index >= _buttons.size() or _buttons[index].disabled: return false
	_buttons[index].pressed.emit()
	return true

func _search_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_search.clear()
		_search.release_focus()
		_search.accept_event()

func _filter(query: String) -> void:
	_matches = RecipeIndex.search(query, RecipeIndex.Data.RECIPES.size())
	_offset = 0
	_results.visible = not query.strip_edges().is_empty()
	if _list != null: _list.visible = not _results.visible
	_show_page()

func _turn_page(direction: int) -> void:
	var next := _offset + direction * PAGE_SIZE
	if _busy or next < 0 or next >= _matches.size(): return
	_offset = next
	_show_page()

func _show_page() -> void:
	for child in _results.get_children():
		_results.remove_child(child)
		child.queue_free()
	_result_buttons.clear()
	_scroll.scroll_vertical = 0
	_summary = ""
	var end := mini(_matches.size(), _offset + PAGE_SIZE)
	for index in range(_offset, end):
		_add_result(_matches[index])
	if _results.visible and _matches.is_empty():
		var empty := Label.new()
		empty.text = tr("No matching recipes")
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.add_theme_color_override("font_color", MUTED)
		_results.add_child(empty)
	elif _matches.size() > PAGE_SIZE:
		_summary = tr("%d - %d of %d") % [_offset + 1, end, _matches.size()]
	elif not _matches.is_empty():
		_summary = tr("1 match") if _matches.size() == 1 else tr("%d matches") % _matches.size()
	set_busy(_busy)

func _add_result(recipe: Dictionary) -> void:
	var card := _card(Color("22231b"), Color("504932"))
	_results.add_child(card)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	card.add_child(row)
	var description := VBoxContainer.new()
	description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	description.add_theme_constant_override("separation", 2)
	row.add_child(description)
	var title := Label.new()
	title.text = recipe.name
	title.add_theme_color_override("font_color", IVORY)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.add_child(title)
	var detail := Label.new()
	detail.text = "%s  /  %s" % [recipe.skillName, recipe.categoryName]
	detail.add_theme_color_override("font_color", MUTED)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.add_child(detail)
	var button := _button(tr("Use #%d") % recipe.id)
	button.name = "Recipe%d" % recipe.id
	button.tooltip_text = tr("Send %d to yourself in a Tell and choose production by ID.") % recipe.id
	button.custom_minimum_size = Vector2(105, 35)
	button.size_flags_horizontal = Control.SIZE_SHRINK_END
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.focus_mode = Control.FOCUS_NONE
	_style_button(button, ButtonTone.PRIMARY)
	button.pressed.connect(_select_recipe.bind(button, int(recipe.id)))
	_result_buttons.append(button)
	row.add_child(button)

func _select_recipe(button: Button, id: int) -> void:
	if not _busy and button.is_visible_in_tree() and button in _result_buttons:
		_search.release_focus()
		recipe_selected.emit(id)

func _choose(button: Button, id: int) -> void:
	if button.is_visible_in_tree() and not button.disabled and button in _buttons:
		_search.release_focus()
		requested.emit(id)

func set_busy(busy: bool, error: String = "") -> void:
	_busy = busy
	_search.editable = not busy
	_previous.visible = _matches.size() > PAGE_SIZE and error.is_empty()
	_next.visible = _previous.visible
	_previous.disabled = busy or _offset == 0
	_next.disabled = busy or _offset + PAGE_SIZE >= _matches.size()
	for button in _buttons:
		button.disabled = busy or not button.get_meta("offered")
	for button in _result_buttons:
		button.disabled = busy
	_status.add_theme_color_override("font_color", MUTED if error.is_empty() else AMBER)
	_status.text = tr("Waiting for reply...") if busy else (_summary if error.is_empty() else error)
	_status.tooltip_text = _status.text

func _draw_anvil(icon: Control) -> void:
	icon.draw_style_box(_surface(Color("332a1b"), Color("765f3c"), Vector2.ZERO), Rect2(0, 0, 28, 28))
	icon.draw_colored_polygon(PackedVector2Array([
		Vector2(4, 9), Vector2(11, 9), Vector2(11, 7), Vector2(24, 7),
		Vector2(24, 12), Vector2(21, 12), Vector2(18, 15), Vector2(18, 18),
		Vector2(22, 20), Vector2(22, 21), Vector2(8, 21), Vector2(8, 20),
		Vector2(12, 18), Vector2(12, 15), Vector2(10, 13), Vector2(7, 13)]), BRASS)
	icon.draw_line(Vector2(11, 8), Vector2(24, 8), IVORY)
