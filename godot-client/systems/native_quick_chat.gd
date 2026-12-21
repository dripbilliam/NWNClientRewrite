extends PanelContainer
## Godot-only view of the installed Quick Chat categories.
signal request(message: Dictionary)

const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
var menu
var lease:
	get: return menu.lease
var text_owner
var chat_panel: Control
var fonts
var options_window
var font_name := ""
var list: VBoxContainer
var categories: Array:
	get: return menu.categories
var page: Array:
	get: return menu.page
var page_revision: int:
	get: return menu.page_revision

func configure(ui, canvas: CanvasLayer) -> void:
	text_owner = ui.text
	chat_panel = ui.chat
	fonts = ui.popup_fonts
	options_window = ui.popup_options
	theme = ui.controls.theme
	list = VBoxContainer.new()
	add_child(list)
	list.minimum_size_changed.connect(reset_size)
	options_window.settings_changed.connect(apply_font_preferences)
	apply_font_preferences(options_window.values)
	menu = preload("res://systems/native_data/quick_chat_menu.gd").new()
	add_child(menu)
	menu.configure(ui, self, canvas)
	menu.request.connect(request.emit)
	menu.page_changed.connect(_render_page)
	menu.dismissed.connect(hide)
	resized.connect(place)
	get_viewport().size_changed.connect(place)
	hide()

func open(scope: Array) -> void:
	menu.open(scope)

func place() -> void:
	var viewport_size := get_viewport_rect().size
	var origin := chat_panel.get_global_rect().position if is_instance_valid(chat_panel) else Vector2(12,viewport_size.y)
	position = Vector2(origin.x,origin.y-size.y-4.0).clamp(Vector2.ZERO,(viewport_size-size).max(Vector2.ZERO))

func apply_font_preferences(value: Dictionary) -> void:
	var requested := DialogFont.font_name(bool(value.get(DialogFont.KEY,DialogFont.DEFAULT)))
	if requested == font_name:
		return
	font_name = requested
	fonts.request(font_name)
	for control in list.get_children():
		fonts.bind(control,font_name)

func present(rows: Array) -> void:
	menu.present(rows)

func _render_page() -> void:
	var rows: Array = page
	for child in list.get_children():
		fonts.unbind(child)
		list.remove_child(child)
		child.queue_free()
	for index in rows.size():
		var row: Variant = rows[index]
		if not row is Dictionary: continue
		var hotkey := int(row.get("Hotkey",0))
		var label: String = text_owner.raw({"strRef":row.get("Text",-1)})
		if hotkey<=0 or hotkey>255 or label.is_empty(): continue
		var button := Button.new()
		button.text = "%s: %s" % [String.chr(hotkey),label]
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(select_row.bind(index,page_revision))
		list.add_child(button)
		fonts.bind(button,font_name)
	reset_size()
	if menu.visible and not visible:
		show()
		place()

func select_row(index: int, revision: int) -> void:
	menu.select_row(index, revision)

func cancel() -> void:
	menu.cancel()

func blocks_pointer(point: Vector2) -> bool:
	return visible and lease.admits() and get_global_rect().has_point(point)

func dismiss() -> void:
	menu.dismiss()

func close() -> void:
	menu.close()
	if is_instance_valid(options_window) and options_window.settings_changed.is_connected(apply_font_preferences):
		options_window.settings_changed.disconnect(apply_font_preferences)
	if is_instance_valid(fonts):
		for control in list.get_children():
			fonts.unbind(control)
