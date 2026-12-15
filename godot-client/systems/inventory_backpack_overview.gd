extends PanelContainer

signal backpack_scrolled
const Repository=preload("res://systems/inventory_repository.gd")
const LootPlacement=preload("res://systems/native_data/client_options_layout.gd").LootPlacement
const MenuStyle = preload("res://systems/native_client_menu_style.gd")
const GRID_COLUMNS:=3
const DEFAULT_CELL:=30
const SCROLL_CELL := 33
const MAX_SCROLL_CELL := 56
const RESIZE_GRIP_HEIGHT := 14.0
const PAGE_GUTTER := 24
const PAGE_NUMERALS := ["I", "II", "III", "IV", "V", "VI"]
const PAGE_ACCENT := Color("c3a16b")
var inventory
var body: BoxContainer
var resize_grip: Control
var requested_grid_size := Vector2.ZERO
var resize_start_size := Vector2.ZERO
var resize_previous_size := Vector2.ZERO
var resize_start_pointer := Vector2.ZERO
var resize_inverse := Transform2D.IDENTITY
var resizing := false
var column: VBoxContainer
var equipment_row: BoxContainer
var heading: Label
var header: HBoxContainer
var title_frame: PanelContainer
var close_button: Button
var footer: HBoxContainer
var page_labels: Array[Label] = []
var page_match_counts: Array[String] = ["", "", "", "", "", ""]
var combined_panel: StyleBoxFlat
var scroll_panel: StyleBoxFlat
var scroll_title: StyleBoxFlat
var page_grid: GridContainer
var page_grid_index := 0
var scroller: ScrollContainer
var scroll_frame: Control
var scroll_content: MarginContainer
var scroll_icon_clip: Control
var page_markers: Control
var cell_art_requested := false
var cell_art: Texture2D:
	set(value):
		cell_art = value
		_apply_cell_art()
var scroll_position := 0
var visible_backpack_pages := 1
var continuous_layout := false
var scroll_geometry_queued := false
var restore_scroll := false
var equipment_auto_collapsed := false
var equipment_host: CenterContainer
var inline_loot_host: CenterContainer
var equipment_toggle: Button
var examine: Button
var gold: Button
var summary: Label
var repositories: Array[Repository]=[]

func setup(owner) -> void:
	inventory=owner
	combined_panel = MenuStyle.flat(Color(0.045, 0.039, 0.03, 0.97), Color(0.56, 0.45, 0.27), 10)
	scroll_panel = MenuStyle.flat(Color("11110ff7"), Color("6c5940"), 6)
	scroll_title = MenuStyle.flat(Color("242019"), Color("4d4030"), 3)
	add_theme_stylebox_override("panel", combined_panel)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 0)
	add_child(frame)
	body=BoxContainer.new()
	body.add_theme_constant_override("separation",8)
	frame.add_child(body)
	resize_grip = Control.new()
	resize_grip.custom_minimum_size = Vector2(18, RESIZE_GRIP_HEIGHT)
	resize_grip.size_flags_horizontal = Control.SIZE_SHRINK_END
	resize_grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	resize_grip.tooltip_text = "Drag to resize the backpack"
	resize_grip.gui_input.connect(_begin_resize)
	resize_grip.draw.connect(_draw_resize_grip)
	resize_grip.hide()
	frame.add_child(resize_grip)
	_load_grid_size()
	set_process_input(false)
	column=VBoxContainer.new()
	column.add_theme_constant_override("separation",6)
	body.add_child(column)
	title_frame = PanelContainer.new()
	title_frame.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	column.add_child(title_frame)
	header=HBoxContainer.new()
	title_frame.add_child(header)
	heading=Label.new()
	heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	heading.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	heading.mouse_filter=Control.MOUSE_FILTER_STOP
	header.add_child(heading)
	heading.gui_input.connect(inventory._title_input)
	equipment_toggle=Button.new()
	equipment_toggle.toggle_mode=true
	equipment_toggle.button_pressed=true
	equipment_toggle.focus_mode=Control.FOCUS_NONE
	header.add_child(equipment_toggle)
	close_button = Button.new()
	close_button.text = "×"
	close_button.tooltip_text = "Close backpack"
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.pressed.connect(inventory.close_inventory)
	header.add_child(close_button)
	equipment_row=BoxContainer.new()
	column.add_child(equipment_row)
	equipment_host=CenterContainer.new()
	equipment_host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	equipment_row.add_child(equipment_host)
	inline_loot_host=CenterContainer.new()
	inline_loot_host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	inline_loot_host.hide()
	equipment_row.add_child(inline_loot_host)
	equipment_toggle.toggled.connect(func(expanded: bool):
		equipment_host.visible=expanded
		# Keep page cells and the cursor footprint in sync when the window resizes.
		inventory.render())
	page_grid=GridContainer.new()
	page_grid.columns=GRID_COLUMNS
	page_grid.add_theme_constant_override("h_separation",10)
	page_grid.add_theme_constant_override("v_separation",6)
	column.add_child(page_grid)
	page_grid_index=page_grid.get_index()
	for page in 6:
		var section:=VBoxContainer.new()
		section.add_theme_constant_override("separation",2)
		page_grid.add_child(section)
		var label:=Label.new()
		label.text="Page %d"%(page+1)
		page_labels.append(label)
		section.add_child(label)
		var repo:=Repository.new()
		repo.inventory=inventory
		repo.page_index=page
		repo.bottom_origin=true
		repo.clip_contents=true
		repo.cell_size=DEFAULT_CELL
		repo.custom_minimum_size=Vector2(repo.columns,repo.rows)*DEFAULT_CELL
		section.add_child(repo)
		repositories.append(repo)
	footer=HBoxContainer.new()
	column.add_child(footer)
	summary=Label.new()
	summary.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	footer.add_child(summary)
	examine=Button.new()
	examine.text="Examine"
	examine.toggle_mode=true
	examine.focus_mode=Control.FOCUS_NONE
	examine.toggled.connect(func(enabled: bool):inventory.examine_mode=enabled)
	footer.add_child(examine)
	gold=Button.new()
	gold.text="Transfer Gold"
	gold.focus_mode=Control.FOCUS_NONE
	gold.pressed.connect(func():
		if is_instance_valid(inventory.gold_owner): inventory.gold_owner.open())
	footer.add_child(gold)
	set_process(false)

func _create_scroller() -> void:
	scroll_frame = Control.new()
	scroll_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll_frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(scroll_frame)
	column.move_child(scroll_frame, page_grid_index)
	scroller = ScrollContainer.new()
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroller.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	scroller.focus_mode = Control.FOCUS_NONE
	scroll_frame.add_child(scroller)
	scroller.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroller.get_v_scroll_bar().custom_minimum_size.x = 18
	scroll_content = MarginContainer.new()
	scroll_content.add_theme_constant_override("margin_left", PAGE_GUTTER)
	scroll_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroller.add_child(scroll_content)
	scroll_icon_clip = Control.new()
	scroll_icon_clip.position.x = PAGE_GUTTER
	scroll_icon_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll_icon_clip.clip_contents = true
	scroll_frame.add_child(scroll_icon_clip)
	page_markers = Control.new()
	page_markers.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page_markers.clip_contents = true
	scroll_frame.add_child(page_markers)
	page_markers.draw.connect(_draw_page_markers)
	scroll_frame.resized.connect(_queue_scroll_geometry)
	scroller.get_v_scroll_bar().value_changed.connect(_scroll_value_changed)
	scroller.get_v_scroll_bar().changed.connect(_queue_scroll_geometry)

func set_continuous_layout(enabled: bool) -> void:
	if continuous_layout == enabled: return
	continuous_layout = enabled
	resize_grip.visible = enabled
	if not enabled: _stop_resize()
	add_theme_stylebox_override("panel", scroll_panel if enabled else combined_panel)
	title_frame.add_theme_stylebox_override("panel", scroll_title if enabled else StyleBoxEmpty.new())
	header.add_theme_constant_override("separation", 5 if enabled else get_theme_constant("separation", "HBoxContainer"))
	page_grid.add_theme_constant_override("v_separation", 0 if enabled else 6)
	for label in page_labels: label.visible = not enabled
	_apply_cell_art()
	if enabled:
		if not is_instance_valid(scroller): _create_scroller()
		scroll_frame.show()
		page_grid.columns = 1
		page_grid.reparent(scroll_content, false)
		restore_scroll = true
		_queue_scroll_geometry()
	else:
		set_process(false)
		restore_scroll = false
		scroll_frame.hide()
		page_grid.columns = GRID_COLUMNS
		page_grid.reparent(column, false)
		column.move_child(page_grid, page_grid_index)
		equipment_host.visible = equipment_toggle.button_pressed

func _scroll_value_changed(value: float) -> void:
	if not continuous_layout: return
	if not restore_scroll: scroll_position = roundi(value)
	_queue_scroll_geometry()

func _queue_scroll_geometry() -> void:
	if not continuous_layout or scroll_geometry_queued: return
	scroll_geometry_queued = true
	_sync_scroll_geometry.call_deferred()

func _sync_scroll_geometry() -> void:
	if not continuous_layout:
		scroll_geometry_queued = false
		return
	var bar := scroller.get_v_scroll_bar()
	if restore_scroll and bar.max_value > bar.page:
		scroller.scroll_vertical = scroll_position
		scroll_position = scroller.scroll_vertical
		restore_scroll = false
	scroll_icon_clip.size = Vector2(maxf(0.0, bar.position.x - scroll_icon_clip.position.x), scroller.size.y)
	page_markers.size = Vector2(bar.position.x, scroller.size.y)
	page_markers.queue_redraw()
	var aperture := scroll_icon_clip.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, scroll_icon_clip.size)
	var mask := 0
	for index in repositories.size():
		var repo := repositories[index]
		var bounds := repo.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, repo.size)
		if aperture.intersects(bounds): mask |= 1 << index
	if mask != 0: visible_backpack_pages = mask
	scroll_geometry_queued = false
	backpack_scrolled.emit()

func set_page_caption(page: int, matches: String) -> void:
	page_labels[page].text = "Page %d" % (page + 1) + (" (%s)" % matches if not matches.is_empty() else "")
	if page_match_counts[page] == matches: return
	page_match_counts[page] = matches
	if continuous_layout: page_markers.queue_redraw()

func _draw_page_markers() -> void:
	var page_font := heading.get_theme_font("font")
	var font_size := maxi(10, heading.get_theme_font_size("font_size") - 2)
	var overlay := page_markers.get_global_transform_with_canvas().affine_inverse()
	page_markers.draw_rect(Rect2(0, 0, PAGE_GUTTER, page_markers.size.y), Color("171511"))
	for index in repositories.size():
		if (visible_backpack_pages & (1 << index)) == 0: continue
		var top := (overlay * (repositories[index].get_global_transform_with_canvas() * Vector2.ZERO)).y
		if index > 0 and top > 0.5:
			page_markers.draw_line(Vector2(0, top), Vector2(page_markers.size.x, top), PAGE_ACCENT)
		var baseline := maxf(0.0, top) + page_font.get_ascent(font_size) + 2
		page_markers.draw_string(page_font, Vector2(3, baseline), PAGE_NUMERALS[index],
			HORIZONTAL_ALIGNMENT_CENTER, PAGE_GUTTER - 6, font_size, PAGE_ACCENT)
		if not page_match_counts[index].is_empty():
			page_markers.draw_string(page_font, Vector2(3, baseline + font_size + 2), page_match_counts[index],
				HORIZONTAL_ALIGNMENT_CENTER, PAGE_GUTTER - 6, font_size, Color("ece0c6"))

func _apply_cell_art() -> void:
	for repo in repositories:
		repo.cell_art = cell_art if continuous_layout else null
	if is_instance_valid(inventory) and is_instance_valid(inventory.loot_window):
		inventory.loot_window.repository.cell_art = cell_art if continuous_layout else null

func first_visible_backpack_page() -> int:
	for index in repositories.size():
		if visible_backpack_pages & (1 << index): return index
	return 0

func reveal_backpack_page(page: int, target: Control = null) -> void:
	if not continuous_layout or page < 0 or page >= repositories.size(): return
	restore_scroll = false
	if is_instance_valid(target): scroller.ensure_control_visible(target)
	else: scroller.scroll_vertical = roundi((page_grid.get_child(page) as Control).position.y)

func _draw_resize_grip() -> void:
	var corner := resize_grip.size - Vector2(1, 1)
	for length in [4.0, 8.0, 12.0]:
		resize_grip.draw_line(corner - Vector2(length, 0), corner - Vector2(0, length), PAGE_ACCENT)

func _begin_resize(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if not inventory.active_item_drag().is_empty(): return
	resize_inverse = inventory.get_global_transform_with_canvas().affine_inverse()
	resize_start_pointer = resize_inverse * (resize_grip.get_global_transform_with_canvas() * event.position)
	resize_start_size = scroll_frame.size
	resize_previous_size = requested_grid_size
	resizing = true
	inventory.move_to_front()
	set_process_input(true)
	resize_grip.accept_event()

func _input(event: InputEvent) -> void:
	if not resizing: return
	if event is InputEventMouseMotion:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_stop_resize()
			return
		var next_size: Vector2 = (resize_start_size + resize_inverse * event.position - resize_start_pointer).round()
		if next_size.is_finite():
			next_size = _bounded_grid_size(next_size)
			if not next_size.is_equal_approx(requested_grid_size):
				requested_grid_size = next_size
				inventory._refit_continuous_overview()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_stop_resize()
		get_viewport().set_input_as_handled()

func _bounded_grid_size(value: Vector2) -> Vector2:
	var grid_chrome := PAGE_GUTTER + maxf(18.0, scroller.get_v_scroll_bar().get_combined_minimum_size().x) if is_instance_valid(scroller) else PAGE_GUTTER + 18.0
	return value.clamp(Vector2(120.0 + grid_chrome, 12.0),
		Vector2(10.0 * MAX_SCROLL_CELL + grid_chrome, 6.0 * repositories.size() * MAX_SCROLL_CELL))

func _load_grid_size() -> void:
	if inventory.settings_path.is_empty(): return
	var config := ConfigFile.new()
	if config.load(inventory.settings_path) != OK: return
	var saved: Variant = config.get_value("sizes", inventory.layout_key + "-scrolling-backpack", Vector2.ZERO)
	if saved is Vector2 and saved.is_finite() and saved.x > 0.0 and saved.y > 0.0:
		requested_grid_size = saved

func _stop_resize() -> void:
	if not resizing: return
	resizing = false
	set_process_input(false)
	if requested_grid_size == resize_previous_size or inventory.settings_path.is_empty(): return
	var config := ConfigFile.new()
	if config.load(inventory.settings_path) not in [OK, ERR_FILE_NOT_FOUND]: return
	config.set_value("sizes", inventory.layout_key + "-scrolling-backpack", requested_grid_size)
	config.save(inventory.settings_path)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
		_stop_resize()
	if what == NOTIFICATION_DRAG_BEGIN and continuous_layout:
		set_process(not inventory.active_item_drag().is_empty())
	elif what == NOTIFICATION_DRAG_END:
		set_process(false)

func _process(delta: float) -> void:
	if not continuous_layout or not is_visible_in_tree() or inventory.active_item_drag().is_empty():
		set_process(false)
		return
	var point := scroller.get_local_mouse_position()
	if not Rect2(Vector2.ZERO, scroller.size).has_point(point): return
	var edge := minf(24.0, scroller.size.y / 3.0)
	if edge <= 0.0: return
	if point.y < edge: scroller.scroll_vertical -= maxi(1, roundi((edge - point.y) / edge * 360.0 * delta))
	elif point.y > scroller.size.y - edge: scroller.scroll_vertical += maxi(1, roundi((point.y - (scroller.size.y - edge)) / edge * 360.0 * delta))

func scroll_held_item(event: InputEventMouseButton) -> bool:
	if not continuous_layout or not event.pressed or event.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]: return false
	var aperture := scroller.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, scroller.size)
	if not aperture.has_point(event.position) or inventory.active_item_drag().is_empty(): return false
	var step := repositories[0].cell_size * maxf(event.factor, 1.0)
	scroller.scroll_vertical += roundi(step) if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -roundi(step)
	return true

func fit_grids(equipment_size: Vector2, loot, placement: int) -> void:
	var ui_scale: Vector2=inventory.get_global_transform_with_canvas().get_scale().abs().max(Vector2(0.01,0.01))
	var room: Vector2=inventory.get_viewport_rect().size/ui_scale
	if continuous_layout:
		_fit_scroller(room, equipment_size, loot)
		return
	equipment_auto_collapsed = false
	equipment_host.visible = equipment_toggle.button_pressed
	equipment_row.show()
	var docked: bool=placement==LootPlacement.DOCKED and is_instance_valid(loot) and loot.visible
	var inline: bool=placement==LootPlacement.INLINE
	inline_loot_host.visible=inline
	body.vertical=docked and room.x<900.0
	equipment_row.vertical=inline and equipment_host.visible and room.x<equipment_size.x+245.0
	var width_cells:=37.0 if docked and not body.vertical else 30.0
	var height_cells:=12.0
	var available_height:=room.y-130.0-(equipment_size.y if equipment_host.visible else 0.0)
	if docked and body.vertical or inline and (equipment_row.vertical or not equipment_host.visible):
		height_cells+=5.0
		available_height-=74.0
	elif inline:
		available_height-=maxf(0.0,74.0+5.0*DEFAULT_CELL-equipment_size.y)
	var cell:=clampi(floori(minf((room.x-(80.0 if width_cells>30.0 else 48.0))/width_cells,available_height/height_cells)),14,DEFAULT_CELL)
	if is_instance_valid(loot) and loot.repository.cell_size!=cell: loot.set_cell_size(cell)
	_set_backpack_cell_size(cell)

func _fit_scroller(room: Vector2, equipment_size: Vector2, loot) -> void:
	inline_loot_host.hide()
	equipment_row.vertical = false
	var loot_visible: bool = is_instance_valid(loot) and loot.visible
	var docked: bool = loot_visible and loot.get_parent() == body
	var margins: Vector2 = inventory.get_theme_stylebox("panel").get_minimum_size() + get_theme_stylebox("panel").get_minimum_size()
	var rail_width := scroller.get_v_scroll_bar().get_combined_minimum_size().x
	var grid_chrome := PAGE_GUTTER + rail_width
	var loot_chrome := 0.0
	if docked:
		loot_chrome = loot.get_theme_stylebox("panel").get_minimum_size().x + body.get_theme_constant("separation")
	var content_width := room.x - margins.x
	body.vertical = docked and content_width < 17.0 * SCROLL_CELL + grid_chrome + loot_chrome
	var companion_columns := 7.0 if docked and not body.vertical else 0.0
	if companion_columns > 0.0: content_width -= loot_chrome
	var size_limit := SCROLL_CELL if requested_grid_size == Vector2.ZERO else clampi(floori((requested_grid_size.x - grid_chrome) / 10.0), 12, MAX_SCROLL_CELL)
	var cell := clampi(floori((content_width - grid_chrome) / (10.0 + companion_columns)), 12, size_limit)
	var column_width := content_width - companion_columns * cell
	var gap := column.get_theme_constant("separation")
	var chrome_height := margins.y + title_frame.get_combined_minimum_size().y + footer.get_combined_minimum_size().y + gap * 2.0 + RESIZE_GRIP_HEIGHT
	if inventory.notice.visible:
		var font: Font = inventory.notice.get_theme_font("font")
		var line_height := font.get_height(inventory.notice.get_theme_font_size("font_size"))
		chrome_height += maxf(inventory.notice.get_combined_minimum_size().y, line_height * 2.0 + inventory.notice.get_theme_constant("line_spacing")) + gap
	var available_height := room.y - chrome_height
	if body.vertical:
		var loot_controls_height: float = loot.minimum_chrome_height() + body.get_theme_constant("separation")
		# Keep room for at least two backpack rows beneath the stacked loot pane.
		cell = clampi(floori((available_height - loot_controls_height) / (loot.repository.rows + 2.0)), 12, cell)
		available_height -= loot_controls_height + loot.repository.rows * cell
	if loot_visible and loot.repository.cell_size != cell: loot.set_cell_size(cell)
	equipment_auto_collapsed = equipment_size.x > column_width or equipment_size.y + gap + 4.0 * cell > available_height
	equipment_host.visible = equipment_toggle.button_pressed and not equipment_auto_collapsed
	equipment_row.visible = equipment_host.visible
	if equipment_host.visible: available_height -= equipment_size.y + gap
	var page_height := float(repositories[0].rows * cell)
	var grid_height := page_height if requested_grid_size == Vector2.ZERO else clampf(requested_grid_size.y, float(cell), page_height * repositories.size())
	scroll_frame.custom_minimum_size = Vector2(10.0 * cell + grid_chrome, clampf(available_height, float(cell), grid_height))
	_set_backpack_cell_size(cell)
	if not cell_art_requested and is_instance_valid(inventory.native_frame) and is_instance_valid(inventory.native_frame.art):
		cell_art_requested = true
		inventory.native_frame.art.bind(self, "gui_inv_bkgnd2", "cell_art")
	_apply_cell_art()
	_queue_scroll_geometry()

func _set_backpack_cell_size(cell: int) -> void:
	var previous_cell := repositories[0].cell_size
	if continuous_layout and previous_cell != cell:
		scroll_position = roundi(float(scroll_position) * cell / previous_cell)
		restore_scroll = true
	for repo in repositories:
		if repo.cell_size!=cell:
			repo.cell_size=cell
			repo.custom_minimum_size=Vector2(repo.columns,repo.rows)*cell
			repo.queue_redraw()

func synchronize() -> void:
	var caption = preload("res://systems/server_text.gd")
	caption.set_caption(heading, caption.caption_source(inventory.heading))
	var equipment_action := "Hide Equipment" if equipment_host.visible else "Show Equipment"
	equipment_toggle.text = "Equipment" if continuous_layout else equipment_action
	equipment_toggle.disabled = equipment_auto_collapsed
	equipment_toggle.tooltip_text = "More room is needed to show the equipment grid." if equipment_auto_collapsed else equipment_action
	if continuous_layout:
		var close_art := close_button.get_theme_icon("client_close", "Button") if close_button.has_theme_icon("client_close", "Button") else null
		close_button.text = "" if close_art != null else "×"
		close_button.theme_type_variation = &"ClientCloseButton" if close_art != null else &""
		close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		close_button.custom_minimum_size = close_art.get_size() if close_art != null else Vector2.ZERO
	else:
		close_button.text = "×"
		close_button.theme_type_variation = &""
		close_button.size_flags_vertical = Control.SIZE_FILL
		close_button.custom_minimum_size = Vector2.ZERO
	var stats: Dictionary = inventory.state.summary
	if continuous_layout:
		var weight := str(int(stats.weight)) if stats.weight != null else "-"
		var capacity := str(int(stats.capacity)) if stats.capacity != null else "-"
		var gold_text := str(int(stats.gold)) if stats.gold != null else "-"
		summary.text = "%s/%s lbs.  GP: %s" % [weight, capacity, gold_text]
	else:
		summary.text=inventory.footer.text
	examine.set_pressed_no_signal(inventory.examine_mode)
	var gold_amount: Variant=inventory.state.summary.gold
	gold.disabled=not is_instance_valid(inventory.gold_owner) or not inventory.gold_owner.layout_ready or gold_amount==null or int(gold_amount)<=0
