extends "res://systems/inventory_slot.gd"

func _ready() -> void:
	mouse_exited.connect(func():
		var grid:=get_parent()
		if is_instance_valid(grid): grid._clear_drop_outline())

func _get_drag_data(point: Vector2) -> Variant:
	if not current() or channel!="B" or disabled or inventory.examine_mode: return null
	var barter=inventory.owner_barter
	var data: Dictionary=barter.payload(int(row.itemId))
	if data.is_empty(): return null
	if is_instance_valid(inventory.item_tooltips): inventory.item_tooltips.cancel()
	var cells:=Vector2i(maxi(1,int(row.width)),maxi(1,int(row.height)))
	var grid_cell_size: int=get_parent().cell_size
	var extent:=Vector2(cells*grid_cell_size)
	var grab:=point.clamp(Vector2.ZERO,extent) if point.is_finite() else extent*0.5
	data.grabCell=Vector2i((grab/grid_cell_size).floor()).clamp(Vector2i.ZERO,cells-Vector2i.ONE)
	var source=barter.owner_ui.inventory
	if source.retained_item_icons:
		var key: String=str(barter.icon_targets.get(int(row.itemId),""))
		set_drag_preview(make_drag_preview(extent,grab,source.icons,key,source.icons.bundles.get(key,{})))
	else:
		set_drag_preview(make_drag_preview(extent,grab))
	return data

func _can_drop_data(point: Vector2,data: Variant) -> bool:
	return current() and get_parent()._can_drop_data(get_transform()*point,data)

func _drop_data(point: Vector2,data: Variant) -> void:
	if current(): get_parent()._drop_data(get_transform()*point,data)
