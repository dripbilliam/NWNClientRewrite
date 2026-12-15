extends RefCounted
# Convert the resident original WOK faces once per area for the indoor
# floor admission. Shared models keep one face range across tile placements.
const BUILD_BUDGET_USEC := 500
const TileSurface := preload("res://systems/native_data/tile_surface.gd")

var _surface: Node
var _width := 0
var _height := 0
var _cursor := 0
var _tiles := PackedByteArray()
var _faces := PackedFloat32Array()
var _model_ranges: Dictionary = {}

func _init(surface: Node) -> void:
	_surface = surface
	_width = int(surface.definition.width)
	_height = int(surface.definition.height)
	_tiles.resize(_width * _height * 16)

func step() -> bool:
	var deadline := Time.get_ticks_usec() + BUILD_BUDGET_USEC
	var limit := _width * _height
	while _cursor < limit:
		var tile: Dictionary = _surface.definition.tiles[_cursor]
		var model: String = tile.model
		if not _model_ranges.has(model):
			_model_ranges[model] = _pack_model(_surface.stock_walkable_mesh(model))
		var faces: Vector2i = _model_ranges[model]
		var offset := _cursor * 16
		_tiles.encode_s32(offset, faces.x)
		_tiles.encode_s32(offset + 4, faces.y)
		_tiles.encode_s32(offset + 8, int(tile.orientation))
		_tiles.encode_float(offset + 12, tile.position.y)
		_cursor += 1
		if Time.get_ticks_usec() >= deadline:
			break
	return _cursor == limit

func packet() -> Dictionary:
	return {"width": _width, "height": _height, "tiles": _tiles, "faces": _faces.to_byte_array()}


# The authored light can sit on a wall or above more than one walkable level.
# Keep the highest floor that is beside or below it, in Godot area-local units.
static func walkable_height_below(surface: Node, point: Vector3, dark: PackedByteArray) -> float:
	var definition: Dictionary = surface.definition
	var width: int = definition.width
	var column := floori(point.x / 10.0)
	var row := floori(-point.z / 10.0)
	if column < 0 or column >= width or row < 0 or row >= int(definition.height):
		return -INF
	var index := row * width + column
	if not dark.is_empty() and dark[index] != 0:
		return -INF
	var tile: Dictionary = definition.tiles[index]
	var mesh: Dictionary = surface.stock_walkable_mesh(tile.model)
	if mesh.is_empty():
		return -INF
	var local: Array = TileSurface.canonical([point.x - column * 10.0, -point.z - row * 10.0], int(tile.orientation))
	var heights: Array = mesh.normals
	var vertices: Array = mesh.vertices
	var best := -INF
	for face_index in mesh.faces.size():
		var normal: Array = heights[face_index]
		if absf(normal[2]) < 0.00001:
			continue
		var face: Array = mesh.faces[face_index]
		if TileSurface.edge(vertices[face[0]], vertices[face[1]], local[0], local[1]) < -0.0001 \
				or TileSurface.edge(vertices[face[1]], vertices[face[2]], local[0], local[1]) < -0.0001 \
				or TileSurface.edge(vertices[face[2]], vertices[face[0]], local[0], local[1]) < -0.0001:
			continue
		var height: float = tile.position.y - (normal[0] * local[0] + normal[1] * local[1] + mesh.constants[face_index]) / normal[2]
		if height <= point.y:
			best = maxf(best, height)
	return best

func _pack_model(mesh: Dictionary) -> Vector2i:
	var first := _faces.size() / 10
	if mesh.is_empty():
		return Vector2i(first, 0)
	var vertices: Array = mesh.vertices
	var faces: Array = mesh.faces
	var normals: Array = mesh.normals
	var constants: Array = mesh.constants
	for index in faces.size():
		var face: Array = faces[index]
		for vertex_index: int in face:
			var point: Array = vertices[vertex_index]
			_faces.append(point[0])
			_faces.append(point[1])
		var normal: Array = normals[index]
		_faces.append(normal[0])
		_faces.append(normal[1])
		_faces.append(normal[2])
		_faces.append(constants[index])
	return Vector2i(first, faces.size())
