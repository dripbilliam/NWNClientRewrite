extends PanelContainer
## Projects the installed QUICKCHAT GFF. The session still owns both packet writers.
signal request(message: Dictionary)

const Lease = preload("res://systems/native_data/modal_lease.gd")
const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
var lease = Lease.new()
var assets
var text_owner
var bindings
var chat_panel: Control
var fonts
var options_window
var font_name := ""
var list: VBoxContainer
var source_job := -1
var categories: Array = []
var page: Array = []
var page_revision := 0

func configure(ui, canvas: CanvasLayer) -> void:
	assets = ui.assets
	text_owner = ui.text
	bindings = ui.key_bindings
	chat_panel = ui.chat
	fonts = ui.popup_fonts
	options_window = ui.popup_options
	theme = ui.controls.theme
	list = VBoxContainer.new()
	add_child(list)
	list.minimum_size_changed.connect(reset_size)
	options_window.settings_changed.connect(apply_font_preferences)
	apply_font_preferences(options_window.values)
	lease.configure(self,ui.modal_order,ui.modal_surfaces,canvas)
	lease.bind_input(self)
	assets.completed.connect(prepared)
	source_job = assets.request("quickchat",2037,"gff",{"immutable_source":true})
	resized.connect(place)
	get_viewport().size_changed.connect(place)
	hide()
	set_process_input(false)

func prepared(id: int, result: Dictionary) -> void:
	if id != source_job: return
	source_job = -1
	if result.error.is_empty() and result.value.get("type")=="GFF ":
		var rows: Variant = result.value.root.get("CategoryList",[])
		if rows is Array: categories = rows

func open(scope: Array) -> void:
	if categories.is_empty() or visible or bindings.blocked(): return
	present(categories)
	lease.activate(scope,"other",func(_ticket): dismiss())
	if not lease.admits():
		dismiss()
		return
	bindings.set_gameplay_shortcuts_suspended(true)
	show()
	place()
	set_process_input(true)
	notify("open")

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
	page = rows
	page_revision += 1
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

func select_row(index: int, revision: int) -> void:
	if not visible or not lease.admits() or revision!=page_revision or index<0 or index>=page.size(): return
	var row: Dictionary = page[index]
	var hotkey := int(row.get("Hotkey",0))
	var children: Array = row.get("CategoryList",[])
	if not children.is_empty():
		notify("select",hotkey)
		present(children)
		return
	var sounds: Array = row.get("ActionList",[])
	var sound := -1
	if not sounds.is_empty():
		var selected: Dictionary = sounds[0 if sounds.size()==1 else randi()%sounds.size()]
		sound = int(selected.get("SoundID",-1))
	dismiss()
	notify("select",hotkey,sound)

func _input(event: InputEvent) -> void:
	if not visible or not lease.admits() or not event is InputEventKey or not event.pressed or event.echo: return
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return
	var key: int = event.unicode
	if key==0 and event.keycode>0 and event.keycode<128: key=event.keycode
	if event.keycode!=KEY_ESCAPE and (key<32 or key>255): return
	get_viewport().set_input_as_handled()
	if key>=97 and key<=122: key-=32
	if event.keycode!=KEY_ESCAPE:
		for index in page.size():
			var row: Variant = page[index]
			if row is Dictionary and int(row.get("Hotkey",0))==key:
				select_row(index,page_revision)
				return
	cancel()

func cancel() -> void:
	if not visible or not lease.admits(): return
	dismiss()
	notify("dismiss")

func blocks_pointer(point: Vector2) -> bool:
	return visible and lease.admits() and get_global_rect().has_point(point)

func notify(operation: String, hotkey: int=0, sound: int=-1) -> void:
	var message := {"kind":"native-panel","panel":"quick-chat-menu","operation":operation,"selection":hotkey,"open":operation!="dismiss"}
	if sound>=0 and sound<=65535: message.quickChat=sound
	request.emit(message)

func dismiss() -> void:
	if visible and is_instance_valid(bindings): bindings.set_gameplay_shortcuts_suspended(false)
	lease.retire()
	hide()
	page = []
	page_revision += 1
	set_process_input(false)

func close() -> void:
	dismiss()
	lease.close()
	if is_instance_valid(options_window) and options_window.settings_changed.is_connected(apply_font_preferences):
		options_window.settings_changed.disconnect(apply_font_preferences)
	if is_instance_valid(fonts):
		for control in list.get_children():
			fonts.unbind(control)
	if is_instance_valid(assets) and assets.completed.is_connected(prepared): assets.completed.disconnect(prepared)
