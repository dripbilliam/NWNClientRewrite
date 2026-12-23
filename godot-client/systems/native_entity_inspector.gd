extends "res://systems/draggable_panel.gd"

var inspection := preload("res://systems/native_entity_inspection.gd").new()
var filter: LineEdit
var creature_only: CheckBox
var entities: ItemList
var detail: TextEdit
var status: Label
var export_button: Button

var context_provider: Callable:
	get: return inspection.context_provider
	set(value): inspection.context_provider = value
var name_provider: Callable:
	get: return inspection.name_provider
	set(value): inspection.name_provider = value
var export_prefix: String:
	get: return inspection.export_prefix
	set(value): inspection.export_prefix = value
var ids: Array[int]:
	get: return inspection.ids
var selected_id: int:
	get: return inspection.selected_id
var selected_world: int:
	get: return inspection.selected_world
var selected_generation: int:
	get: return inspection.selected_generation
var selected_lifetime: Array:
	get: return inspection.selected_lifetime
var last_export: String:
	get: return inspection.last_export
var scenery_armed := false

func setup(context: Callable,names: Callable,prefix: String,layout: String="user://native-menu-layout.cfg") -> void:
	inspection.configure(context, names, prefix)
	configure("Entity inspector","entity-inspector",Vector2(100,70),layout)
	custom_minimum_size=Vector2(720,440)
	var tools:=HBoxContainer.new(); content.add_child(tools)
	filter=LineEdit.new(); filter.placeholder_text="Search name or object ID"; filter.size_flags_horizontal=Control.SIZE_EXPAND_FILL; tools.add_child(filter)
	creature_only=CheckBox.new(); creature_only.text="Creatures only"; creature_only.button_pressed=true; creature_only.focus_mode=Control.FOCUS_NONE; tools.add_child(creature_only)
	var refresh:=Button.new(); refresh.text="Refresh"; refresh.focus_mode=Control.FOCUS_NONE; tools.add_child(refresh); refresh.pressed.connect(refresh_entities)
	var scenery:=Button.new();scenery.text="Inspect scenery";scenery.tooltip_text="Click a surface to export its model and Part. Escape cancels. No movement command is sent.";scenery.focus_mode=Control.FOCUS_NONE;tools.add_child(scenery);scenery.pressed.connect(func():scenery_armed=true;hide())
	var split:=HSplitContainer.new(); split.custom_minimum_size=Vector2(700,330); split.size_flags_vertical=Control.SIZE_EXPAND_FILL; content.add_child(split)
	entities=ItemList.new(); entities.custom_minimum_size=Vector2(235,300); entities.size_flags_vertical=Control.SIZE_EXPAND_FILL; entities.focus_mode=Control.FOCUS_NONE; split.add_child(entities)
	detail=TextEdit.new(); detail.editable=false; detail.custom_minimum_size=Vector2(450,300); detail.size_flags_horizontal=Control.SIZE_EXPAND_FILL; split.add_child(detail)
	var footer:=HBoxContainer.new(); content.add_child(footer)
	status=Label.new(); status.text=inspection.status; status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; status.custom_minimum_size.x=510; status.size_flags_horizontal=Control.SIZE_EXPAND_FILL; footer.add_child(status)
	export_button=Button.new(); export_button.text="Export entity JSON"; export_button.focus_mode=Control.FOCUS_NONE; export_button.disabled=true; footer.add_child(export_button); export_button.pressed.connect(export_selected)
	filter.text_changed.connect(func(_value):refresh_entities()); creature_only.toggled.connect(func(_value):refresh_entities()); entities.item_selected.connect(select_entity)
	hide()

func context() -> Dictionary:
	return inspection.context()

func known_sources(scope: Dictionary, world: Node) -> Dictionary:
	return inspection.known_sources(scope, world)

func entity_name(source: Dictionary) -> String:
	return inspection.entity_name(source)

func open() -> void:
	show()
	move_to_front()
	refresh_entities()

func reset() -> void:
	scenery_armed = false
	inspection.reset()
	if entities != null:
		entities.clear()
		_update_detail()
	hide()

func refresh_entities() -> void:
	inspection.refresh(filter.text, creature_only.button_pressed)
	entities.clear()
	for label in inspection.labels: entities.add_item(label)
	if selected_id >= 0: entities.select(ids.find(selected_id))
	_update_detail()

func selected_snapshot() -> Dictionary:
	return inspection.selected_snapshot()

func trace_request(world: Node, scope: Dictionary, extra: Dictionary = {}) -> Dictionary:
	return inspection.trace_request(world, scope, extra)

func _input(event: InputEvent) -> void:
	if not scenery_armed:return
	if event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE:
		scenery_armed=false;show();get_viewport().set_input_as_handled();return
	if not event is InputEventMouseButton or not event.pressed or event.button_index!=MOUSE_BUTTON_LEFT:return
	scenery_armed=false;get_viewport().set_input_as_handled()
	show()
	move_to_front()
	inspection.inspect_scenery(event.position)
	_update_detail()

func note_scenery_hit_interaction(world: Node, value: Dictionary) -> void:
	inspection.note_scenery_hit_interaction(world, value)

func select_entity(index: int) -> void:
	inspection.select(index)
	_update_detail()

func export_selected() -> void:
	inspection.export_selected()
	_update_detail()

func write_export(value: Dictionary, suffix: String) -> void:
	inspection.write_export(value, suffix)
	_update_detail()

func _update_detail() -> void:
	if selected_id < 0: entities.deselect_all()
	detail.text = inspection.detail
	status.text = inspection.status
	export_button.disabled = not inspection.can_export

func blocks_pointer(point: Vector2) -> bool:
	return visible and get_global_rect().has_point(point)
