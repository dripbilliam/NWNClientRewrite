extends "res://systems/draggable_panel.gd"

signal tree_requested(serial: int)
signal retired(serial: int, previous_scope: Array)
signal placement_requested(serial: int, object_type: int, resref: String)
signal input_suspended

const Identity=preload("res://systems/native_data/player_identity.gd")
const TYPES:=[5,6,7,9,12,13,15]
const MAX_SERIAL:=9007199254740991
const MAX_OBJECT_ID:=4294967295
var scope_query:=Callable()
var input_query:=Callable()
var tree: Tree
var status: Label
var create_button: Button
var alloy
var alloy_inputs: Control
var view_id:=-1
var scope: Array=[]
var serial:=0
var waiting:=false
var input_admitted:=false
var fragments:=PackedStringArray()

func setup(owned_scope: Callable, accept_input: Callable, storage: String, owner_ui = null) -> void:
	scope_query=owned_scope;input_query=accept_input
	close_hides=false
	close_requested.connect(dismiss)
	hide();set_process(false);set_process_input(false)
	if owner_ui!=null:
		configure_placement("DM Creator","dm_creator",Vector2(128,90),storage)
		add_theme_stylebox_override("panel",StyleBoxEmpty.new())
		alloy_inputs=Control.new()
		alloy_inputs.mouse_filter=Control.MOUSE_FILTER_IGNORE
		add_child(alloy_inputs)
		alloy=preload("res://tools/alloy/cx_dm_creator.gd").new(self,owner_ui)
		return
	configure("DM Creator", "dm_creator", Vector2(128,90), storage)
	custom_minimum_size=Vector2(420,440)
	status=Label.new()
	content.add_child(status)
	tree=Tree.new()
	tree.hide_root=true
	tree.size_flags_vertical=Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size.y=320
	content.add_child(tree)
	tree.item_selected.connect(update_create)
	tree.nothing_selected.connect(update_create)
	create_button=Button.new()
	create_button.text="Create"
	create_button.disabled=true
	create_button.pressed.connect(request_placement)
	content.add_child(create_button)

func active() -> bool:
	return not scope.is_empty()

func same_owner() -> bool:
	return active() and scope_query.is_valid() and scope_query.call()==scope

func can_interact() -> bool:
	return input_query.is_valid() and bool(input_query.call())

func toggle() -> bool:
	if not scope_query.is_valid() or not can_interact():return false
	var current: Array=scope_query.call()
	if current.is_empty():return false
	if active() and same_owner():
		dismiss()
		return true
	dismiss()
	serial+=1;scope=current.duplicate();waiting=true
	if alloy!=null:alloy.reset("Loading palettes…")
	else:
		status.text="Loading palettes…";status.show();tree.hide()
	show();move_to_front();set_process(true);observe_scope()
	tree_requested.emit(serial)
	return true

func dismiss() -> void:
	var previous:=scope
	scope=[];waiting=false;input_admitted=false;dragging=false
	fragments.clear()
	hide();set_process(false);set_process_input(false)
	if alloy!=null:alloy.reset()
	elif is_instance_valid(tree):tree.clear()
	if not previous.is_empty():retired.emit(serial,previous)

func observe_scope() -> void:
	if not active():return
	if not same_owner():
		dismiss()
		return
	var admitted:=can_interact()
	if admitted==input_admitted:return
	input_admitted=admitted
	set_process_input(admitted)
	if not admitted:
		dragging=false
		input_suspended.emit()
	mouse_behavior_recursive=Control.MOUSE_BEHAVIOR_INHERITED if admitted else Control.MOUSE_BEHAVIOR_DISABLED
	focus_behavior_recursive=Control.FOCUS_BEHAVIOR_INHERITED if admitted else Control.FOCUS_BEHAVIOR_DISABLED
	if alloy!=null:
		if not admitted:alloy.cancel_input()
	else:close_button.disabled=not admitted
	update_create()

func _process(_delta: float) -> void:
	observe_scope()

func _title_input(event: InputEvent) -> void:
	if input_admitted:super._title_input(event)

func blocks_pointer(point: Vector2) -> bool:
	return is_visible_in_tree() and same_owner() and get_global_rect().has_point(point)

func receive(reply: Dictionary) -> void:
	if not waiting or not same_owner():return
	if not matches_number(reply.get("requestId"),serial,MAX_SERIAL) or not matches_number(reply.get("generation"),scope[0],MAX_SERIAL):return
	if not matches_number(reply.get("areaId"),scope[1],MAX_OBJECT_ID) or not matches_number(reply.get("actorId"),scope[2],MAX_OBJECT_ID):return
	if reply.get("accepted")!=true or not reply.get("lastFragment") is bool or not reply.get("fragment") is String or not matches_number(reply.get("fragmentIndex"),fragments.size(),MAX_SERIAL):
		reject_tree()
		return
	fragments.append(reply.fragment)
	if not reply.lastFragment:return
	waiting=false
	var rows: Variant=JSON.parse_string("".join(fragments))
	fragments.clear()
	if not rows is Array:
		reject_tree()
		return
	if alloy!=null:
		alloy.accept(rows)
		return
	var root:=tree.create_item()
	add_rows(root,rows)
	status.hide();tree.show()

func reject_tree() -> void:
	waiting=false
	fragments.clear()
	if alloy!=null:alloy.reset("Creator palettes unavailable.")
	else:status.text="Creator palettes unavailable."
	update_create()

func selected_placement() -> Dictionary:
	if not input_admitted or not same_owner():return {}
	var value: Variant
	if alloy!=null:
		value=alloy.placement()
	else:
		if not tree.visible:return {}
		var selected:=tree.get_selected()
		if selected==null:return {}
		value=selected.get_metadata(0)
	if not value is Dictionary:return {}
	var named: bool=value.type in [12,15]
	return value if named==value.resref.is_empty() else {}

func update_create() -> void:
	if alloy!=null:return
	create_button.disabled=selected_placement().is_empty()

func request_placement() -> void:
	var selected:=selected_placement()
	if not selected.is_empty():placement_requested.emit(serial,selected.type,selected.resref)

func matches_number(value: Variant, expected: int, maximum: int) -> bool:
	return Identity.integer(value,maximum) and int(value)==expected

func valid_row(value: Variant) -> bool:
	if not value is Dictionary or not value.get("label") is String:return false
	if value.get("kind")=="folder":return value.get("children") is Array
	return value.get("kind")=="entry" and Identity.integer(value.get("type"),15) and int(value.type) in TYPES and value.get("resref") is String

func add_rows(parent: TreeItem,rows: Array) -> void:
	for value in rows:
		if not valid_row(value):continue
		var item:=tree.create_item(parent)
		item.set_text(0,value.label)
		if value.kind=="folder":
			add_rows(item,value.children)
			item.collapsed=true
		else:
			item.set_metadata(0,{"type":int(value.type),"resref":value.resref})
