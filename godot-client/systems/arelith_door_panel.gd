extends "res://systems/arelith_dialog_panel.gd"

signal check_again_requested
signal override_requested

var header: HBoxContainer
var _prompt: RichTextLabel
var _status: Label
var _error: Label
var _check_card: PanelContainer
var _progress_header: HBoxContainer
var _progress_count: Label
var _completed_count: Label
var _progress: ProgressBar
var _skills: HBoxContainer
var _search_skill: Label
var _lock_skill: Label
var _choices: VBoxContainer
var _repeat: Button
var _override: Button
var _choice_buttons: Dictionary = {}
var _enabled_choices: Dictionary = {}
var _can_repeat := false
var _can_override := false
var _busy := false

func setup(checks_only := false) -> void:
	if is_instance_valid(_status):
		return
	setup_surface()

	var chrome := VBoxContainer.new()
	chrome.add_theme_constant_override("separation", 8)
	add_child(chrome)
	header = HBoxContainer.new()
	if checks_only: header.mouse_filter = Control.MOUSE_FILTER_STOP
	header.add_theme_constant_override("separation", 8)
	chrome.add_child(header)
	var icon := Control.new()
	icon.custom_minimum_size = Vector2(25, 25)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(_draw_lock.bind(icon))
	header.add_child(icon)
	var heading := Label.new()
	heading.text = tr("Door checks")
	heading.add_theme_color_override("font_color", IVORY)
	heading.add_theme_font_size_override("font_size", 18)
	header.add_child(heading)
	var rule := ColorRect.new()
	rule.custom_minimum_size.y = 1
	rule.color = Color("5c4d34")
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chrome.add_child(rule)

	var scroller := ScrollContainer.new()
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroller.follow_focus = true
	chrome.add_child(scroller)
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_theme_constant_override("separation", 8)
	scroller.add_child(stack)

	if not checks_only:
		var prompt_card := _card(Color("22231b"), Color("484735"))
		stack.add_child(prompt_card)
		_prompt = ServerText.label({}, 0)
		_prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		prompt_card.add_child(_prompt)
	_status = _wrapped_label(TEXT_COLOR)
	stack.add_child(_status)
	_error = _wrapped_label(AMBER)
	stack.add_child(_error)
	_build_progress_card(stack)

	if not checks_only:
		_choices = VBoxContainer.new()
		_choices.add_theme_constant_override("separation", 4)
		stack.add_child(_choices)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	chrome.add_child(tools)
	_repeat = _button(tr("Check again"))
	_style_button(_repeat, ButtonTone.PRIMARY)
	_repeat.pressed.connect(_request_repeat)
	tools.add_child(_repeat)
	_override = _button(tr("Override checks"))
	_style_button(_override, ButtonTone.SECONDARY)
	_override.pressed.connect(_request_override)
	tools.add_child(_override)
	add_resize_grip(tools)
	_sync_availability()

func render(prompt: Dictionary, state: Dictionary) -> void:
	setup()
	if _prompt != null: ServerText.set_text(_prompt, prompt)
	_busy = bool(state.get("busy", false))
	_can_repeat = bool(state.get("can_repeat", false))
	_can_override = bool(state.get("can_override", false))
	var trapped := int(state.get("trap_reply_id", -1)) >= 0
	var status := str(state.get("status", ""))
	var repeat_reason := str(state.get("repeat_reason", ""))
	_repeat.tooltip_text = repeat_reason
	if status.is_empty():
		if trapped:
			status = tr("A trap action is available.")
		elif not _busy and not _can_repeat:
			status = repeat_reason
	_status.add_theme_color_override("font_color", AMBER if trapped else TEXT_COLOR)
	_set_notice(_status, status)
	_set_notice(_error, str(state.get("error", "")))
	_render_progress(state)
	_override.text = tr("Restore checks") if bool(state.get("overridden", false)) else tr("Override checks")

	if _choices == null:
		_sync_availability()
		return
	_enabled_choices.clear()
	for choice in state.get("choices", []):
		var id: int = choice.id
		if id < 0 or id >= 0xffffffff or _enabled_choices.has(id):
			continue
		var button: Button = _choice_buttons.get(id)
		if not is_instance_valid(button):
			button = _button("")
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.pressed.connect(_request_choice.bind(id))
			_choices.add_child(button)
			_choice_buttons[id] = button
		var shortcut := str(choice.get("shortcut", ""))
		button.text = "%s. %s" % [shortcut, choice.label] if not shortcut.is_empty() else str(choice.label)
		var tone := ButtonTone.SECONDARY
		if bool(choice.get("trap", false)):
			tone = ButtonTone.TRAP
		elif bool(choice.get("primary", false)):
			tone = ButtonTone.PRIMARY
		_style_button(button, tone)
		_choices.move_child(button, _enabled_choices.size())
		_enabled_choices[id] = bool(choice.get("enabled", false))
	for id in _choice_buttons.keys():
		if not _enabled_choices.has(id):
			var button: Button = _choice_buttons[id]
			_choices.remove_child(button)
			button.queue_free()
			_choice_buttons.erase(id)
	_sync_availability()

func _build_progress_card(parent: VBoxContainer) -> void:
	_check_card = _card(Color("202119"), Color("554a33"))
	parent.add_child(_check_card)
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 5)
	_check_card.add_child(section)
	_progress_header = HBoxContainer.new()
	section.add_child(_progress_header)
	var label := Label.new()
	label.text = tr("Qualifying checks")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", TEXT_COLOR)
	_progress_header.add_child(label)
	_progress_count = Label.new()
	_progress_count.add_theme_color_override("font_color", IVORY)
	_progress_header.add_child(_progress_count)
	_progress = ProgressBar.new()
	_progress.custom_minimum_size.y = 6
	_progress.show_percentage = false
	_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress.add_theme_stylebox_override("background", _surface(Color("10110e"), Color("51452e"), Vector2.ZERO))
	_progress.add_theme_stylebox_override("fill", _surface(Color("a7834c"), Color("a7834c"), Vector2.ZERO))
	section.add_child(_progress)
	_completed_count = _wrapped_label(MUTED)
	section.add_child(_completed_count)
	_skills = HBoxContainer.new()
	_skills.add_theme_constant_override("separation", 6)
	section.add_child(_skills)
	_search_skill = _add_skill(tr("Search"))
	_lock_skill = _add_skill(tr("Open Lock"))

func _render_progress(state: Dictionary) -> void:
	var required := maxi(0, int(state.get("required_checks", 0)))
	var qualified := maxi(0, int(state.get("checks", 0)))
	var observed := maxi(0, int(state.get("observed_checks", 0)))
	var minimum := maxi(0, int(state.get("minimum_skill", 0)))
	_skills.visible = state.has("search") or state.has("open_lock")
	_check_card.visible = required > 0 or _skills.visible
	_progress_header.visible = required > 0
	_progress.visible = required > 0
	_progress.max_value = maxi(1, required)
	_progress.value = mini(qualified, required)
	_progress_count.text = "%d / %d" % [qualified, required]
	_set_notice(_completed_count, tr("Completed checks: %d") % observed if observed > qualified else "")
	_set_skill(_search_skill, int(state.get("search", -1)), minimum)
	_set_skill(_lock_skill, int(state.get("open_lock", -1)), minimum)

func _add_skill(caption: String) -> Label:
	var chip := _card(Color("171913"), Color("3e4030"))
	chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_skills.add_child(chip)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	chip.add_child(column)
	var label := Label.new()
	label.text = caption
	label.add_theme_color_override("font_color", MUTED)
	column.add_child(label)
	var score := Label.new()
	score.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(score)
	return score

func _set_skill(score: Label, value: int, minimum: int) -> void:
	score.text = tr("Unconfirmed") if value < 0 else str(value)
	score.add_theme_color_override("font_color", MUTED if value < 0 else (AMBER if value < minimum else IVORY))
	score.tooltip_text = tr("Required skill: %d") % minimum if minimum > 0 else ""

func _draw_lock(icon: Control) -> void:
	icon.draw_style_box(_surface(Color("332a1b"), Color("765f3c"), Vector2.ZERO), Rect2(0, 0, 25, 25))
	icon.draw_arc(Vector2(12.5, 11), 4.0, PI, TAU, 12, BRASS, 1.3, true)
	icon.draw_rect(Rect2(7, 11, 11, 8), BRASS, false, 1.3)
	icon.draw_line(Vector2(12.5, 13), Vector2(12.5, 16.5), BRASS, 1.0, true)

func _sync_availability() -> void:
	for id in _choice_buttons:
		_choice_buttons[id].disabled = _busy or not bool(_enabled_choices.get(id, false))
	_repeat.disabled = _busy or not _can_repeat
	_override.disabled = _busy or not _can_override

func _begin_request(enabled: bool) -> bool:
	if not enabled or _busy or not is_visible_in_tree():
		return false
	_busy = true
	_sync_availability()
	return true

func _request_choice(id: int) -> void:
	if _begin_request(bool(_enabled_choices.get(id, false))):
		requested.emit(id)

func _request_repeat() -> void:
	if _begin_request(_can_repeat):
		check_again_requested.emit()

func _request_override() -> void:
	if _begin_request(_can_override):
		override_requested.emit()
