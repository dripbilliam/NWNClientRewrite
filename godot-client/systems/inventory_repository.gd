extends Control

var inventory
var columns := 10
var rows := 6
var page_index := -1
var channel := "R"
const CELL := 40
const INVALID := 2130706432
var cell_size:=40
var bottom_origin:=false
var native_art:=false
var cell_art: Texture2D:
	set(value):
		if cell_art == value: return
		cell_art = value
		queue_redraw()
var last_drop: Dictionary={}
var drop_outline:=Rect2i()
var drop_outline_valid:=false
var drop_indicator: Control

func _ready() -> void:
	mouse_exited.connect(_clear_drop_outline)
	drop_indicator=Control.new()
	drop_indicator.mouse_filter=Control.MOUSE_FILTER_IGNORE
	drop_indicator.draw.connect(_draw_drop_outline)
	add_child(drop_indicator,false,Node.INTERNAL_MODE_BACK)

func _notification(what: int) -> void:
	if what==NOTIFICATION_DRAG_END or (what==NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
		_clear_drop_outline()

func _draw() -> void:
	if native_art: return
	if cell_art != null:
		var tile_size := cell_art.get_size()
		# Native UI rasters retain their original bottom-left row order.
		draw_set_transform(Vector2(0, rows * cell_size), 0.0, Vector2(cell_size, -cell_size) / tile_size)
		draw_texture_rect(cell_art, Rect2(Vector2.ZERO, Vector2(columns, rows) * tile_size), true)
		draw_set_transform(Vector2.ZERO)
		var grid_size := Vector2(columns, rows) * cell_size
		var edge := grid_size - Vector2(0.5, 0.5)
		draw_line(Vector2(edge.x, 0), edge, Color("49443b"))
		draw_line(Vector2(0, edge.y), edge, Color("49443b"))
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.025, 0.02, 0.9))
	for column in columns + 1: draw_line(Vector2(column * cell_size, 0), Vector2(column * cell_size, rows * cell_size), Color(0.3, 0.29, 0.22))
	for row in rows + 1: draw_line(Vector2(0, row * cell_size), Vector2(columns * cell_size, row * cell_size), Color(0.3, 0.29, 0.22))

func _draw_drop_outline() -> void:
	if not drop_outline.has_area(): return
	var bounds:=Rect2(Vector2(drop_outline.position)*cell_size,Vector2(drop_outline.size)*cell_size).grow(-1.0)
	var color:=Color(0.87,0.72,0.36) if drop_outline_valid else Color(0.85,0.29,0.24)
	drop_indicator.draw_rect(bounds,Color(color,0.23))
	drop_indicator.draw_rect(bounds,color,false,2.0)

func grid_bounds() -> Rect2i:
	return Rect2i(0,0,columns,rows)

func item_position(item: Dictionary) -> Vector2:
	var y:=int(item.y)%rows
	if bottom_origin: y=rows-y-maxi(1,int(item.height))
	return Vector2(int(item.x)*cell_size,y*cell_size)
func item_size(item: Dictionary) -> Vector2: return Vector2(maxi(1,int(item.width))*cell_size-1,maxi(1,int(item.height))*cell_size-1)

func fits_page(item: Dictionary) -> bool:
	var y:=int(item.y)-page_index*rows
	var footprint:=Rect2i(int(item.x),y,maxi(1,int(item.width)),maxi(1,int(item.height)))
	return grid_bounds().encloses(footprint)

func pointer_cell(position: Vector2) -> Vector2i:
	return Vector2i((position/cell_size).floor())

func drag_footprint(position: Vector2,item: Dictionary,grab: Variant=null) -> Rect2i:
	var extent:=Vector2i(maxi(1,int(item.get("width",1))),maxi(1,int(item.get("height",1))))
	var anchor: Vector2i=grab if grab is Vector2i else Vector2i(0,extent.y-1 if bottom_origin else 0)
	return Rect2i(pointer_cell(position)-anchor.clamp(Vector2i.ZERO,extent-Vector2i.ONE),extent)

func footprint_cell(footprint: Rect2i) -> Vector2i:
	var cell:=footprint.position
	if bottom_origin: cell.y=rows-cell.y-footprint.size.y
	return cell

func _set_drop_outline(outline: Rect2i, valid: bool) -> void:
	if drop_outline==outline and drop_outline_valid==valid: return
	drop_outline=outline
	drop_outline_valid=valid
	if is_instance_valid(drop_indicator): drop_indicator.queue_redraw()

func _clear_drop_outline() -> void:
	_set_drop_outline(Rect2i(),false)

func _preview_placement(position: Vector2,item: Dictionary,grab: Variant) -> bool:
	var footprint:=drag_footprint(position,item,grab)
	var grid:=grid_bounds()
	var valid:=grid.encloses(footprint)
	_set_drop_outline(grid.intersection(footprint),valid)
	return valid

func preview_stack_target(item: Dictionary) -> void:
	var position := pointer_cell(item_position(item))
	_set_drop_outline(Rect2i(position, Vector2i(int(item.width), int(item.height))), true)

func _can_drop_data(position: Vector2,data: Variant) -> bool:
	var container_id:=int(inventory.state.get("container",{}).get("ownerId",INVALID))
	if not data is Dictionary or not position.is_finite() or not grid_bounds().has_point(pointer_cell(position)) or (channel=="C" and container_id==INVALID):
		_clear_drop_outline()
		return false
	if data.get("kind")=="native-barter-item":
		if channel=="R" and is_instance_valid(inventory.barter_owner) and inventory.barter_owner.can_remove(data):
			return _preview_placement(position,inventory.barter_owner.own_rows[int(data.itemId)],data.get("grabCell"))
		_clear_drop_outline()
		return false
	if data.get("kind")=="native-inventory-gold":
		_clear_drop_outline()
		return channel=="C" and is_instance_valid(inventory.gold_owner) and inventory.gold_owner.can_target(data,container_id)
	if not inventory.can_drop(data,0):
		_clear_drop_outline()
		return false
	var item: Dictionary=inventory.items[int(data.entryId)]
	if channel=="M" or inventory.state.get("store",{}).get("open",false):
		if not is_instance_valid(inventory.store_panel) or not inventory.store_panel.can_drop_item(item,channel):
			_clear_drop_outline()
			return false
		if channel=="M":
			# Selling addresses the merchant without a destination cell.
			_set_drop_outline(grid_bounds(),true)
			return true
	return _preview_placement(position,item,data.get("grabCell"))

func _drop_data(position: Vector2, data: Variant) -> void:
	last_drop={"local":str(position),"point":str(get_global_transform()*position),"entry":int(data.get("entryId",-1)) if data is Dictionary else -1}
	drop_global(data,get_global_transform()*position)

func drop_global(data: Dictionary, point: Vector2) -> void:
	if not inventory.wanted: return
	var local: Vector2=get_global_transform().affine_inverse()*point
	if not _can_drop_data(local,data): return
	if data.get("kind")=="native-inventory-gold":
		inventory.gold_owner.drop_target(data,int(inventory.state.container.ownerId))
		return
	if channel=="M":
		inventory.store_panel.drop_item(int(data.entryId),channel,Vector2i.ZERO)
		return
	var barter_item: bool=data.get("kind")=="native-barter-item"
	var item: Dictionary=inventory.barter_owner.own_rows[int(data.itemId)] if barter_item else inventory.items[int(data.entryId)]
	var cell:=footprint_cell(drag_footprint(local,item,data.get("grabCell")))
	var page: int=page_index if page_index>=0 else int(inventory.state.container.get("page",0)) if channel=="C" else int(inventory.state.get("page",0))
	cell.y+=page*rows
	if barter_item:
		inventory.barter_owner.remove_to(data,cell.x,cell.y)
	elif inventory.state.get("store",{}).get("open",false):
		inventory.store_panel.drop_item(int(data.entryId),channel,cell)
	else:
		inventory.operation(int(data.entryId),"unequip" if item.channel=="I" else "move",{"destination":"container" if channel=="C" else "backpack","x":cell.x,"y":cell.y})
