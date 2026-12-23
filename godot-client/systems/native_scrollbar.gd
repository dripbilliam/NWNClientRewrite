extends Control
## Input, capture and repeat for CX scrollbars. CX supplies the bounds and hit tests.
const Repeat=preload("res://systems/native_data/gui_repeat.gd")
const ModalLease=preload("res://systems/native_data/modal_lease.gd")
var scroll: ScrollContainer
var range_control: VScrollBar
var up: BaseButton
var down: BaseButton
var alloy_bounds_ready:=false
var alloy_pick: Callable
var alloy_owner: int=-1
var alloy_thumb_y:=0.0
var alloy_track_y:=0.0
var alloy_travel:=0.0
var dragging:=false
var drag_offset:=0.0
var drag_start_value:=0.0
var line_step:=14.0
var visible_units_override:=-1 # Some original programmatic grids use logical page units.
var closed:=false
var repeat_clock:=Repeat.new()
var arrow_direction:=0
var page_direction:=0
var page_held:=false
var arrow_mouse_down:=false

func configure_input(owner: ScrollContainer,step_pixels: float) -> void:
	hide()
	scroll=owner
	range_control=scroll.get_v_scroll_bar()
	line_step=maxf(1,step_pixels)
	scroll.gui_input.connect(content_input)
	mouse_filter=Control.MOUSE_FILTER_STOP
	focus_mode=Control.FOCUS_NONE
	visibility_changed.connect(func():
		if not is_visible_in_tree(): cancel_drag(); stop_repeat())

func bind_arrow(button: BaseButton,direction: String) -> void:
	button.gui_input.connect(observe_arrow_pointer.bind(button))
	button.button_down.connect(func():begin_arrow(-1 if direction=="up" else 1))
	button.button_up.connect(stop_repeat)
	if direction=="up": up=button
	else: down=button

func watch_range() -> void:
	range_control.value_changed.connect(changed)
	range_control.changed.connect(refresh)

func register_capture() -> void:
	var owner_root:=get_parent()
	while owner_root!=null:
		if owner_root.has_method("register_scrollbar_capture"):
			owner_root.call("register_scrollbar_capture",self)
			break
		owner_root=owner_root.get_parent()

func configure_alloy(panel,step_pixels: float) -> void:
	alloy_pick=panel.alloy_party_pick
	alloy_owner=panel.actor_id
	set_process(false)
	configure_input(panel.scroll,step_pixels)
	for direction in ["up","down"]:
		var button: BaseButton=panel._button(panel.rows[0])
		button.focus_mode=Control.FOCUS_NONE
		panel.prepare_alloy_button(button,{"resource":"pb_scrl_"+direction})
		add_child(button)
		bind_arrow(button,direction)
	watch_range()
	register_capture()
	refresh()

func input_ready() -> bool:
	return alloy_bounds_ready

func alloy_hit(local: Vector2) -> String:
	if closed or not alloy_bounds_ready or not is_visible_in_tree() or not alloy_pick.is_valid(): return ""
	return alloy_pick.call(alloy_owner,get_global_transform_with_canvas()*local)

# CX owns the model, animation, measurement and hits. Only the current
# panel-local input geometry is needed for capture and drag arithmetic.
func apply_alloy_bounds(body: Rect2,slider: Rect2,upper: Rect2,lower: Rect2,track: Rect2,travel: float) -> bool:
	if closed or not alloy_pick.is_valid(): return false
	for rect in [body,slider,upper,lower]:
		if not rect.has_area() or not rect.position.is_finite() or not rect.end.is_finite(): return false
	if not track.position.is_finite() or not track.end.is_finite() or track.size.y<=0 or not is_finite(travel) or travel<0: return false
	if alloy_bounds_ready and (position!=body.position or size!=body.size):
		cancel_drag()
		stop_repeat()
	position=body.position
	size=body.size
	alloy_thumb_y=slider.position.y-position.y
	alloy_track_y=track.position.y-position.y
	alloy_travel=travel
	up.position=upper.position-position
	up.size=upper.size
	down.position=lower.position-position
	down.size=lower.size
	alloy_bounds_ready=true
	show()
	up.set("bounds_ready",true)
	down.set("bounds_ready",true)
	return true

func maximum() -> float: return maxf(0,range_control.max_value-range_control.page)
func _process(delta: float) -> void:
	if closed or not repeat_clock.active:
		set_process(false)
		return
	advance_repeat(roundi(delta*1000000.0))

func wheel_input(event: InputEvent) -> bool:
	if not event is InputEventMouseButton or event.button_index not in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]: return false
	if event.pressed: change(line_step*3*event.factor*(-1 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1))
	return true
func content_input(event: InputEvent) -> void:
	# Signal precedes Godot's viewport-height-relative native wheel default.
	# Only the visible original bar owns this scroll container in this mode.
	if not closed and input_ready() and is_visible_in_tree() and wheel_input(event): scroll.accept_event()
func observe_arrow_pointer(event: InputEvent,button: BaseButton) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		arrow_mouse_down=event.pressed and not button.disabled
func begin_arrow(direction: int) -> void:
	if closed or not input_ready() or not is_visible_in_tree(): return
	var physical_press:=arrow_mouse_down
	arrow_mouse_down=false
	stop_repeat(); arrow_direction=direction; repeat_clock.begin()
	if physical_press and not ModalLease.acquire_gui_pointer(self,lose_pointer_capture):
		stop_repeat()
		return
	change(direction*line_step); set_process(true)
func begin_page() -> void:
	stop_repeat(); page_held=true; repeat_clock.begin_rail(); set_process(true)
func stop_repeat() -> void:
	var held:=arrow_direction!=0 or page_held
	repeat_clock.stop(); arrow_direction=0; page_direction=0; page_held=false
	arrow_mouse_down=false
	if held and not dragging:ModalLease.release_gui_pointer(self)
func cancel_drag() -> void:
	if not dragging:return
	dragging=false
	ModalLease.release_gui_pointer(self)
	if is_instance_valid(range_control): range_control.value=drag_start_value
func lose_pointer_capture() -> void:
	cancel_drag();stop_repeat()
func has_pointer_capture() -> bool:
	if closed or not input_ready() or not is_visible_in_tree(): return false
	# The authored thumb and track acquire CGuiControlDrag capture. The
	# source arrow buttons have no keyboard focus and use a held press.
	if dragging or page_held: return true
	var arrow:=up if arrow_direction<0 else down
	return arrow_direction!=0 and is_instance_valid(arrow) and not arrow.disabled and arrow.is_pressed()
func advance_repeat(microseconds: int) -> void:
	if not is_visible_in_tree(): stop_repeat(); return
	if arrow_direction!=0:
		var button: BaseButton=up if arrow_direction<0 else down
		if button.disabled or not button.is_pressed(): stop_repeat(); return
		var over: bool=alloy_hit(get_local_mouse_position())==button.get("model_name")
		if repeat_clock.tick(microseconds,over): change(arrow_direction*line_step)
	elif page_held and repeat_clock.tick(microseconds):
		var point:=get_local_mouse_position(); var direction: int=-1 if point.y<thumb_top() else 1
		var over_rail: bool=alloy_hit(point)=="scrollbar_simple"
		if over_rail and (page_direction==0 or page_direction==direction): page_direction=direction; change(direction*visible_units())
func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT: cancel_drag(); stop_repeat()
func changed(_value: float) -> void: refresh()
func refresh() -> void:
	if closed: return
	up.disabled=range_control.value<=range_control.min_value
	down.disabled=range_control.value>=maximum()

func change(amount: float) -> void:
	if input_ready(): range_control.value=clampf(range_control.value+amount,range_control.min_value,maximum())
func visible_units() -> int:
	return visible_units_override if visible_units_override>=0 else roundi(range_control.page)
func thumb_top() -> float:
	return alloy_thumb_y
func _gui_input(event: InputEvent) -> void:
	if not input_ready(): return
	if event is InputEventMouseButton:
		if wheel_input(event): accept_event()
		elif event.button_index==MOUSE_BUTTON_LEFT:
			if event.pressed:
				stop_repeat()
				dragging=alloy_hit(event.position)=="scrollbar_simple:thumb"
				drag_offset=event.position.y-thumb_top()
				if dragging: drag_start_value=range_control.value
				if not dragging: begin_page()
				if not ModalLease.acquire_gui_pointer(self,lose_pointer_capture):lose_pointer_capture()
			else:
				dragging=false
				ModalLease.release_gui_pointer(self)
				stop_repeat()
			accept_event()
	elif event is InputEventMouseMotion and dragging:
		if not event.button_mask&MOUSE_BUTTON_MASK_LEFT: cancel_drag(); stop_repeat(); return
		if alloy_travel>0: range_control.value=clampf((event.position.y-drag_offset-alloy_track_y)/alloy_travel,0,1)*maximum()
		accept_event()
func snapshot() -> Dictionary:
	return {"bounds_ready":alloy_bounds_ready,"dragging":dragging,"repeating":repeat_clock.active,
		"line_step":line_step,"value":range_control.value if is_instance_valid(range_control) else 0,"native_only":true}

func close() -> void:
	if closed: return
	closed=true; cancel_drag(); stop_repeat()
	alloy_bounds_ready=false; alloy_pick=Callable()
	set_process(false)
	if is_instance_valid(range_control):
		if range_control.value_changed.is_connected(changed): range_control.value_changed.disconnect(changed)
		if range_control.changed.is_connected(refresh): range_control.changed.disconnect(refresh)
	if is_instance_valid(scroll) and scroll.gui_input.is_connected(content_input): scroll.gui_input.disconnect(content_input)

func _exit_tree() -> void: close()
