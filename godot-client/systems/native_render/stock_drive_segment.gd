extends RefCounted

# Shipped client 0x1407e6a20 and 0x1407e7210. The canonical tile and
# obstacle services supply geometry after the traversal admits each tile.
const TILE_SIZE := 10.0
const INITIAL_TILE_SLOTS := 32
const TOLERANCE := 0.00009999999747378752
const UPPER_EDGE := 9.999899864196777
const TENTH := 0.10000000149011612
const INVALID_OBJECT := 0x7f000000

static func clearance(service, actor: int, from: Vector3, to: Vector3, radius: float, height: float, check_creatures: bool) -> int:
	if not from.is_finite() or not to.is_finite() or not is_finite(radius) or not is_finite(height):
		return 0
	return _traverse(service, actor, from, to, _f32(radius), _f32(height), check_creatures, false)

static func edge_clearance(service, from: Vector3, to: Vector3) -> int:
	if not from.is_finite() or not to.is_finite():
		return 0
	return _traverse(service, INVALID_OBJECT, from, to, 0.0, 0.0, false, true)

static func _traverse(service, actor: int, from: Vector3, to: Vector3, radius: float, height: float, check_creatures: bool, edge_only: bool) -> int:
	var cell := Vector2i(_initial_slot(from.x), _initial_slot(from.y))
	var direction_x := 1 if from.x <= to.x else -1
	var direction_y := 1 if from.y <= to.y else -1
	var finish_low := Vector2(to.x - TOLERANCE, to.y - TOLERANCE)
	var finish_high := Vector2(to.x + TOLERANCE, to.y + TOLERANCE)
	var top_padding := _f32(height + TENTH)
	while true:
		var tile: int = service.lookup_tile(cell)
		if tile < 0:
			return 0
		var clipped: Dictionary = service.clip_tile(tile, from, to)
		var clip_status: int = clipped.status
		if clip_status != 1:
			return mini(clip_status, 0)
		var entry: Vector2 = clipped.entry
		var exit: Vector2 = clipped.exit
		if not edge_only:
			var low := _f32(float(clipped.minimum_z) - TENTH)
			var high := _f32(float(clipped.maximum_z) + top_padding)
			var polygon_status: int = service.tile_polygons(tile, entry, exit, low, high, radius, 0)
			if polygon_status != 1:
				return mini(polygon_status, 0)
			polygon_status = service.area_polygons(entry, exit, low, high, radius, INVALID_OBJECT)
			if polygon_status != 1:
				return mini(polygon_status, 0)
			if check_creatures:
				var creature_status: int = service.creature_clearance(entry, exit, actor, radius)
				if creature_status != 1:
					return mini(creature_status, 0)
		if exit.x >= finish_low.x and exit.x <= finish_high.x and exit.y >= finish_low.y and exit.y <= finish_high.y:
			break
		var local_exit := Vector2(exit.x - _f32(cell.x * TILE_SIZE), exit.y - _f32(cell.y * TILE_SIZE))
		var next := cell
		var crosses_x := local_exit.x >= UPPER_EDGE if direction_x == 1 else local_exit.x <= TOLERANCE
		var crosses_y := local_exit.y >= UPPER_EDGE if direction_y == 1 else local_exit.y <= TOLERANCE
		if crosses_x:
			next.x += direction_x
		if crosses_y:
			next.y += direction_y
		if next == cell:
			return 0
		cell = next
	if edge_only:
		return 1
	# Stock uses the X direction on both components of the endpoint offset.
	var offset := _f32(direction_x * radius)
	var extended := Vector3(to.x + offset, to.y + offset, 0.0)
	if _scaled_slot(to.x) != _scaled_slot(extended.x) or _scaled_slot(to.y) != _scaled_slot(extended.y):
		var extension_status: int = service.endpoint_extension(to, extended, radius)
		return mini(extension_status, 1)
	return 1

static func _initial_slot(value: float) -> int:
	if value < 0.0 or value >= INITIAL_TILE_SLOTS * TILE_SIZE:
		return -1
	return floori(value / TILE_SIZE)

static func _scaled_slot(value: float) -> int:
	var scaled := _f32(value * TENTH)
	return int(scaled) if scaled >= -2147483648.0 and scaled < 2147483648.0 else -2147483648

static func _f32(value: float) -> float:
	return Vector2(value, 0.0).x
