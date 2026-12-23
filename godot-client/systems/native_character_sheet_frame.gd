extends Node
# The CX header owns the view. This node supplies captions and window input.
const DialogFonts=preload("res://systems/native_data/popup_caption_state.gd")
var panel
var alloy_header
var alloy_view: int:
	get: return alloy_header.view if alloy_header!=null else -1
var detail_font: String
var text_owner
var definition: Dictionary={}
var stage: Control
var layout_ready:=false
var closed:=false
var failure:=""
var footer: BaseButton
var window_height:=468.0
var hud_height := -1.0
var hud_height_baseline := 468.0
var resizing:=false
var resize_start:=Vector2.ZERO
func configure(desktop,large_dialog_font: bool) -> void:
	alloy_header=preload("res://tools/alloy/cx_character_header.gd").new(desktop)
	panel=desktop.sheet
	panel.native_skin=self
	text_owner=desktop.owner_ui.text
	set_large_dialog_font(large_dialog_font)
	panel.visibility_changed.connect(func():if not panel.visible: stop_resize())
func set_large_dialog_font(large: bool) -> void:
	var choice:=DialogFonts.font_name(large)
	if closed or detail_font==choice: return
	detail_font=choice
	alloy_header.dialog_font_changed()

func display_ready() -> bool:
	if closed or not failure.is_empty() or not layout_ready or panel.state.is_empty(): return false
	return alloy_header.current_record(panel.view_id)

func activate() -> void:
	layout_ready=true
	panel.custom_minimum_size=definition.size; panel.size=definition.size
	window_height=definition.size.y
	stage=panel.alloy_inputs
	alloy_header.attach(self)
	stage.clip_contents=true
	for index in 3:
		panel.tabs[index].tooltip_text=text_owner.raw({"strRef":[0x2940,0x147,0x146][index]})
	footer.gui_input.connect(footer_input)
	panel.custom_minimum_size.y=definition.page_origin.y+definition.footer.rect.size.y
	if not panel.settings_path.is_empty():
		var config:=ConfigFile.new()
		if config.load(panel.settings_path)==OK and config.has_section_key("sizes",panel.layout_key):
			var stored: Variant=config.get_value("sizes",panel.layout_key,null)
			if stored is Vector2 and stored.is_finite(): window_height=stored.y
	if hud_height >= 0.0:
		hud_height_baseline = window_height
		set_height(hud_height)
	else: set_height(window_height)
	if not panel.state.is_empty(): panel.render()
func record_caption() -> String:
	var record_title: String=text_owner.raw({"strRef":0xf182})
	if record_title.is_empty(): record_title="Character Record"
	return record_title+", "+str(panel.state.model.get("name","—"))
func render() -> void:
	if closed or not layout_ready: return
	panel.set_caption(record_caption())
	if panel.page!=0: alloy_header.publish_rows(self)

func class_caption(model: Dictionary) -> String:
	var race: String=str(model.get("race",""))
	var alignment: String=str(model.get("alignment",""))
	var lines:=PackedStringArray()
	if not race.is_empty() or not alignment.is_empty():
		lines.append(", ".join([race,alignment]) if not race.is_empty() and not alignment.is_empty() else race+alignment)
	for item in model.get("classes",[]): lines.append(str(item))
	if not model.get("classes",[]).is_empty(): lines.append("")
	return "\n".join(lines)

func vital_captions(model: Dictionary) -> Array:
	return [["armorclass",panel.value(model.get("armorClass"))],["hitpoints",panel.value(model.get("currentHP"))+"/"+panel.value(model.get("maximumHP"))],["lac",text_owner.raw({"strRef":0x141})],["lhp",text_owner.raw({"strRef":0x140})],["experience",str(model.get("labels",{}).get("experience","Experience"))+": "+panel.value(model.get("experience"))],["nextlevel",str(model.get("labels",{}).get("nextLevel","Next level"))+": "+panel.value(model.get("nextExperience"))]]

func footer_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed:
			resizing=true; resize_start=Vector2(local_pointer(event.global_position).y,window_height); panel.move_to_front()
		else: stop_resize()
		footer.accept_event()
func local_pointer(point: Vector2) -> Vector2:
	return panel.get_global_transform_with_canvas().affine_inverse()*point
func _input(event: InputEvent) -> void:
	if closed: return
	if event is InputEventMouse and alloy_header!=null and alloy_header.rows!=null:
		alloy_header.rows.pointer = event.position
	if not resizing: return
	if event is InputEventMouseMotion:
		if not event.button_mask&MOUSE_BUTTON_MASK_LEFT: stop_resize(); return
		set_height(resize_start.y+local_pointer(event.position).y-resize_start.x); get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed:
		# Let the captured Button receive its release and retire its pressed state.
		stop_resize()
func default_hud_height() -> float:
	return float(definition.size.y) if layout_ready else 468.0

func set_hud_character_height(value: float) -> void:
	resizing = false
	if value < 0.0:
		if hud_height < 0.0: return
		hud_height = -1.0
		set_height(hud_height_baseline)
	else:
		if hud_height < 0.0: hud_height_baseline = window_height
		hud_height = value
		set_height(hud_height)

func reflow_hud_character_height() -> void:
	if hud_height >= 0.0: set_height(hud_height)

func set_height(value: float) -> void:
	if closed or not layout_ready or not is_finite(value): return
	var minimum: float=definition.page_origin.y+definition.footer.rect.size.y
	var unit_scale:=maxf(0.001,panel.get_global_transform_with_canvas().get_scale().y)
	var maximum:=maxf(minimum,(panel.get_viewport_rect().size.y-panel.global_position.y)/unit_scale)
	window_height=clampf(roundf(value),minimum,maximum); panel.size=Vector2(definition.size.x,window_height); stage.size=panel.size
	panel._clamp()
func stop_resize() -> void:
	if not resizing: return
	resizing=false
	if hud_height >= 0.0:
		hud_height = window_height
		return
	if is_instance_valid(panel) and not panel.settings_path.is_empty():
		var config:=ConfigFile.new(); config.load(panel.settings_path); config.set_value("sizes",panel.layout_key,Vector2(definition.size.x,window_height)); config.save(panel.settings_path)
func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT: stop_resize()
	if what in [NOTIFICATION_WM_MOUSE_EXIT,NOTIFICATION_WM_WINDOW_FOCUS_OUT] and alloy_header!=null and alloy_header.rows!=null:
		alloy_header.rows.pointer = Vector2.INF
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"requested":is_instance_valid(panel) and panel.wanted,"failure":failure,
		"view":alloy_view,"native_only":true,"size":[panel.size.x,panel.size.y] if is_instance_valid(panel) else [],
		"resizing":resizing,"full_character_sheet_parity":false}

func selection_snapshot() -> Dictionary:
	if closed or not is_instance_valid(panel) or not panel.wanted or not display_ready(): return {}
	return {"view":alloy_view,"page":panel.page,"selected":panel.selected.get(str(panel.page),-1)}

func close() -> void:
	if closed: return
	stop_resize(); closed=true
	if alloy_header!=null: alloy_header.close()
	if is_instance_valid(panel): panel.native_skin=null
	panel=null; text_owner=null
func _exit_tree() -> void: close()
