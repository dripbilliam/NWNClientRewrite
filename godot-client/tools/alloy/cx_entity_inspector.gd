extends "res://tools/alloy/cx_local_window.gd"

const Inspection = preload("res://systems/native_entity_inspection.gd")
var inspection := Inspection.new()
var scenery_armed := false
var _filter := ""
var _creatures := true
var _revision := 0

func setup(context: Callable, names: Callable, prefix: String, _layout: String) -> void:
	_setup_window()
	inspection.configure(context, names, prefix)

func _refresh() -> void:
	inspection.refresh(_filter, _creatures)
	_revision += 1
	_changed()

func open() -> void:
	if visible: return
	_refresh()
	_open_window()

func reset() -> void:
	hide()
	inspection.reset()
	scenery_armed = false

func _release_window() -> void:
	scenery_armed = false

func _data() -> String:
	return JSON.stringify({"title":"Entity inspector", "covered":_covered,
		"inspector":{"labels":inspection.labels, "selected":inspection.ids.find(inspection.selected_id),
			"filter":_filter, "creaturesOnly":_creatures, "detail":inspection.detail,
			"status":inspection.status, "canExport":inspection.can_export, "revision":_revision}})

func _action(id: String, value: Variant) -> void:
	match id:
		"@filter":
			_filter = str(value)
			_refresh()
		"@creatures":
			_creatures = bool(value)
			_refresh()
		"@refresh": _refresh()
		"@select":
			if not value is Dictionary or value.get("revision") != _revision: return
			inspection.select(int(value.index))
			_revision += 1
		"@export":
			if value != _revision or not inspection.can_export: return
			inspection.export_selected()
		"@scenery":
			if _pre > 0: return
			scenery_armed = true
		"@cancel": hide()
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
		inspection.inspect_scenery(event.position)
	get_viewport().set_input_as_handled()

func blocks_pointer(point: Vector2) -> bool:
	return visible and (scenery_armed or dragging or get_global_rect().has_point(point))
