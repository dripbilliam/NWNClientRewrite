extends PanelContainer

signal accepted(request_id: int, object_type: int, value: String)

const ModalLease=preload("res://systems/native_data/modal_lease.gd")
const ModalButtons=preload("res://systems/native_data/modal_button_capture.gd")
const PROMPTS:={12:6630,15:6631}
var lease:=ModalLease.new()
var buttons:=ModalButtons.new()
var surface: Control
var label: Label
var field: LineEdit
var ok: Button
var cancel: Button
var text_owner
var request_id:=-1
var object_type:=-1

func configure(root: Control,order,surfaces,text) -> void:
	surface=root;text_owner=text
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	grow_horizontal=Control.GROW_DIRECTION_BOTH
	grow_vertical=Control.GROW_DIRECTION_BOTH
	custom_minimum_size.x=360
	var body:=VBoxContainer.new()
	add_child(body)
	label=Label.new()
	body.add_child(label)
	field=LineEdit.new()
	body.add_child(field)
	var actions:=HBoxContainer.new()
	actions.alignment=BoxContainer.ALIGNMENT_CENTER
	body.add_child(actions)
	ok=Button.new()
	cancel=Button.new()
	ok.text=caption(66)
	cancel.text=caption(67)
	actions.add_child(ok)
	actions.add_child(cancel)
	lease.configure(self,order,surfaces,surface.get_parent() as CanvasLayer)
	lease.bind_input(self)
	buttons.bind(ok,active)
	buttons.bind(cancel,active)
	ok.pressed.connect(submit)
	cancel.pressed.connect(dismiss)
	field.text_submitted.connect(func(_text:String):submit())
	hide();set_process_input(false)

func caption(reference: int) -> String:
	return str(text_owner.raw({"strRef":reference}))

func open(owner_scope: Array,next_request: int,next_type: int) -> void:
	if visible or not PROMPTS.has(next_type):return
	request_id=next_request;object_type=next_type
	label.text=caption(PROMPTS[next_type])
	field.clear()
	lease.activate(owner_scope+[request_id,object_type],"other",func(_ticket):dismiss())
	if not lease.active or not lease.admits():
		dismiss()
		return
	surface.mouse_filter=Control.MOUSE_FILTER_STOP
	show();field.grab_focus();set_process_input(true)

func active() -> bool:
	return is_visible_in_tree() and lease.active and lease.admits()

func submit() -> void:
	if not active():return
	var text:=field.text
	var selected_type:=object_type
	var serial:=request_id
	dismiss()
	if selected_type!=15 or not text.is_empty():accepted.emit(serial,selected_type,text)

func dismiss() -> void:
	request_id=-1;object_type=-1
	buttons.cancel()
	hide();set_process_input(false)
	if is_instance_valid(field):field.clear()
	if is_instance_valid(surface):surface.mouse_filter=Control.MOUSE_FILTER_IGNORE
	lease.retire()

func _input(event: InputEvent) -> void:
	if active() and event is InputEventKey and event.pressed and not event.echo and event.keycode==KEY_ESCAPE:
		dismiss()
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:buttons.cancel()

func _exit_tree() -> void:
	lease.close()
