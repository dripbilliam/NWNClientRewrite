extends Control
const RangePlan=preload("res://systems/native_data/gui_scroll_range.gd")
var range_control: Range
var horizontal:=false
var length:=0.0
var pixels:=0.0
var dragging:=false
var grab:=0.0
var closed:=false
var alloy_pick: Callable
var thumb_time:=0.0
func configure_alloy(source: Range,is_horizontal: bool,pick: Callable) -> void:
	range_control=source; horizontal=is_horizontal; alloy_pick=pick
	mouse_filter=Control.MOUSE_FILTER_STOP; focus_mode=Control.FOCUS_NONE
	range_control.changed.connect(refresh)
	visibility_changed.connect(func():if not is_visible_in_tree(): dragging=false)
func arrange_alloy(rect: Rect2) -> void:
	position=rect.position; size=rect.size
	length=size.x if horizontal else size.y
	refresh()
func alloy_pose() -> Array:
	if not visible: return [0.0,0.0,-1]
	return [(maxf(3.01,length)-3.0)/30.0,thumb_time,roundi(maxf(0,length-pixels)*clampf(range_control.value/maximum(),0,1)) if maximum()>0 else 0]
func _has_point(at: Vector2) -> bool:
	if not Rect2(Vector2.ZERO,size).has_point(at): return false
	return alloy_pick.is_valid() and alloy_pick.call(get_global_transform_with_canvas()*at)==("horizontalindicator" if horizontal else "verticalindicator")
func maximum() -> float: return maxf(0,range_control.max_value-range_control.page)
func refresh() -> void:
	if closed or not is_instance_valid(range_control) or length<=0: return
	visible=maximum()>0
	if not visible: dragging=false; return
	var plan:=RangePlan.thumb(ceili(maximum())+1,roundi(range_control.page),length); pixels=float(plan.pixels)
	thumb_time=float(plan.time)
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		var coordinate: float=event.position.x if horizontal else event.position.y
		if event.pressed:
			var start:=roundf(maxf(0,length-pixels)*range_control.value/maximum()) if maximum()>0 else 0.0
			dragging=true; grab=coordinate-start if coordinate>=start and coordinate<=start+pixels else pixels/2; move_thumb(coordinate)
		else: dragging=false
		accept_event()
	elif event is InputEventMouseMotion and dragging: move_thumb(event.position.x if horizontal else event.position.y); accept_event()
func move_thumb(coordinate: float) -> void:
	var travel:=maxf(0,length-pixels)
	if travel>0: range_control.value=roundf(clampf((coordinate-grab)/travel,0,1)*maximum())
func close() -> void:
	if closed: return
	closed=true; dragging=false
	if is_instance_valid(range_control):
		if range_control.changed.is_connected(refresh): range_control.changed.disconnect(refresh)
	alloy_pick=Callable()
