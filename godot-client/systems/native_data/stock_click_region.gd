extends RefCounted
# Stock ground-click region controller 1407e6f80 and recursive search 1407db770.
const Surface = preload("res://systems/native_data/tile_surface.gd")
const GraphData = preload("res://systems/native_data/stock_click_region_graphs.gd")
const BUDGET := 6
const REGIONS_PER_TILE := 6
const MAX_TILES := 65536
const EXIT_LOW := 0.00009999999747378752
const EXIT_HIGH := 9.999899864196777
const UNAVAILABLE := -1
const REJECTED := 0
const REACHABLE := 1

var _surface: WeakRef
var _definition: Dictionary = {}
var _dimensions := Vector2i.ZERO
var _origin := Vector3i(-1,-1,-1)
var _visited := PackedByteArray()
var _scratch := PackedByteArray()
var _graphs: Dictionary = {}

func check(surface: Object, displayed_native_xyz: Vector3, requested_native_xyz: Vector3) -> Dictionary:
	if not is_instance_valid(surface) or not surface.has_method("stock_walkable_mesh"):
		return _result(UNAVAILABLE, &"area-unavailable")
	var definition: Variant = surface.get("definition")
	if not definition is Dictionary or definition.is_empty():
		return _result(UNAVAILABLE, &"area-unavailable")
	if _surface == null or _surface.get_ref() != surface or not is_same(_definition,definition):
		if not _bind(surface,definition):
			return _result(UNAVAILABLE, &"area-unavailable")

	var source := Vector2i(_tile_axis(displayed_native_xyz.x,_dimensions.x),_tile_axis(displayed_native_xyz.y,_dimensions.y))
	var destination := Vector2i(_tile_axis(requested_native_xyz.x,_dimensions.x),_tile_axis(requested_native_xyz.y,_dimensions.y))
	if source.x < 0 or source.y < 0 or destination.x < 0 or destination.y < 0:
		return _result(REJECTED, &"outside-area")
	if absi(source.x-destination.x)+absi(source.y-destination.y) >= BUDGET:
		return _result(REJECTED, &"outside-region-range")

	var source_region := _endpoint_region(surface,source,displayed_native_xyz)
	var destination_region := _endpoint_region(surface,destination,requested_native_xyz)
	if source_region < 0 or destination_region < 0:
		return _result(UNAVAILABLE, &"endpoint-region-unavailable")

	var start := Vector3i(source.x,source.y,source_region)
	var goal := Vector3i(destination.x,destination.y,destination_region)
	if start == goal:
		return _result(REACHABLE, &"same-region")
	if start == _origin:
		var offset := _offset(goal)
		if offset >= _visited.size():
			return _result(UNAVAILABLE, &"destination-region-outside-workspace")
		return _result(REACHABLE if _visited[offset] != 0 else REJECTED, &"retained-region-workspace")

	var workspace_size := _dimensions.x*_dimensions.y*REGIONS_PER_TILE
	if _scratch.size() != workspace_size:
		_scratch.resize(workspace_size)
	_scratch.fill(0)
	var byte_start := Vector3i(start.x&255,start.y&255,start.z&255)
	var byte_goal := Vector3i(goal.x&255,goal.y&255,goal.z&255)
	var result := _visit(byte_start,byte_goal,BUDGET)
	if result == UNAVAILABLE:
		return _result(UNAVAILABLE, &"exit-region-unavailable")
	var previous := _visited
	_visited = _scratch
	_scratch = previous
	# Stock rebuild success replaces the search bytes but leaves the old valid
	# origin key. Only a complete failed search publishes a new byte key.
	if result == REJECTED:
		_origin = byte_start
	return _result(result, &"region-search")

func _bind(surface: Object, definition: Dictionary) -> bool:
	var width: Variant = definition.get("width")
	var height: Variant = definition.get("height")
	var placements: Variant = definition.get("tiles")
	var tileset: Variant = definition.get("tileset")
	if not width is int or not height is int or width < 1 or height < 1 or width*height > MAX_TILES:
		return false
	if not placements is Array or placements.size() != width*height or not tileset is Dictionary or not tileset.get("tiles") is Array:
		return false
	_surface = weakref(surface)
	_definition = definition
	_dimensions = Vector2i(width,height)
	_origin = Vector3i(-1,-1,-1)
	_visited = PackedByteArray()
	_scratch = PackedByteArray()
	return true

static func _result(result: int, reason: StringName) -> Dictionary:
	return {"available":result != UNAVAILABLE,"reachable":result == REACHABLE,"reason":reason}

static func _tile_axis(coordinate: float, count: int) -> int:
	# Tile lookup 1407db200 takes the first inclusive interval, including its
	# far edge. Double division here keeps f32 values immediately past seams.
	if not is_finite(coordinate) or coordinate < 0.0 or coordinate > count*10:
		return -1
	return maxi(0,ceili(coordinate/10.0)-1)

func _offset(key: Vector3i) -> int:
	return (key.y*_dimensions.x+key.x)*REGIONS_PER_TILE+key.z

func _tile(index: Vector2i) -> Dictionary:
	var placement: Variant = _definition.tiles[index.y*_dimensions.x+index.x]
	if not placement is Dictionary or not placement.get("tile_id") is int or not placement.get("orientation") is int or not placement.get("model") is String:
		return {}
	var tile_id: int = placement.tile_id
	var rotation: int = placement.orientation
	var definitions: Array = _definition.tileset.tiles
	if tile_id < 0 or tile_id >= definitions.size() or rotation < 0 or rotation > 3:
		return {}
	var source: Variant = definitions[tile_id]
	if not source is Dictionary or not source.get("fields") is Dictionary:
		return {}
	var fields: Dictionary = source.fields
	var path: Variant = fields.get("PathNode")
	var degrees: Variant = fields.get("Orientation","0")
	if not path is String or path.is_empty() or not degrees is String:
		return {}
	var graph := _graph(path.unicode_at(0)&255,_graph_orientation(degrees))
	return {} if graph.is_empty() else {"graph":graph,"rotation":rotation,"model":placement.model}

static func _graph_orientation(degrees: String) -> int:
	var text := degrees.strip_edges()
	var negative := text.begins_with("-")
	var first := 1 if negative or text.begins_with("+") else 0
	var value := 0
	for index in range(first,text.length()):
		var digit := text.unicode_at(index)-48
		if digit < 0 or digit > 9:
			break
		value = (value*10+digit)&0xffffffff
	if negative:
		value = -value
	value = ((value+0x80000000)&0xffffffff)-0x80000000
	match value:
		0,360,-360: return 0
		90,-270: return 1
		180,-180: return 2
		270,-90: return 3
	return -1

func _graph(kind: int, rotation: int) -> Dictionary:
	if kind == 0 or kind > 120 or rotation < 0:
		return {}
	var key := kind*4+rotation
	if _graphs.has(key):
		return _graphs[key]
	var centres: Array[Vector2] = []
	var exits: Array[Vector2] = []
	var regions: Array = []
	var index := kind-65
	if index >= 0:
		var data: Array = GraphData.NODES[index]
		for point: Vector2 in data[0]:
			centres.append(_rotate_out(point,rotation))
		for point: Vector2 in data[1]:
			exits.append(_rotate_out(point,rotation))
		regions = data[2]
	var graph := {"centres":centres,"exits":exits,"regions":regions}
	_graphs[key] = graph
	return graph

static func _rotate_in(point: Vector2, rotation: int) -> Vector2:
	match rotation:
		1: return Vector2(point.y,Surface.f(10.0-point.x))
		2: return Vector2(Surface.f(10.0-point.x),Surface.f(10.0-point.y))
		3: return Vector2(Surface.f(10.0-point.y),point.x)
	return point

static func _rotate_out(point: Vector2, rotation: int) -> Vector2:
	return _rotate_in(point,(4-rotation)&3)

func _endpoint_region(surface: Object, index: Vector2i, point: Vector3) -> int:
	var tile := _tile(index)
	if tile.is_empty():
		return UNAVAILABLE
	var centres: Array = tile.graph.centres
	# FindClosestRegion defaults to zero on a graph with fewer than two
	# centres. Its walkable triangle search only matters for split regions.
	if centres.size() < 2:
		return 0
	var mesh: Dictionary = surface.stock_walkable_mesh(tile.model)
	if not mesh.get("faces") is Array or not mesh.get("vertices") is Array or not mesh.get("adjacency") is Array:
		return UNAVAILABLE
	var local := Vector2(Surface.f(point.x-index.x*10),Surface.f(point.y-index.y*10))
	return _closest_region(mesh,centres,_rotate_in(local,tile.rotation))

static func _triangle_at(mesh: Dictionary, point: Vector2) -> int:
	var vertices: Array = mesh.vertices
	var faces: Array = mesh.faces
	for index in faces.size():
		var face: Array = faces[index]
		var a: Array = vertices[face[0]]
		var b: Array = vertices[face[1]]
		var c: Array = vertices[face[2]]
		if Surface.edge(a,b,point.x,point.y) >= 0 and Surface.edge(b,c,point.x,point.y) >= 0 and Surface.edge(c,a,point.x,point.y) >= 0:
			return index
	return -1

static func _closest_region(mesh: Dictionary, centres: Array, point: Vector2) -> int:
	var triangle := _triangle_at(mesh,point)
	if triangle < 0:
		return 0
	var centre_faces := {}
	for region in centres.size():
		var centre_face := _triangle_at(mesh,centres[region])
		if centre_face >= 0 and not centre_faces.has(centre_face):
			centre_faces[centre_face] = region
	var searched := PackedByteArray()
	searched.resize(mesh.faces.size())
	var stack: Array[int] = [triangle]
	while not stack.is_empty():
		var face: int = stack.pop_back()
		if searched[face] != 0:
			continue
		if centre_faces.has(face):
			return centre_faces[face]
		searched[face] = 1
		var adjacent: Array = mesh.adjacency[face]
		for edge in range(2,-1,-1):
			if adjacent[edge] >= 0:
				stack.append(adjacent[edge])
	var nearest := 0
	var shortest := INF
	for region in centres.size():
		var centre: Vector2 = centres[region]
		var a := Surface.f(point.x-centre.x)
		var b := Surface.f(point.y-centre.y)
		var distance := Surface.f(Surface.f(a*a)+Surface.f(b*b))
		if distance < shortest:
			shortest = distance
			nearest = region
	return nearest

static func _entrance_region(tile: Dictionary, point: Vector2) -> int:
	var local := _rotate_in(point,tile.rotation)
	var exits: Array = tile.graph.exits
	for index in exits.size():
		var reference: Vector2 = exits[index]
		if absf(Surface.f(local.x-reference.x)) <= EXIT_LOW and absf(Surface.f(local.y-reference.y)) <= EXIT_LOW:
			return tile.graph.regions[index]
	# Native entrance failure returns -1 in EAX. Its DFS caller passes AL.
	return 255

func _visit(current: Vector3i, goal: Vector3i, depth: int) -> int:
	if current == goal:
		return REACHABLE
	var index := _offset(current)
	if index >= _scratch.size() or _scratch[index] >= depth:
		return REJECTED
	_scratch[index] = depth
	if depth == 1:
		return REJECTED
	var tile := _tile(Vector2i(current.x,current.y))
	if tile.is_empty():
		return UNAVAILABLE
	var exits: Array = tile.graph.exits
	var regions: Array = tile.graph.regions
	for exit_index in exits.size():
		if regions[exit_index] != current.z:
			continue
		var local := _rotate_out(exits[exit_index],tile.rotation)
		var next := Vector2i(current.x,current.y)
		if local.x > EXIT_HIGH:
			next.x = (next.x+1)&255
			local.x = 0.0
		elif local.x < EXIT_LOW:
			next.x = (next.x-1)&255
			local.x = 10.0
		if local.y > EXIT_HIGH:
			next.y = (next.y+1)&255
			local.y = 0.0
		elif local.y < EXIT_LOW:
			next.y = (next.y-1)&255
			local.y = 10.0
		if next.x >= _dimensions.x or next.y >= _dimensions.y:
			continue
		var neighbour := _tile(next)
		if neighbour.is_empty():
			return UNAVAILABLE
		var result := _visit(Vector3i(next.x,next.y,_entrance_region(neighbour,local)),goal,depth-1)
		if result != REJECTED:
			return result
	return REJECTED
