extends PanelContainer

const ActionButton=preload("res://systems/radial_button.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const ROW_HEIGHT:=32.0
var menu
var anchor:=Vector2.ZERO
var heading: Label
var back_button: Button
var description: Label
var scroll: ScrollContainer
var column: VBoxContainer
var buttons: Dictionary={}
var labels: Dictionary={}
var details: Dictionary={}
var icons: Dictionary={}

func setup(owner) -> void:
	menu=owner
	var surface:=StyleBoxFlat.new()
	surface.bg_color=Color(0.055,0.047,0.038,0.98)
	surface.border_color=Color(0.66,0.54,0.33)
	surface.set_border_width_all(1)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]: surface.set_content_margin(side,8)
	add_theme_stylebox_override("panel",surface)

	var stack:=VBoxContainer.new()
	add_child(stack)
	var header:=HBoxContainer.new()
	stack.add_child(header)
	heading=Label.new()
	heading.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	heading.add_theme_color_override("font_color",Color(1.0,0.9,0.71))
	header.add_child(heading)
	back_button=Button.new()
	back_button.focus_mode=Control.FOCUS_NONE
	back_button.pressed.connect(menu.back)
	header.add_child(back_button)

	description=Label.new()
	description.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(description)
	scroll=ScrollContainer.new()
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	stack.add_child(scroll)
	column=VBoxContainer.new()
	column.add_theme_constant_override("separation",2)
	column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	scroll.add_child(column)

func add_row(slot: int) -> ActionButton:
	var button:=ActionButton.new()
	button.radial=menu
	button.circular=false
	button.custom_minimum_size.y=ROW_HEIGHT
	button.focus_mode=Control.FOCUS_NONE
	button.pressed.connect(menu.choose.bind(slot))
	column.add_child(button)
	buttons[slot]=button
	var row:=HBoxContainer.new()
	row.mouse_filter=Control.MOUSE_FILTER_IGNORE
	button.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left=6
	row.offset_right=-6
	row.add_theme_constant_override("separation",8)
	var icon:=TextureRect.new()
	icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
	icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size=Vector2(23,23)
	row.add_child(icon)
	icons[slot]=icon
	var label:=Label.new()
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE
	label.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	row.add_child(label)
	labels[slot]=label
	var detail:=Label.new()
	detail.mouse_filter=Control.MOUSE_FILTER_IGNORE
	row.add_child(detail)
	details[slot]=detail
	return button

func show_message(text: String) -> void:
	heading.text="Actions"
	back_button.text="Close"
	description.text=text
	description.show()
	scroll.hide()
	reposition(0)
	show()

func show_actions(title: String, depth: int, entries: Array) -> void:
	heading.text=title if not title.is_empty() else "Actions"
	back_button.text="‹ Back" if depth>0 else "Close"
	description.text="No actions available"
	description.visible=entries.is_empty()
	scroll.visible=not entries.is_empty()
	for button in buttons.values(): button.hide()
	for entry in entries:
		var slot:=int(entry.slot)
		var button: ActionButton=buttons[slot] if buttons.has(slot) else add_row(slot)
		var submenu: bool=entry.get("submenu",false)
		button.disabled=entry.get("disabled",false)
		button.tooltip_text=str(entry.label)
		button.payload={}
		if entry.get("canDrag",false) and not button.disabled and not submenu:
			button.payload={"kind":menu.shortcut_kind,"requestId":menu.request_id,"menuId":menu.menu_id,"slot":slot}
			button.tooltip_text+=" · Drag to a shortcut"
		labels[slot].text=str(entry.label)
		details[slot].text="›" if submenu else Numbers.text(entry.get("uses"),"")
		icons[slot].visible=not menu.hide_icons
		column.move_child(button,-1)
		button.modulate.a=0.5 if button.disabled else 1.0
		button.show()
	scroll.scroll_vertical=0
	reposition(entries.size())
	show()

func reposition(row_count: int) -> void:
	var inverse:=get_canvas_transform().affine_inverse()
	var bounds:=inverse*get_viewport_rect()
	var width:=maxf(0,minf(310,bounds.size.x-24))
	scroll.custom_minimum_size=Vector2(width,maxf(0,minf(row_count*(ROW_HEIGHT+2),bounds.size.y-78)))
	description.custom_minimum_size.x=width
	custom_minimum_size.x=width+16
	size=get_combined_minimum_size()
	var margin:=Vector2(4,4)
	position=(inverse*anchor+Vector2(6,6)).clamp(bounds.position+margin,(bounds.end-size-margin).max(bounds.position+margin))

func blocks_pointer(point: Vector2) -> bool:
	return visible and Rect2(Vector2.ZERO,size).has_point(get_global_transform_with_canvas().affine_inverse()*point)
