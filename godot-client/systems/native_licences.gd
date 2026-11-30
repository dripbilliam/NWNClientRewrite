extends Control

var components: ItemList
var notice: TextEdit
var open_document: Button
var panel: PanelContainer
var heading: Label
var close_button: Button
var document_path: String
var licence_texts: Dictionary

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

func add_component(label: String, data: Dictionary) -> void:
	var index := components.add_item(label)
	components.set_item_metadata(index, data)

func add_file(label: String, path: String) -> void:
	if FileAccess.file_exists(path):
		add_component(label, {"path": path})

func load_components() -> void:
	var root := OS.get_environment("NWN_CLIENT_NOTICE_ROOT")
	if root.is_empty():
		root = ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	add_component("Godot Engine", {"body": Engine.get_license_text()})
	licence_texts = Engine.get_license_info()
	for library: Dictionary in Engine.get_copyright_info():
		if library.name != "Godot Engine":
			add_component(str(library.name), {"parts": library.parts})
	add_file("CX", root.path_join("godot-client/native/CX-LICENSE.txt"))
	add_file("libhydrogen", root.path_join("tooling/native/libhydrogen-LICENSE.txt"))
	add_file("zstd (content reader)", root.path_join("tooling/native/content-reader/zstd-LICENSE.txt"))
	var version := OS.get_environment("NWN_CLIENT_NOTICE_NODE_VERSION")
	if not version.is_empty():
		var label := "Node.js " + version
		var installed := OS.get_environment("NWN_CLIENT_NOTICE_NODE_DIRECTORY").path_join("LICENSE")
		var versioned := root.path_join("godot-client/tools/portable/node-" + version + "-LICENSE.txt")
		if FileAccess.file_exists(installed):
			add_file(label, installed)
		elif FileAccess.file_exists(versioned):
			add_file(label, versioned)
		else:
			add_component(label, {"document": "https://raw.githubusercontent.com/nodejs/node/" + version + "/LICENSE"})
	var electron := OS.get_environment("NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY")
	if not electron.is_empty():
		add_file("Electron", electron.path_join("LICENSE"))
		var chromium := electron.path_join("LICENSES.chromium.html")
		if FileAccess.file_exists(chromium):
			add_component("Chromium and bundled dependencies", {"document": chromium})

func select_component(index: int) -> void:
	var data: Dictionary = components.get_item_metadata(index)
	document_path = str(data.get("document", ""))
	open_document.visible = not document_path.is_empty()
	if data.has("parts"):
		var sections := PackedStringArray()
		for part: Dictionary in data.parts:
			var copyright := "\n".join(part.copyright)
			var licence := str(licence_texts.get(part.license, part.license))
			sections.append(copyright + "\n\n" + licence)
		notice.text = "\n\n".join(sections)
	elif data.has("path"):
		notice.text = FileAccess.get_file_as_string(data.path)
		if notice.text.is_empty():
			notice.text = "This notice could not be read."
	elif data.has("body"):
		notice.text = data.body
	else:
		notice.text = components.get_item_text(index)
	notice.scroll_vertical = 0
