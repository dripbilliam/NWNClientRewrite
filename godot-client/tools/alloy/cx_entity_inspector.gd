extends "res://tools/alloy/cx_local_window.gd"

const Inspection = preload("res://systems/native_entity_inspection.gd")
var inspection := Inspection.new()
var scenery_armed := false
var _filter := ""
var _creatures := true
var _revision := 0

# Text::bytes in the client extension accepts 128 KiB per UTF-8 argument.
# Bound the escaped list and detail independently and leave space for the
# status, filter and envelope. The export still reads the entire live record.
const LIST_BYTES := 44 * 1024
const DETAIL_BYTES := 72 * 1024
var _list_start: Array[int] = [0]
var _list_page := 0
var _details: Array[String] = [""]
var _detail_page := 0

func _paginate_labels() -> void:
	_list_start = [0]
	_list_page = 0
	var used := 2
	for i in inspection.labels.size():
		var size := JSON.stringify(_label(i)).to_utf8_buffer().size() + 1
		if used + size > LIST_BYTES:
			_list_start.append(i)
			used = 2
		used += size
		if inspection.ids[i] == inspection.selected_id: _list_page = _list_start.size() - 1

func _label(i: int) -> String:
	var label := inspection.labels[i]
	return label if label.length() <= 1024 else label.left(1000) + "… [%d]" % inspection.ids[i]

func _paginate_detail() -> void:
	_detail_page = 0
	_details.clear()
	var value := inspection.detail
	var offset := 0
	# Cut at a code point boundary, preferably just after a newline. Measure
	# JSON escaping too, since quotes and indentation are part of this message.
	while offset < value.length():
		var part := value.substr(offset, DETAIL_BYTES)
		while JSON.stringify(part).to_utf8_buffer().size() > DETAIL_BYTES:
			part = part.left(part.length() >> 1)
		if offset + part.length() < value.length():
			var newline := part.rfind("\n")
			if newline >= (part.length() >> 1): part = part.left(newline + 1)
		_details.append(part)
		offset += part.length()
	if _details.is_empty(): _details.append("")

func setup(context: Callable, names: Callable, prefix: String, _layout: String) -> void:
	_setup_window()
	inspection.configure(context, names, prefix)

func _refresh() -> void:
	inspection.refresh(_filter, _creatures)
	_paginate_labels()
	_paginate_detail()
	_revision += 1
	_changed()

func open() -> void:
	if visible: return
	_refresh()
	_open_window()

func reset() -> void:
	hide()
	inspection.reset()
	_paginate_labels()
	_paginate_detail()
	scenery_armed = false

func _release_window() -> void:
	scenery_armed = false

func _data() -> String:
	var start := _list_start[_list_page]
	var end := _list_start[_list_page + 1] if _list_page + 1 < _list_start.size() else inspection.ids.size()
	var labels: Array[String] = []
	for i in range(start, end): labels.append(_label(i))
	var index := inspection.ids.find(inspection.selected_id)
	return JSON.stringify({"title":"Entity inspector", "covered":_covered,
		"inspector":{"labels":labels, "selected":index - start if index >= start and index < end else -1,
			"listPage":_list_page, "listPages":_list_start.size(),
			"detailPage":_detail_page, "detailPages":_details.size(),
			"filter":_filter, "creaturesOnly":_creatures, "detail":_details[_detail_page],
			"status":inspection.status.left(1024), "canExport":inspection.can_export, "revision":_revision}})

func _action(id: String, value: Variant) -> void:
	match id:
		"@filter":
			_filter = str(value).left(512)
			_refresh()
		"@creatures":
			_creatures = bool(value)
			_refresh()
		"@refresh": _refresh()
		"@select":
			if not value is Dictionary or value.get("revision") != _revision: return
			var index := int(value.index) + _list_start[_list_page]
			if index < _list_start[_list_page] or index >= inspection.ids.size(): return
			if _list_page + 1 < _list_start.size() and index >= _list_start[_list_page + 1]: return
			inspection.select(index)
			_paginate_detail()
			_revision += 1
		"@listPrev", "@listNext", "@detailPrev", "@detailNext":
			if value != _revision: return
			var step := 1 if id.ends_with("Next") else -1
			if id.begins_with("@list"):
				_list_page = clampi(_list_page + step, 0, _list_start.size() - 1)
			else:
				_detail_page = clampi(_detail_page + step, 0, _details.size() - 1)
			_revision += 1
		"@export":
			if value != _revision or not inspection.can_export: return
			var prior := inspection.last_export
			inspection.export_selected()
			_sync_export(prior)
		"@scenery":
			if _pre > 0: return
			scenery_armed = true
		"@cancel": hide()
	_changed()

func _sync_export(prior: String) -> void:
	# A successful export captures fresh data. A withdrawn selection clears
	# its record. Discard pending page clicks for either previous document.
	if inspection.last_export != prior or not inspection.can_export:
		_paginate_detail()
		_revision += 1
	_changed()

func _covered_by_profiles() -> bool:
	return scenery_armed or super()

func _input(event: InputEvent) -> void:
	if not scenery_armed:
		super(event)
		return
	if not _current() or not get_window().has_focus(): return
	var profiles = get_tree().get("login_profiles")
	if is_instance_valid(profiles) and profiles.visible: return
	# Take the next click before any gameplay action can consume it.
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		scenery_armed = false
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		scenery_armed = false
		var prior := inspection.last_export
		inspection.inspect_scenery(event.position)
		_sync_export(prior)
	get_viewport().set_input_as_handled()

func blocks_pointer(point: Vector2) -> bool:
	return visible and (scenery_armed or dragging or get_global_rect().has_point(point))
