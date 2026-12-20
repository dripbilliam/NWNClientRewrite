extends RefCounted
# The gameplay panel owns the server record and window placement. CX owns
# the installed panel, its attachments, glyphs, clipping and pointer hits.
const BACKEND := &"NwnAlloy"
const RecordValues = preload("res://systems/native_data/character_record_values.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

var desktop
var view := -1
var _generation := -1
var _publication := 0
var _record := -1
var _subject := -1
var _pressed := -1
var _height := -1
var _pixel: Callable
var _failure := ""
var _buttons: Array = []
var title: HudButton
const Details = preload("res://tools/alloy/cx_character_details.gd")
var details: Details
var description: Details
const Rows = preload("res://tools/alloy/cx_character_rows.gd")
var rows: Rows

func dialog_font_changed() -> void:
	if details != null: _record = -1

func _release_details() -> void:
	if rows != null:
		rows.close()
		rows = null
	if details != null:
		details.close()
		details = null
	if description != null:
		description.close()
		description = null

func _init(owner_ui) -> void:
	desktop = owner_ui

func attach(skin) -> void:
	var panel = skin.panel
	skin.footer = HudButton.new()
	skin.stage.add_child(skin.footer)
	title = HudButton.new()
	skin.stage.add_child(title)
	title.gui_input.connect(panel._title_input)
	panel.level_button.hit = pick
	panel.level_button.slot = 8
	panel.level_button.button_down.connect(_press.bind(8))
	panel.level_button.button_up.connect(_up.bind(8))
	_buttons = [panel.close_button] + panel.tabs + [skin.footer, title]
	for index in _buttons.size():
		var button: HudButton = _buttons[index]
		button.hit = pick
		button.slot = index
		if index < 5:
			button.button_down.connect(_press.bind(index))
			button.button_up.connect(_up.bind(index))
		if index in [1, 2, 3]: desktop.owner_ui.inventory.item_tooltips.register_control(button)

func cancel_input() -> void:
	_pressed = -1
	if details != null: details.cancel_input()
	if description != null: description.cancel_input()
	if rows != null: rows.cancel_input()
	if not is_instance_valid(desktop): return
	if is_instance_valid(desktop.sheet): desktop.sheet.dragging = false
	if is_instance_valid(desktop.sheet_frame): desktop.sheet_frame.resizing = false
	if not is_instance_valid(desktop.sheet): return
	for button: HudButton in _buttons + [desktop.sheet.level_button]:
		if is_instance_valid(button):
			var disabled := button.disabled
			button.disabled = true
			button.disabled = disabled

func _press(index: int) -> void:
	_pressed = index

func _up(index: int) -> void:
	if _pressed == index: _pressed = -1

func pick(point: Vector2) -> int:
	if view < 0 or not _pixel.is_valid() or not is_instance_valid(desktop) or desktop.closed \
			or _generation != desktop.generation or desktop.sheet.view_id != _record \
			or not desktop.sheet.is_visible_in_tree() or desktop.current_sheet_target() != _subject: return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"sheet_pick", _generation, view, at.x, at.y)
	if result is int: return result
	_failure = str(result)
	return -1

func _bounds(index: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"sheet_bounds", _generation, view, index)

func _layout(skin) -> String:
	var rects: Array[Rect2] = []
	for index in 8:
		var rect: Variant = _bounds(index)
		if not rect is Rect2: return str(rect)
		rects.append(rect)
	skin.definition.merge({"size":rects[6].size, "page_origin":rects[7].position,
			"page_size":rects[7].size, "footer":{"rect":rects[4]}}, true)
	skin.activate()
	for index in _buttons.size():
		_buttons[index].position = rects[index].position
		_buttons[index].size = rects[index].size
	return ""

func current_record(id: int) -> bool:
	return view >= 0 and _record == id

func _field(hook: String, value: String, tone := Color.WHITE) -> String:
	return ClassDB.class_call_static(BACKEND, &"sheet_field", _generation, view, hook, value, tone.r, tone.g, tone.b)

func _statistics(skin) -> String:
	var panel = skin.panel
	var model: Dictionary = panel.state.model
	var portrait: String = desktop.art.portrait_resource(desktop.sheet_portrait())
	var level := ""
	if panel.state.get("canLevelUp", false):
		level = skin.text_owner.raw({"strRef":0x209a})
		if level.is_empty(): return "Missing level-up caption for the current character"
	var error: String = ClassDB.class_call_static(BACKEND, &"sheet_character", _generation, view, portrait, level)
	if not error.is_empty(): return error
	error = _field("racealignclass", skin.class_caption(model))
	if not error.is_empty(): return error
	if model.abilities.size() != RecordValues.KEYS.size(): return "Incomplete character abilities"
	for index in model.abilities.size():
		var ability: Dictionary = model.abilities[index]
		if ability.key != RecordValues.KEYS[index]: return "Unexpected character ability slot"
		var prefix := str(ability.key).to_lower()
		error = _field("l" + Rules.ABILITIES[index].to_lower(), ability.label)
		if not error.is_empty(): return error
		error = _field(prefix + "stat", panel.value(ability.score), RecordValues.tone(ability.adjustment))
		if not error.is_empty(): return error
		error = _field(prefix + "mod", panel.value(ability.modifier), RecordValues.tone(ability.modifierAdjustment))
		if not error.is_empty(): return error
	for row in skin.vital_captions(model):
		error = _field(row[0], row[1])
		if not error.is_empty(): return error
	var payload := Rules.record_detail_bytes(model.details)
	if payload.is_empty() or payload.has(0): return "Invalid character details for the current code page"
	error = ClassDB.class_call_static(BACKEND, &"sheet_details", _generation, view, skin.detail_font, payload)
	if not error.is_empty(): return error
	if not level.is_empty():
		var bounds: Variant = _bounds(8)
		if not bounds is Rect2: return str(bounds)
		panel.level_button.position = bounds.position
		panel.level_button.size = bounds.size
		panel.level_button.show()
	return ""

func publish_rows(skin) -> void:
	rows = Rows.new(skin, _generation, view, pick, _bounds)
	var error := rows.open(desktop.owner_ui.inventory.item_tooltips)
	if not error.is_empty(): _failure = error

func publish_description(row: Dictionary, reset: bool) -> void:
	if not _failure.is_empty(): return
	var panel = desktop.sheet
	if not current_record(panel.view_id) or panel.page not in [1, 2] or not panel.wanted: return
	if not row.description is PackedByteArray or row.description.has(0):
		_failure = "Invalid character record description bytes"
		return
	_failure = ClassDB.class_call_static(BACKEND, &"sheet_description", _generation, view,
			panel.page, int(row.entryId), int(row.id), row.description)
	if reset and _failure.is_empty():
		panel.scrolls.erase(str(panel.page) + ":description")
		if description != null: description.cancel_input()

func sync(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(desktop) or desktop.closed or generation != desktop.generation:
		return release(generation)
	var skin = desktop.sheet_frame
	var panel = desktop.sheet
	var subject: Variant = desktop.current_sheet_target()
	if subject == null or panel.view_id < 0 or panel.state.is_empty(): return release(generation)
	if not skin.failure.is_empty(): return skin.failure
	if view < 0 or _record != panel.view_id or _subject != subject:
		_release_details()
		_publication += 1
		var result: String = ClassDB.class_call_static(BACKEND, &"sheet_open", generation, _publication,
				desktop.actor_id, subject, skin.record_caption())
		if not result.is_empty(): return result
		view = _publication
		_generation = generation
		_record = panel.view_id
		_subject = subject
		_pixel = Callable()
		_height = -1
		panel.level_button.hide()
		if _pressed == 8: _pressed = -1
		if panel.page == 0:
			result = _statistics(skin)
			if not result.is_empty(): return result
		else:
			result = ClassDB.class_call_static(BACKEND, &"sheet_entries", generation, view, panel.page)
			if not result.is_empty(): return result
		if not skin.layout_ready:
			result = _layout(skin)
			if not result.is_empty(): return result
		else:
			panel.render()
		if not _failure.is_empty(): return _failure
	if not panel.is_visible_in_tree():
		if _pixel.is_valid(): return release(generation)
		return ""
	var at: Vector2 = panel.get_global_transform_with_canvas().origin
	var height := roundi(panel.size.y)
	var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(at.y) - height
	var error: String = ClassDB.class_call_static(BACKEND, &"sheet_window", generation, view,
			roundi(at.x), bottom, height, panel.page, _pressed)
	if not error.is_empty(): return error
	if _height != height:
		var footer: Variant = _bounds(4)
		if not footer is Rect2: return str(footer)
		skin.footer.position = footer.position
		skin.footer.size = footer.size
		_height = height
	_pixel = pixel
	if panel.page == 0:
		if details == null: details = Details.new(skin, generation, view, pick, _bounds)
		return details.sync()
	if description == null: description = Details.new(skin, generation, view, pick, _bounds)
	error = description.sync()
	if not error.is_empty(): return error
	if rows == null: return "Missing CX character rows"
	return rows.sync()

func release(generation: int) -> String:
	if view < 0: return ""
	if _generation != generation: return "Stale character sheet generation"
	var error: String = ClassDB.class_call_static(BACKEND, &"sheet_close", generation, view)
	if not error.is_empty(): return error
	cancel_input()
	_release_details()
	view = -1
	_record = -1
	_subject = -1
	_pixel = Callable()
	return ""

func close() -> void:
	_release_details()
	if is_instance_valid(desktop) and is_instance_valid(desktop.owner_ui) and is_instance_valid(desktop.owner_ui.inventory):
		var tips = desktop.owner_ui.inventory.item_tooltips
		for button in _buttons:
			if is_instance_valid(tips) and is_instance_valid(button) and button.slot in [1, 2, 3]:
				tips.unregister_control(button)
	_buttons.clear()
	desktop = null
