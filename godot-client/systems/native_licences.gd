extends Control

var components: ItemList
var notice: TextEdit
var open_document: Button
var panel: PanelContainer
var heading: Label
var close_button: Button
var document_path: String
var notices := preload("res://systems/native_data/installed_notices.gd").new()

func _ready() -> void:
	set_as_top_level(true)
	mouse_filter = Control.MOUSE_FILTER_STOP
	panel = PanelContainer.new()
	add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	heading = Label.new()
	heading.text = "Open-Source Licences"
	stack.add_child(heading)
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(columns)
	components = ItemList.new()
	components.custom_minimum_size.x = 160
	components.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_child(components)
	var details := VBoxContainer.new()
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.add_child(details)
	notice = TextEdit.new()
	notice.editable = false
	notice.scroll_fit_content_height = false
	notice.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notice.size_flags_vertical = Control.SIZE_EXPAND_FILL
	details.add_child(notice)
	open_document = Button.new()
	open_document.text = "Open notice"
	open_document.pressed.connect(func():
		if not document_path.is_empty() and OS.shell_open(document_path) != OK:
			notice.text = "Could not open this notice.\n" + document_path)
	details.add_child(open_document)
	components.item_selected.connect(select_component)
	close_button = Button.new()
	close_button.text = "Close"
	close_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	close_button.pressed.connect(hide)
	stack.add_child(close_button)
	get_viewport().size_changed.connect(place)
	hide()

func show_licences() -> void:
	if components.item_count == 0:
		load_components()
	components.deselect_all()
	notice.text = "Nothing selected."
	open_document.hide()
	document_path = ""
	place()
	show()
	components.grab_focus()

func place() -> void:
	global_position = Vector2.ZERO
	size = get_viewport_rect().size
	panel.size = Vector2(500, 400).min((size - Vector2(12, 12)).max(Vector2.ZERO))
	panel.position = (size - panel.size) * 0.5

func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()

func load_components() -> void:
	notices.load_components()
	for label in notices.names: components.add_item(label)

func select_component(index: int) -> void:
	document_path = str(notices.sources[index].get("document", ""))
	open_document.visible = not document_path.is_empty()
	notice.text = notices.text(index)
	notice.scroll_vertical = 0
