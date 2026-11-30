extends "res://systems/draggable_panel.gd"

const Text = preload("res://systems/server_text.gd")
const ModalButtons=preload("res://systems/native_data/modal_button_capture.gd")
var state: Dictionary = {}
var body: VBoxContainer
var portrait: TextureRect
var title_text: RichTextLabel
var native_skin
var scroll: ScrollContainer
var detail_width:=440.0
var detail_font:=17
var admission_pending:=false
var admission_failure:=""
var admission_notice: Label
var modal_lease=preload("res://systems/native_data/modal_lease.gd").new()
var button_capture:=ModalButtons.new()
func set_modal_order(order,surfaces=null,canvas: CanvasLayer=null) -> void:
	modal_lease.configure(self,order,surfaces,canvas);modal_lease.bind_input(self)
	if not visibility_changed.is_connected(modal_visibility_changed):visibility_changed.connect(modal_visibility_changed)
	if not modal_lease.admission_changed.is_connected(modal_admission_changed):modal_lease.admission_changed.connect(modal_admission_changed)
	if visible and not state.is_empty():modal_lease.activate([],"other",superseded_modal_owner)
func modal_visibility_changed() -> void:
	if not is_visible_in_tree():reset_pointer_capture()
	if not visible:modal_lease.retire()
func modal_admission_changed(admitted: bool) -> void:
	if not admitted:reset_pointer_capture()
func bind_pointer_button(button: BaseButton) -> void:
	button_capture.bind(button,allows_pointer_capture)
func allows_pointer_capture() -> bool:
	return is_visible_in_tree() and not state.is_empty() and not admission_pending and modal_lease.admits()
func has_pointer_capture() -> bool:
	if not allows_pointer_capture():return false
	return button_capture.active() or is_instance_valid(native_skin) and native_skin.has_scrollbar_pointer_capture()
func reset_pointer_capture() -> void:
	button_capture.cancel()
	if is_instance_valid(native_skin):native_skin.reset_scrollbar_pointer_capture()
func superseded_modal_owner(_ticket: Dictionary) -> void:reset()
func close_modal_owner() -> void:modal_lease.close()
func _exit_tree() -> void:close_modal_owner()
func _notification(what: int) -> void:
	super(what)
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT,NOTIFICATION_APPLICATION_FOCUS_OUT]:reset_pointer_capture()

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure("Examine", "local-examine", Vector2(90, 90), storage)
	title_text = Text.label({}, 500)
	content.add_child(title_text)
	scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(560, 400)
	content.add_child(scroll)
	var row := HBoxContainer.new()
	scroll.add_child(row)
	portrait = TextureRect.new()
	portrait.custom_minimum_size = Vector2(80, 125)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(portrait)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(body)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(hide)
	content.add_child(close)
	bind_pointer_button(close_button)
	bind_pointer_button(close)
	admission_notice=Label.new();add_child(admission_notice);admission_notice.position=Vector2(20,20);admission_notice.size=Vector2(520,64);admission_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;admission_notice.mouse_filter=Control.MOUSE_FILTER_IGNORE;admission_notice.hide()
	reset()

func reset() -> void:
	reset_pointer_capture()
	modal_lease.retire()
	if native_skin!=null:native_skin.cancel_art_admission()
	dragging=false
	state.clear()
	admission_pending=false;admission_failure=""
	if is_instance_valid(admission_notice):admission_notice.hide()
	portrait.texture = null
	portrait.hide()
	for child in body.get_children():
		body.remove_child(child)
		child.queue_free()
	hide()

func present(message: Dictionary) -> void:
	reset()
	if message.get("close", false):
		return
	state = message.duplicate(true)
	Text.set_text(title_text, message.get("name", {"text": "Examine"}))
	admission_pending=native_skin!=null
	if native_skin!=null: native_skin.present(message)
	render_details(message)
	if native_skin!=null:
		native_skin.request_art_admission()
		return
	show()
	move_to_front()
	modal_lease.activate([],"other",superseded_modal_owner)
func admit_ready() -> void:
	if state.is_empty() or not admission_pending:return
	admission_pending=false;admission_failure="";admission_notice.hide()
	window_column.hide()
	show();move_to_front();modal_lease.activate([],"other",superseded_modal_owner)
	if is_instance_valid(native_skin) and native_skin.owner_ui.has_method("request_examine_tables"):native_skin.owner_ui.request_examine_tables()
func admit_failure(reason: String) -> void:
	if state.is_empty() or not admission_pending:return
	admission_pending=false;admission_failure=reason;admission_notice.text="Examine art unavailable: "+reason;admission_notice.show()
	window_column.show()
	show();move_to_front();modal_lease.activate([],"other",superseded_modal_owner)
	if is_instance_valid(native_skin) and native_skin.owner_ui.has_method("request_examine_tables"):native_skin.owner_ui.request_examine_tables()

func detail(rich: Dictionary) -> RichTextLabel:
	var label:=Text.label({},detail_width); label.add_theme_font_size_override("normal_font_size",detail_font)
	if native_skin!=null: native_skin.style_detail(label)
	Text.set_text(label,rich); return label
func render_details(message: Dictionary) -> void:
	for child in body.get_children():
		body.remove_child(child); child.queue_free()
	var original_body: bool=native_skin!=null and message.has("nativeBody")
	body.add_theme_constant_override("separation",0 if original_body else 4)
	if original_body: body.add_child(detail(message.nativeBody))
	else:
		for key in ["condition", "reaction", "description"]:
			if message.has(key): body.add_child(detail(message[key]))
		for row in message.get("facts", []):
			body.add_child(detail({"text": str(row.name) + ":"}))
			body.add_child(detail(row.rich))
	for key in ["properties", "effects"]:
		var values: Array = message.get(key, [])
		if not values.is_empty() or key=="properties" and int(message.get("propertyCount",0))>0:
			body.add_child(detail(message.get("propertyHeading",{"text":"Item properties"}) if key=="properties" else {"text":"Effects"}))
			for value in values:
				body.add_child(detail(value.rich if key == "properties" else value))
	for warning in message.get("warnings", []):
		body.add_child(detail({"text": str(warning)}))
	if native_skin!=null: native_skin.details_changed()
func refresh_properties(properties: Array,warnings: Array,target_id: int,revision: int) -> bool:
	if not visible and not admission_pending or int(state.get("targetId",-1))!=target_id or int(state.get("revision",-1))!=revision: return false
	state.properties=properties.duplicate(true); state.warnings=warnings.duplicate()
	render_details(state); return true

func set_portrait(message: Dictionary) -> bool:
	if not visible and not admission_pending or state.is_empty() or int(message.get("revision", -1)) != int(state.get("revision", -2)) or int(message.get("targetId", -1)) != int(state.get("targetId", -2)):
		return false
	if native_skin!=null and native_skin.owner_ui.inventory.retained_item_icons and str(state.get("type",""))=="item":return false
	var url := str(message.get("image", ""))
	if not url.begins_with("data:image/png;base64,") or url.length() > 350000:
		return false
	var image := Image.new()
	if image.load_png_from_buffer(Marshalls.base64_to_raw(url.substr(22))) != OK or image.get_width() > 1024 or image.get_height() > 1024:
		return false
	portrait.texture = ImageTexture.create_from_image(image)
	portrait.show()
	return true

func set_native_portrait(texture: Texture2D,target_id: int,revision: int) -> bool:
	if texture==null or not visible and not admission_pending or int(state.get("targetId",-1))!=target_id or int(state.get("revision",-1))!=revision: return false
	portrait.texture=texture; portrait.show(); return true
