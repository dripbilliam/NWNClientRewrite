extends PanelContainer

const Repository=preload("res://systems/inventory_repository.gd")
const LootPlacement=preload("res://systems/native_data/client_options_layout.gd").LootPlacement
const GRID_COLUMNS:=3
const DEFAULT_CELL:=30
var inventory
var body: BoxContainer
var column: VBoxContainer
var equipment_row: BoxContainer
var heading: Label
var header: HBoxContainer
var page_labels: Array[Label] = []
var equipment_host: CenterContainer
var inline_loot_host: CenterContainer
var equipment_toggle: Button
var examine: Button
var gold: Button
var summary: Label
var repositories: Array[Repository]=[]

func setup(owner) -> void:
	inventory=owner
	var panel:=StyleBoxFlat.new()
	panel.bg_color=Color(0.045,0.039,0.03,0.97)
	panel.border_color=Color(0.56,0.45,0.27)
	panel.set_border_width_all(1)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]: panel.set_content_margin(side,10.0)
	add_theme_stylebox_override("panel",panel)
	body=BoxContainer.new()
	body.add_theme_constant_override("separation",8)
	add_child(body)
	column=VBoxContainer.new()
	column.add_theme_constant_override("separation",6)
	body.add_child(column)
	header=HBoxContainer.new()
	column.add_child(header)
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
	var close:=Button.new()
	close.text="×"
	close.tooltip_text="Close backpack"
	close.focus_mode=Control.FOCUS_NONE
	close.pressed.connect(inventory.close_inventory)
	header.add_child(close)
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
	var grid:=GridContainer.new()
	grid.columns=GRID_COLUMNS
	grid.add_theme_constant_override("h_separation",10)
	grid.add_theme_constant_override("v_separation",6)
	column.add_child(grid)
	for page in 6:
		var section:=VBoxContainer.new()
		section.add_theme_constant_override("separation",2)
		grid.add_child(section)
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
	var footer:=HBoxContainer.new()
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

func fit_grids(equipment_size: Vector2, loot, placement: int) -> void:
	var ui_scale: Vector2=inventory.get_global_transform_with_canvas().get_scale().abs().max(Vector2(0.01,0.01))
	var room: Vector2=inventory.get_viewport_rect().size/ui_scale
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
	for repo in repositories:
		if repo.cell_size!=cell:
			repo.cell_size=cell
			repo.custom_minimum_size=Vector2(repo.columns,repo.rows)*cell
			repo.queue_redraw()

func synchronize() -> void:
	heading.text=inventory.heading.text
	equipment_toggle.text="Hide Equipment" if equipment_toggle.button_pressed else "Show Equipment"
	summary.text=inventory.footer.text
	examine.set_pressed_no_signal(inventory.examine_mode)
	var gold_amount: Variant=inventory.state.summary.gold
	gold.disabled=not is_instance_valid(inventory.gold_owner) or not inventory.gold_owner.layout_ready or gold_amount==null or int(gold_amount)<=0
