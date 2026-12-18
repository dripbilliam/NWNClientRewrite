extends RefCounted

const Segment = preload("stock_drive_segment.gd")
const Tile = preload("../native_data/native_tile_drive_surface.gd")
const Area = preload("../native_data/native_area_collision.gd")
const Profile = preload("frame_profile.gd")

var _surface
var _area_candidates: Callable
var _creature_candidates: Callable
var _tile_index := -1
var _tile: Dictionary = {}
# Only a keyboard path search owns a hint. Ordinary movement, click and
# path repair queries still start from the physical face list.
var entry_hint: Variant = null

func configure(area_candidates: Callable, creature_candidates: Callable) -> void:
	_area_candidates = area_candidates
	_creature_candidates = creature_candidates

func clearance(surface, actor: int, from: Vector3, to: Vector3, radius: float, height: float, check_creatures: bool) -> int:
	_surface = surface
	_tile_index = -1
	_tile = {}
	var result := Segment.clearance(self, actor, from, to, radius, height, check_creatures)
	_surface = null
	_tile = {}
	return result

func lookup_tile(cell: Vector2i) -> int:
	var definition: Dictionary = _surface.definition
	var width: int = definition.width
	if cell.x < 0 or cell.y < 0 or cell.x >= width or cell.y >= int(definition.height):
		return -1
	return cell.y * width + cell.x

func clip_tile(index: int, from: Vector3, to: Vector3) -> Dictionary:
	var began := Profile.begin()
	if _tile_index != index:
		var definition: Dictionary = _surface.definition
		var placement: Dictionary = definition.tiles[index]
		var width: int = definition.width
		@warning_ignore("integer_division")
		var cell := Vector2i(index % width, index / width)
		var position: Vector3 = placement.position
		_tile = {
			"x":cell.x, "y":cell.y, "orientation":int(placement.orientation),
			"heightOffset":position.y, "mesh":_surface.stock_walkable_mesh(str(placement.model)),
		}
		_tile_index = index
	if entry_hint != null:
		var interior := Tile.preview_interior(_tile,Vector2(from.x,from.y),Vector2(to.x,to.y),entry_hint)
		if not interior.is_empty():
			Profile.finish("drive_stock_tile_clip_ms", began)
			Profile.count("count_drive_stock_tile_clips", 1)
			return interior
	var clipped := Tile.clipped_area_tile_line(_tile, [from.x,from.y], [to.x,to.y], Callable(), entry_hint)
	Profile.finish("drive_stock_tile_clip_ms", began)
	Profile.count("count_drive_stock_tile_clips", 1)
	if clipped.has("error"):
		return {"status":-1}
	if int(clipped.status) != 1:
		return {"status":0}
	return {
		"status":1,
		"entry":Vector2(clipped.entry[0],clipped.entry[1]),
		"exit":Vector2(clipped.exit[0],clipped.exit[1]),
		"minimum_z":clipped.minHeight, "maximum_z":clipped.maxHeight,
	}

func tile_polygons(_index: int, entry: Vector2, exit: Vector2, low: float, high: float, radius: float, mode: int) -> int:
	if _tile.mesh.denied.faces.is_empty():
		return 1
	var began := Profile.begin()
	var result: Variant = Tile.no_denied_area_tile_polygons(_tile, [entry.x,entry.y], [exit.x,exit.y], low, high, radius, mode, [null,null,null], entry_hint)
	Profile.finish("drive_stock_tile_polygons_ms", began)
	return -1 if result is Dictionary else int(result)

func area_polygons(entry: Vector2, exit: Vector2, low: float, high: float, radius: float, _exclusion: int) -> int:
	var began := Profile.begin()
	var result := Area.no_non_walk_polys(entry, exit, low, high, radius, _area_candidates)
	Profile.finish("drive_stock_area_polygons_ms", began)
	return result

func creature_clearance(entry: Vector2, exit: Vector2, actor: int, radius: float) -> int:
	return _creature_candidates.call(entry, exit, actor, radius)

func endpoint_extension(from: Vector3, to: Vector3, _radius: float) -> int:
	return Segment.edge_clearance(self, from, to)
