extends RefCounted
# Convert the resident original WOK faces once per area for the indoor
# floor admission. Shared models keep one face range across tile placements.
const BUILD_BUDGET_USEC := 500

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
