extends "res://systems/draggable_panel.gd"

const Repository=preload("res://systems/inventory_repository.gd")
const INVALID:=2130706432
var inventory: Control
var repository: Repository
var pager: Label
var previous: Button
var next: Button
var floating:=true
var floating_position: Vector2
var icon_host: Control
var container_owner_id:=INVALID
var container_serial:=-1

func setup(owner: Control, storage: String) -> void:
	inventory=owner
	configure("Loot", "inventory-loot", Vector2(1040,95), storage)
	floating_position=position
	close_hides=false
	custom_minimum_size=Vector2.ZERO
	heading.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	close_button.tooltip_text="Close container"
	close_requested.connect(_command.bind("close"))
	var navigation:=HBoxContainer.new()
	content.add_child(navigation)
	previous=Button.new()
	previous.text="‹"
	previous.tooltip_text="Previous container page"
	previous.focus_mode=Control.FOCUS_NONE
	previous.pressed.connect(_command.bind("previous"))
	navigation.add_child(previous)
	pager=Label.new()
	pager.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	pager.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	navigation.add_child(pager)
	next=Button.new()
	next.text="›"
	next.tooltip_text="Next container page"
	next.focus_mode=Control.FOCUS_NONE
	next.pressed.connect(_command.bind("next"))
	navigation.add_child(next)
	repository=Repository.new()
	repository.inventory=inventory
	repository.channel="C"
	repository.columns=7
	repository.rows=5
	repository.bottom_origin=true
	repository.clip_contents=true
	repository.size_flags_horizontal=Control.SIZE_SHRINK_CENTER
	content.add_child(repository)
	set_cell_size(30)
	hide()

func set_cell_size(cell: int) -> void:
	repository.cell_size=cell
	repository.custom_minimum_size=Vector2(repository.columns,repository.rows)*cell
	repository.queue_redraw()

func attach(parent: Control, detached: bool) -> void:
	if get_parent()==parent: return
	if floating: floating_position=position
	dragging=false
	floating=detached
	reparent(parent,false)
	heading.mouse_filter=Control.MOUSE_FILTER_STOP if floating else Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal=Control.SIZE_SHRINK_CENTER
	size_flags_vertical=Control.SIZE_SHRINK_CENTER
	reset_size()
	if floating:
		set_anchors_preset(Control.PRESET_TOP_LEFT)
		position=floating_position
		_clamp()
		move_to_front()

func refresh(container: Dictionary) -> void:
	var owner_id:=int(container.get("ownerId",INVALID))
	var serial:=int(container.get("serial",-1))
	var connected:=owner_id!=INVALID
	if owner_id!=container_owner_id or serial!=container_serial:
		container_owner_id=owner_id
		container_serial=serial
		# Retire any button press aimed at the previous container before re-enabling its controls.
		for button in [close_button,previous,next]:
			button.disabled=true
	var caption:=str(container.get("title",""))
	set_caption((caption if not caption.is_empty() else "Loot") if connected else "No container open")
	var pages:=maxi(1,int(container.get("pageCount",1)))
	pager.text="%d / %d"%[int(container.get("page",0))+1,pages] if connected else "—"
	previous.disabled=not connected or pages==1
	next.disabled=previous.disabled
	close_button.disabled=not connected
	repository.mouse_filter=Control.MOUSE_FILTER_STOP if connected else Control.MOUSE_FILTER_IGNORE

func _command(operation: String) -> void:
	if not close_button.disabled:
		inventory.request.emit({"kind":"inventory-container","viewId":inventory.view_id,"operation":operation})

func _clamp() -> void:
	if not floating: return
	var parent: Control=get_parent()
	var room:=parent.get_global_transform_with_canvas().affine_inverse()*get_viewport_rect() if parent!=null else get_viewport_rect()
	position=position.clamp(room.position,(room.end-size).max(room.position))
