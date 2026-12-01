extends "res://systems/inventory_repository.gd"

const INVALID_CELL:=Vector2i(-1,-1)
var owner_view
var side:="B"

func _init() -> void:
	columns=3
	rows=10
	cell_size=33
	bottom_origin=true
	native_art=true

func _can_drop_data(point: Vector2,data: Variant) -> bool:
	return _drop_cell(point,data)!=INVALID_CELL

func _drop_data(point: Vector2,data: Variant) -> void:
	var target:=_drop_cell(point,data)
	if target!=INVALID_CELL: owner_view.owner_barter.drop(data,target)

func _drop_cell(point: Vector2,data: Variant) -> Vector2i:
	if side!="B" or not point.is_finite() or not data is Dictionary:
		_clear_drop_outline()
		return INVALID_CELL
	var barter=owner_view.owner_barter
	if data.get("kind")=="native-inventory-gold":
		_clear_drop_outline()
		var target:=footprint_cell(Rect2i(pointer_cell(point),Vector2i.ONE))
		return target if barter.can_drop(data,target) else INVALID_CELL
	var item: Dictionary=barter.drop_item(data)
	if item.is_empty():
		_clear_drop_outline()
		return INVALID_CELL
	var footprint:=drag_footprint(point,item,data.get("grabCell"))
	var bounds:=grid_bounds()
	var fits:=bounds.encloses(footprint)
	_set_drop_outline(bounds.intersection(footprint),fits)
	return footprint_cell(footprint) if fits else INVALID_CELL
