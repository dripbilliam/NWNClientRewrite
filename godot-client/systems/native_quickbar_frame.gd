extends Node
# Original model geometry over existing typed quickbar actions and private drops.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/quickbar_layout.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const ItemPanelHost=preload("res://systems/native_item_icon_panel_host.gd")
const SLOTS_PER_BANK := 12
const BANK_INSET := 6.0
const BANK_GAP := 6.0
const VIEWPORT_INSET := 8.0
const GRIP_SIZE := Vector2(26, 18)
const DEFAULT_BANK_POSITION := Vector2(0.5, 1.0)
const UNSET_BANK_POSITION := Vector2(-1.0, -1.0)

class BankSurface extends RefCounted:
	var root: Control
	var backdrop: Panel
	var cells: Control
	var grip: Panel
	var icon_host: Control
	var content_offset := Vector2.ZERO
	var minimum := Vector2.ZERO
	var travel := Vector2.ZERO

var panel
var frame
var text_owner
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var definition: Dictionary={}
var stage: Control
var stock_background: TextureRect
var endcaps: TextureRect
var bank_surfaces: Dictionary = {}
var dragging_bank := -1
var drag_offset := Vector2.ZERO
var drag_start := Vector2.ZERO
var drag_pointer := Vector2.ZERO
var requested:=false
var layout_ready:=false
var closed:=false
var failure:=""
var keys: Dictionary={}
var art_keys: Array=[]
var _slot_geometry_art: Dictionary = {}
var art_prewarm_sealed:=false
var resident_icons: Dictionary={}
var current_icons: Dictionary={}
var retained_item_icons:=false
var item_icon_pool
var item_icon_host: Control:
	get:
		var bank: BankSurface = bank_surfaces.get(panel.shown_page) if is_instance_valid(panel) else null
		return bank.icon_host if bank != null else null
var dialog_fonts
var dialog_options
var dialog_font := Plan.FONT
var pending_dialog_font := Plan.FONT
var alloy_view := -1
var alloy_owner := -1
var alloy_generation := -1
var alloy_page := -1
var alloy_viewport := Vector2i.ZERO
var alloy_font := ""
var alloy_pick: Callable
var alloy_rect: Rect2
func configure(target,catalog,cache_path: String,text,painter,icon_pool=null,font_options=null,font_owner=null) -> void:
	panel=target; panel.native_skin=self; frame=painter; text_owner=text
	panel.rendered.connect(render)
	if panel.alloy_quickbar:
		set_process(false)
		stage = panel.cells
	else:
		retained_item_icons=panel.retained_item_icons; item_icon_pool=icon_pool
		assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
		frame.art.loaded.connect(art_loaded)
		dialog_fonts=font_owner if is_instance_valid(font_owner) else frame.fonts
		dialog_fonts.loaded.connect(font_loaded)
	dialog_options=font_options
	if is_instance_valid(dialog_options):
		dialog_options.settings_changed.connect(apply_dialog_preferences)
		apply_dialog_preferences(dialog_options.values)
func apply_dialog_preferences(values: Dictionary) -> void:
	var requested_font := DialogFont.font_name(bool(values.get(DialogFont.KEY,DialogFont.DEFAULT)))
	if requested_font == pending_dialog_font: return
	pending_dialog_font=requested_font
	if panel.alloy_quickbar:
		dialog_font = requested_font
		return
	dialog_fonts.request(pending_dialog_font)
	if dialog_fonts.fonts.has(pending_dialog_font): font_loaded(pending_dialog_font)
func _process(_delta: float) -> void:
	if closed or requested or panel.alloy_quickbar: return
	requested=true
	set_process(false)
	for name in Plan.RESOURCES:
		var id: int=assets.request(name,2002,"mdl-original")
		if id<0: failure=str(assets.failure); return
		jobs[id]=name
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); return
	models[name]=result.value
	if not jobs.is_empty() or not failure.is_empty(): return
	definition=Plan.parse(models)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	prewarm_frame_art()
func prewarm_frame_art() -> void:
	# The five layout models are prepared before the quickbar has a world. Their
	# original static images, slot poses and font must also exist before admission.
	for name in ["pnl_quick_bar","gui_qbar_ends"]:
		var key: String=frame.art.request_model(name,"")
		if key.is_empty(): failure="Original quickbar image unavailable: "+name; return
		art_keys.append(key)
	for name in ["qb_but66","qb_but67","qb_but67end"]:
		for pose in ["up","hilite","down"]:
			var key: String=frame.art.request_model(name,pose)
			if key.is_empty(): failure="Original quickbar slot pose unavailable: "+name+"/"+pose; return
			art_keys.append(key)
			if pose == "up":
				_slot_geometry_art[key] = name
	dialog_fonts.request(pending_dialog_font)
	art_prewarm_sealed=true
	try_activate()
func prewarm_rows(rows: Array) -> void:
	current_icons.clear()
	for row in rows:
		if retained_item_icons and bool(row.get("itemIcon",false)):continue
		var resource:=str(row.get("icon","")).to_lower()
		if resource in ["","****"]: continue
		current_icons[resource]=true
		if resident_icons.has(resource): continue
		var target:=TextureRect.new(); target.name="QuickbarIconSource"; target.hide(); add_child(target)
		resident_icons[resource]=target
		frame.art.bind(target,resource)
func frame_art_ready() -> bool:
	if not requested or not jobs.is_empty() or definition.is_empty() or not art_prewarm_sealed or not failure.is_empty(): return false
	for key in art_keys:
		if frame.art.failed.has(key): failure="Original quickbar art unavailable: "+key; return false
		if not frame.art.textures.has(key): return false
	if dialog_fonts.failed.has(pending_dialog_font): failure="Original quickbar font unavailable: "+str(dialog_fonts.failed[pending_dialog_font]); return false
	return dialog_fonts.fonts.has(pending_dialog_font)
func row_art_ready() -> bool:
	for resource in current_icons:
		if frame.art.failed.has(resource): failure="Original quickbar icon unavailable: "+resource; return false
		if not frame.art.textures.has(resource): return false
	return true
func admission_ready() -> bool:
	if panel.alloy_quickbar:
		return layout_ready and alloy_pick.is_valid() and alloy_view == panel.quickbar_id and alloy_page == panel.shown_page and failure.is_empty()
	return layout_ready and row_art_ready() and panel.extra_art_ready() and failure.is_empty()
func try_activate() -> void:
	if closed or layout_ready or not frame_art_ready(): return
	activate()
func try_admit() -> void:
	if closed or not admission_ready() or panel.quickbar_id<0: return
	panel.admit_shortcuts(); place()
func font_loaded(name: String) -> void:
	if closed or name != pending_dialog_font: return
	if dialog_font != name:
		dialog_font=name
		for index in keys:
			bind_dialog_font(keys[index],panel.buttons[index].counter)
			layout_key(int(index))
	try_activate(); try_admit()
func image(resource: String) -> TextureRect:
	var target:=TextureRect.new(); stage.add_child(target); target.mouse_filter=Control.MOUSE_FILTER_IGNORE; target.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; target.stretch_mode=TextureRect.STRETCH_SCALE
	var rect: Rect2=definition.models[resource].bounds; target.position=definition.origin+rect.position; target.size=rect.size
	frame.art.bind(target,resource,"texture",true,""); return target

func activate() -> void:
	layout_ready=true; panel.get_child(0).hide(); panel.add_theme_stylebox_override("panel",StyleBoxEmpty.new()); panel.mouse_filter=Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size=Vector2(definition.width,definition.bounds.size.y); panel.size=panel.custom_minimum_size
	stage=Control.new(); panel.add_child(stage); stage.mouse_filter=Control.MOUSE_FILTER_IGNORE
	stock_background=image("pnl_quick_bar"); endcaps=image("gui_qbar_ends")
	var previous: Control=panel.cells; panel.cells=Control.new(); stage.add_child(panel.cells); panel.cells.mouse_filter=Control.MOUSE_FILTER_IGNORE; previous.queue_free()
	# The action owner stages new controls here, then the frame installs them in each bank.
	panel.render(panel.shown_page); place(); try_admit()

func create_bank(index: int) -> BankSurface:
	var bank := BankSurface.new()
	bank.root = Control.new()
	bank.root.name = "QuickbarBank%d" % index
	bank.root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(bank.root)

	if not panel.alloy_quickbar:
		bank.backdrop = Panel.new()
		bank.backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bank.backdrop.add_theme_stylebox_override("panel", box_style(Color(0.055, 0.075, 0.09, 0.95), Color(0.31, 0.40, 0.43, 0.88)))
		bank.root.add_child(bank.backdrop)

	bank.cells = Control.new()
	bank.cells.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bank.root.add_child(bank.cells)

	if retained_item_icons:
		bank.icon_host = ItemPanelHost.new()
		bank.root.add_child(bank.icon_host)
		if bank.icon_host.configure(item_icon_pool):
			bank.icon_host.presented.connect(func(_revision): try_admit())
		else:
			failure = bank.icon_host.failure

	bank.grip = Panel.new()
	bank.grip.name = "QuickbarPositionGrip"
	bank.grip.size = GRIP_SIZE
	bank.grip.tooltip_text = "Move quickbar"
	bank.grip.mouse_filter = Control.MOUSE_FILTER_STOP
	bank.grip.mouse_default_cursor_shape = Control.CURSOR_MOVE
	bank.grip.add_theme_stylebox_override("panel", box_style(Color(0.09, 0.13, 0.16, 0.96), Color(0.32, 0.43, 0.48)))
	bank.grip.draw.connect(draw_grip.bind(bank.grip))
	bank.grip.gui_input.connect(grip_input.bind(index))
	bank.grip.visibility_changed.connect(func():
		if dragging_bank == index and not bank.grip.is_visible_in_tree():
			dragging_bank = -1)
	bank.root.add_child(bank.grip)
	bank_surfaces[index] = bank
	return bank

func box_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	return style

func draw_grip(grip: Panel) -> void:
	for row in 2:
		for column in 3:
			grip.draw_circle(Vector2(7.0 + column * 6.0, 6.0 + row * 6.0), 1.3, Color(0.78, 0.87, 0.91), true, -1.0, true)

func layout_banks() -> void:
	var banks: Array[int] = panel.visible_banks
	var multi := banks.size() > 1
	var stock: Rect2 = definition.bounds
	var spaced := float(panel.quickbar_spacing) > 0.0
	var custom_backdrop := multi or spaced
	var dimensions := stock.size + Vector2.ONE * (BANK_INSET * 2.0) if custom_backdrop else Vector2(definition.width, stock.size.y)
	dimensions.x += float(panel.quickbar_spacing) * (SLOTS_PER_BANK - 1)
	for index in bank_surfaces:
		var existing: BankSurface = bank_surfaces[index]
		existing.root.visible = index in banks
	for index in banks:
		var bank: BankSurface = bank_surfaces.get(index)
		if bank == null:
			bank = create_bank(index)
		bank.root.size = dimensions
		bank.backdrop.visible = custom_backdrop
		bank.backdrop.size = dimensions
		bank.content_offset = Vector2.ONE * BANK_INSET if custom_backdrop else Vector2.ZERO
		if is_instance_valid(bank.icon_host):
			bank.icon_host.resize_panel(dimensions)
	if banks.is_empty():
		return
	stock_background.visible = not custom_backdrop
	endcaps.hide()
	if not multi:
		var bank: BankSurface = bank_surfaces[banks[0]]
		for picture in [stock_background, endcaps]:
			if picture.get_parent() != bank.root:
				picture.reparent(bank.root, false)
		bank.root.move_child(stock_background, 0)
		bank.root.move_child(endcaps, 1)

func place_alloy_bank(rect: Rect2) -> void:
	alloy_rect = rect
	panel.custom_minimum_size = rect.size
	panel.size = rect.size
	if not bank_surfaces.has(alloy_page): create_bank(alloy_page)
	for index in bank_surfaces:
		bank_surfaces[index].root.visible = index == alloy_page
	bank_surfaces[alloy_page].root.size = rect.size
	layout_ready = true
	place()

func alloy_origin() -> Vector2i:
	var bank: BankSurface = bank_surfaces[alloy_page]
	var saved: Vector2 = panel.quickbar_positions.get(alloy_page, UNSET_BANK_POSITION)
	var base: Vector2 = panel.quickbar_position
	if dragging_bank != alloy_page and (saved.x < 0 or saved.y < 0) and (base.x < 0 or base.y < 0):
		return Vector2i(-1, -1)
	return Vector2i(bank.root.get_global_transform_with_canvas().origin.round())

func place() -> void:
	if not layout_ready or closed: return
	var inverse: Transform2D = panel.get_parent().get_global_transform_with_canvas().affine_inverse()
	var viewport: Rect2 = panel.get_viewport_rect()
	var area := Rect2(inverse * viewport.position, inverse * viewport.end - inverse * viewport.position)
	var native_position: Vector2
	if panel.alloy_quickbar:
		native_position = inverse * alloy_rect.position
	else:
		native_position = Vector2(area.position.x + floorf((area.size.x - float(definition.width)) * 0.5), area.end.y + definition.bounds.position.y)
	var banks: Array[int] = panel.visible_banks
	if banks.is_empty() or not bank_surfaces.has(banks[0]):
		panel.position = native_position
		if is_instance_valid(endcaps):
			endcaps.visible = area.size.x > 800
		return

	var multi := banks.size() > 1
	var first: BankSurface = bank_surfaces[banks[0]]
	var body := first.root.size
	var space_above := 0.0 if multi else GRIP_SIZE.y + BANK_GAP
	if panel.quickbar_hover_bind:
		var button: Button = panel.hover_bind_button
		if button.get_parent() != first.root: button.reparent(first.root, false)
		button.size = button.get_combined_minimum_size()
		space_above = maxf(space_above, button.size.y + BANK_GAP)
		button.position = Vector2(BANK_INSET, -space_above)
	var footprint := body + Vector2(GRIP_SIZE.x + BANK_GAP if multi else 0.0, space_above)
	var gap := Vector2(footprint.x + BANK_GAP, 0.0) if panel.quickbar_side_by_side else Vector2(0.0, footprint.y + BANK_GAP)
	var group := footprint + gap * (banks.size() - 1)
	var group_position: Vector2 = panel.quickbar_position
	var legacy_position_set := group_position.x >= 0.0 and group_position.y >= 0.0
	var scale_value: float = panel.quickbar_scale
	var use_native_position := not multi and not legacy_position_set and is_equal_approx(scale_value, 1.0) and float(panel.quickbar_spacing) == 0.0
	var usable := area.grow(-VIEWPORT_INSET)
	var fit := usable.size / group
	var displayed_scale := 1.0 if use_native_position or panel.alloy_quickbar else maxf(0.01, minf(scale_value, minf(fit.x, fit.y)))
	var anchor_offset := Vector2(0.0, space_above) * displayed_scale
	var group_range := (usable.size - group * displayed_scale).max(Vector2.ZERO)
	var normalized := group_position.clamp(Vector2.ZERO, Vector2.ONE) if legacy_position_set else DEFAULT_BANK_POSITION
	panel.position = native_position if use_native_position else usable.position + group_range * normalized + anchor_offset

	for order in banks.size():
		var index := banks[order]
		var bank: BankSurface = bank_surfaces[index]
		bank.root.scale = Vector2.ONE * displayed_scale
		bank.minimum = usable.position + anchor_offset
		bank.travel = (usable.size - footprint * displayed_scale).max(Vector2.ZERO)
		bank.grip.position = Vector2(body.x + BANK_GAP, (body.y - GRIP_SIZE.y) * 0.5) if multi else Vector2(body.x - GRIP_SIZE.x - BANK_INSET, -space_above)
		bank.grip.visible = not panel.quickbar_position_locked
		var saved: Vector2 = panel.quickbar_positions.get(index, UNSET_BANK_POSITION)
		var has_saved := saved.x >= 0.0 and saved.y >= 0.0
		var position: Vector2 = bank.minimum + bank.travel * saved.clamp(Vector2.ZERO, Vector2.ONE) - panel.position if has_saved else gap * order * displayed_scale
		bank.root.position = position
		if dragging_bank == index:
			var cursor: Vector2 = inverse * panel.get_viewport().get_mouse_position()
			move_with_grip(bank, cursor)

	if is_instance_valid(endcaps):
		endcaps.visible = use_native_position and not panel.quickbar_positions.has(banks[0]) and dragging_bank < 0 and area.size.x > 800

func grip_input(event: InputEvent, index: int) -> void:
	var bank: BankSurface = bank_surfaces[index]
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		bank.grip.accept_event()
		var cursor := grip_cursor(bank.grip, event.position)
		if event.pressed:
			dragging_bank = index
			drag_start = panel.position + bank.root.position
			drag_pointer = cursor
			drag_offset = cursor - drag_start
		elif dragging_bank == index:
			move_with_grip(bank, cursor)
			dragging_bank = -1
			if not (panel.position + bank.root.position).is_equal_approx(drag_start):
				var saved: Vector2 = panel.quickbar_positions.get(index, DEFAULT_BANK_POSITION)
				if bank.travel.x > 0.0: saved.x = (panel.position.x + bank.root.position.x - bank.minimum.x) / bank.travel.x
				if bank.travel.y > 0.0: saved.y = (panel.position.y + bank.root.position.y - bank.minimum.y) / bank.travel.y
				panel.commit_hud_bank_position(index, saved.clamp(Vector2.ZERO, Vector2.ONE))
			place()
	elif event is InputEventMouseMotion and dragging_bank == index:
		bank.grip.accept_event()
		move_with_grip(bank, grip_cursor(bank.grip, event.position))

func grip_cursor(grip: Panel, local: Vector2) -> Vector2:
	var inverse: Transform2D = panel.get_parent().get_global_transform().affine_inverse()
	return inverse * (grip.get_global_transform() * local)

func move_with_grip(bank: BankSurface, cursor: Vector2) -> void:
	var position := drag_start if cursor.is_equal_approx(drag_pointer) else (cursor - drag_offset).clamp(bank.minimum, bank.minimum + bank.travel)
	bank.root.position = position - panel.position
	if is_instance_valid(endcaps) and not position.is_equal_approx(drag_start):
		endcaps.hide()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and dragging_bank >= 0:
		dragging_bank = -1
		place()

func blocks_pointer(point: Vector2) -> bool:
	if not layout_ready or closed or not panel.is_visible_in_tree():
		return false
	if panel.alloy_quickbar:
		if control_at_point(panel.hover_bind_button, point): return true
		for bank: BankSurface in bank_surfaces.values():
			if control_at_point(bank.grip, point): return true
		return alloy_pick.is_valid() and alloy_pick.call(point) != -1
	if bank_surfaces.is_empty():
		return control_at_point(panel, point)
	if control_at_point(panel.hover_bind_button, point): return true
	for bank: BankSurface in bank_surfaces.values():
		if control_at_point(bank.root, point) or control_at_point(bank.grip, point):
			return true
	return false

func alloy_control_hit(point: Vector2, view: int, slot: int) -> bool:
	return not closed and layout_ready and view == alloy_view and view == panel.quickbar_id and alloy_page == panel.shown_page and alloy_pick.is_valid() and alloy_pick.call(point) == slot

func control_at_point(control: Control, point: Vector2) -> bool:
	return control.is_visible_in_tree() and Rect2(Vector2.ZERO, control.size).has_point(control.get_global_transform_with_canvas().affine_inverse() * point)

func slot_bank(index: int) -> int:
	return floori(float(index) / float(SLOTS_PER_BANK))

func slot_origin(index: int) -> Vector2:
	var bank: BankSurface = bank_surfaces[slot_bank(index)]
	return definition.origin + bank.content_offset + Vector2(float(panel.quickbar_spacing) * (index % SLOTS_PER_BANK), 0.0)

func icon_host_for(index: int) -> Control:
	var bank: BankSurface = bank_surfaces.get(slot_bank(index))
	return bank.icon_host if bank != null else null

func render() -> void:
	if closed or (not layout_ready and not panel.alloy_quickbar): return
	keys.clear()
	if retained_item_icons:
		panel.hide()
		for bank: BankSurface in bank_surfaces.values():
			if is_instance_valid(bank.icon_host):
				bank.icon_host.clear()
	if not panel.alloy_quickbar: layout_banks()
	var local_bindings = panel.key_bindings
	var have_key_bindings: bool = is_instance_valid(local_bindings) and local_bindings.bindings_ready
	var active_keys: Array = local_bindings.active.hotbar if have_key_bindings else []
	var default_keys: Array = local_bindings.hotbar_defaults() if have_key_bindings else []
	var prefixes := {0: ""}
	for index in panel.buttons:
		var button = panel.buttons[index]
		var slot := int(index)
		var bank_index := slot_bank(slot)
		if not prefixes.has(bank_index):
			prefixes[bank_index] = text_owner.raw({"strRef": Plan.PREFIX_REFS[bank_index]})
		var label: String = prefixes[bank_index] + "F%d" % (slot % SLOTS_PER_BANK + 1)
		var custom: bool = slot < active_keys.size() and active_keys[slot] != default_keys[slot]
		if custom:
			label = local_bindings.caption(active_keys[slot], func(ref): return text_owner.raw({"strRef":ref}))
			button.tooltip_text += "\n" + (label if not label.is_empty() else "Unbound")
		if panel.alloy_quickbar:
			button.shortcut_caption = label
			if is_instance_valid(frame.tooltips): frame.tooltips.register_control(button)
			continue
		var entry: Dictionary = definition.slots[slot % SLOTS_PER_BANK].duplicate()
		var bank: BankSurface = bank_surfaces[bank_index]
		var origin := slot_origin(slot)
		entry.offset += origin
		entry.rect.position += origin
		# Generic slot children retain drag/action ownership, not their old sizes.
		for child in button.get_children(): if child is Label and child!=button.counter and child!=button.caption: child.queue_free()
		frame.button(button,entry,bank.cells,models,false)
		button.caption.hide(); button.image.size=Vector2(32,32); button.secondary_image.size=Vector2(16,16)
		var key:=Label.new(); button.add_child(key); keys[slot]=key; key.mouse_filter=Control.MOUSE_FILTER_IGNORE
		key.add_theme_color_override("font_color", Color.WHITE)
		key.text=label; key.clip_text=custom; key.add_theme_color_override("font_shadow_color",Color.BLACK); key.add_theme_constant_override("shadow_offset_x",1); key.add_theme_constant_override("shadow_offset_y",1)
		button.counter.remove_theme_constant_override("outline_size"); button.counter.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT; button.counter.vertical_alignment=VERTICAL_ALIGNMENT_TOP; button.counter.clip_text=true
		button.counter.add_theme_color_override("font_color",Color.WHITE)
		bind_dialog_font(key,button.counter)
		layout_children(slot)
	if panel.alloy_quickbar: return
	refresh_key_labels()
	place()
func refresh_key_labels() -> void:
	for index in keys:
		keys[index].visible = panel.quickbar_labels_always or not bool(panel.rows[index].get("empty", true))
func bind_dialog_font(key: Label,counter: Label) -> void:
	dialog_fonts.bind(key,dialog_font)
	dialog_fonts.bind(counter,dialog_font)
func bind_item_icon(index: int,key: String,bundle: Dictionary,alpha: float=1.0,secondary: bool=false) -> bool:
	var host := icon_host_for(index)
	if not retained_item_icons or not is_instance_valid(host) or not panel.buttons.has(index):return false
	var button: Button=panel.buttons[index]
	var image: TextureRect=button.secondary_image if secondary else button.image
	var anchor: Vector2=button.position+image.position+image.size*0.5
	return host.bind_slot(str(index)+(":secondary" if secondary else ""),key,bundle,anchor,alpha)
func item_icon_presented(index: int,secondary: bool=false) -> bool:
	var host := icon_host_for(index)
	return is_instance_valid(host) and host.binding_ready(str(index)+(":secondary" if secondary else ""))
func layout_children(index: int) -> void:
	if not panel.buttons.has(index) or not keys.has(index): return
	var button: Button=panel.buttons[index]; var entry: Dictionary=definition.slots[index%SLOTS_PER_BANK]; var local: Vector2=entry.offset+slot_origin(index)-button.position; var hooks: Dictionary=entry.model.hooks
	button.image.position=local+hooks.icon-Vector2(16,16)
	button.secondary_image.position=button.image.position+Vector2(16,16)
	layout_key(index)
	var key: Label=keys[index]
	button.counter.position=local+hooks.count0; button.counter.size=(hooks.count1-hooks.count0).abs()
	if retained_item_icons:
		key.z_index=2;button.counter.z_index=2
		var host := icon_host_for(index)
		if is_instance_valid(host):
			if host.slots.has(str(index)):host.reposition_slot(str(index),button.position+button.image.position+button.image.size*0.5,button.modulate.a)
			if host.slots.has(str(index)+":secondary"):host.reposition_slot(str(index)+":secondary",button.position+button.secondary_image.position+button.secondary_image.size*0.5,button.modulate.a)
func layout_key(index: int) -> void:
	var key: Label=keys[index]
	var entry: Dictionary=definition.slots[index%SLOTS_PER_BANK]
	var anchor: Vector2=entry.offset+slot_origin(index)-panel.buttons[index].position+entry.model.hooks.text
	var height := key.get_theme_font_size("font_size")
	var ascent := key.get_theme_font("font").get_ascent(height)
	key.position=anchor-Vector2(0,ascent)
	key.size=Vector2(60,height)
func art_loaded(key: String,_texture: Texture2D,_bounds: Dictionary) -> void:
	if closed: return
	var already_laid_out := layout_ready
	try_activate()
	var resource: String = _slot_geometry_art.get(key, "")
	# Only a slot model's normal pose can change its authored geometry.
	# Item icons and other windows' artwork have their own texture bindings.
	if already_laid_out and not resource.is_empty():
		for index in keys:
			if definition.slots[int(index) % SLOTS_PER_BANK].resource == resource:
				layout_children(int(index))
	try_admit()
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"admitted":panel.visible,"failure":failure,"requested":requested,"pending":jobs.size(),"frame_art":art_keys.size(),"resident_icons":resident_icons.size(),"current_icons":current_icons.size(),"keys":keys.size(),"native_only":true,"full_quickbar_parity":false}
func close() -> void:
	if closed: return
	alloy_pick = Callable()
	closed=true; keys.clear(); jobs.clear(); models.clear(); art_keys.clear(); current_icons.clear(); resident_icons.clear()
	_slot_geometry_art.clear()
	for bank: BankSurface in bank_surfaces.values():
		if is_instance_valid(bank.icon_host): bank.icon_host.clear()
	if is_instance_valid(frame) and is_instance_valid(frame.art) and frame.art.loaded.is_connected(art_loaded): frame.art.loaded.disconnect(art_loaded)
	if is_instance_valid(dialog_options) and dialog_options.settings_changed.is_connected(apply_dialog_preferences): dialog_options.settings_changed.disconnect(apply_dialog_preferences)
	if is_instance_valid(dialog_fonts) and dialog_fonts.loaded.is_connected(font_loaded): dialog_fonts.loaded.disconnect(font_loaded)
	if is_instance_valid(assets): assets.close()
func _exit_tree() -> void: close()
