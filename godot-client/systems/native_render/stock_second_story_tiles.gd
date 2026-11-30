extends RefCounted

enum Mode { AUTO = 0, NEVER = 1, ALWAYS = 2 }
enum Transition { NONE, OUT, IN }
enum DrawRoute { OMIT, REGULAR, FADE, CAP }

const FADE_DELAY := 0.10000000149011612
const FADE_RATE := 4.0
const NORMAL_MIN := 0.9999899864196777
const NORMAL_MAX := 1.0000100135803223
const VERTEX_GRID := 0.0010000000474974513

var mode := Mode.NEVER
var _tiles: Dictionary = {}
var _queued: Dictionary = {}
var _plane := Vector3.ZERO
var _delta := 0.0

static func _single(value: float) -> float:
	return Vector2(value, 0.0).x

static func _sum_squares(x: float, z: float) -> float:
	return _single(_single(x * x) + _single(z * z))

# ManageSceneBSP compares the normalized Follow direction's horizontal
# length with the double 0.4. X/Z are NWN horizontal X/-Y in our scene.
static func follow_plane(following: bool, camera: Vector3, target: Vector3) -> Vector3:
	if not following or not camera.is_finite() or not target.is_finite():
		return Vector3.ZERO
	var direction := target - camera
	var squared := _single(_sum_squares(direction.x, direction.z) + _single(direction.y * direction.y))
	if squared == 0.0:
		direction = Vector3.RIGHT
	elif squared < NORMAL_MIN or squared > NORMAL_MAX:
		direction *= _single(sqrt(_single(1.0 / squared)))
	var horizontal := _single(sqrt(_sum_squares(direction.x, direction.z)))
	if horizontal < 0.4:
		return Vector3.ZERO
	var reciprocal := _single(1.0 / horizontal)
	var x := _single(direction.x * reciprocal)
	var z := _single(direction.z * reciprocal)
	var constant := -_single(_single(x * target.x) + _single(z * target.z))
	return Vector3(x, z, constant)

static func _behind_plane(plane: Vector3, x: float, z: float) -> bool:
	var projected := _single(_single(plane.x * x) + _single(plane.y * z))
	return _single(projected + plane.z) <= 0.0

# The stock tile decision is triggered by a class-1 Part admitted to its BSP
# callback. It then checks all the tile's class-1 Part rectangles irrespective
# of their individual frustum results. The bounds here are already in world space.
static func transition(mode: int, plane: Vector3, admitted: bool, boxes: PackedVector3Array) -> Transition:
	if not admitted:
		return Transition.NONE
	if mode == Mode.ALWAYS:
		return Transition.OUT
	if mode != Mode.AUTO or plane == Vector3.ZERO:
		return Transition.NONE
	for index in range(0, boxes.size(), 2):
		var low := boxes[index]
		var high := boxes[index + 1]
		if _behind_plane(plane, low.x, low.z) or _behind_plane(plane, high.x, high.z) \
				or _behind_plane(plane, low.x, high.z) or _behind_plane(plane, high.x, low.z):
			return Transition.OUT
	return Transition.IN


static func _rounded_vertex(value: float) -> float:
	return _single(floorf(_single(_single(value / VERTEX_GRID) + 0.5)) * VERTEX_GRID)

# ProcessStaticParts calls 0x1400c63c0 before the BSP consumes the bounds.
# Round each transformed vertex in stock axes, including the original sign
# at Z=-Y, then preserve the resulting pair without an AABB extent roundtrip.
static func part_bounds(vertices: PackedVector3Array, pose: Transform3D) -> PackedVector3Array:
	if vertices.is_empty() or not pose.is_finite():
		return PackedVector3Array()
	var low := Vector3(100000.0, 100000.0, 100000.0)
	var high := Vector3(-100000.0, -100000.0, -100000.0)
	for vertex in vertices:
		var point := pose * vertex
		if not point.is_finite():
			return PackedVector3Array()
		point = Vector3(_rounded_vertex(point.x), _rounded_vertex(point.y), -_rounded_vertex(-point.z))
		low = low.min(point)
		high = high.max(point)
	return PackedVector3Array([low, high])

# Call after placing the streamed model and before stock rendering. Both
# rendered Parts and hidden geometry can contribute to the original first
# plane test. Only published draw meshes can submit caps and fade geometry.
static func capture_parts(meshes: Array, hidden_parts: Array) -> Dictionary:
	var result := {"boxes": PackedVector3Array(), "roof_bounds": {}, "roofs": [], "caps": [], "borders": [], "unavailable": []}
	for part: Node3D in meshes + hidden_parts:
		var source: Dictionary = part.get_meta("native_mesh_source", {})
		if source.get("native_tilefade_available") != true or not source.get("native_tilefade") is int:
			result.unavailable.append(part)
			continue
		var role: int = source.native_tilefade
		if role == 1:
			var geometry: Variant = part.get_meta("native_pick_geometry", null)
			var bounds := part_bounds(geometry.vertices, part.global_transform) if geometry is Resource and geometry.get("vertices") is PackedVector3Array else PackedVector3Array()
			if bounds.is_empty():
				result.unavailable.append(part)
				continue
			result.boxes.append_array(bounds)
			result.roof_bounds[part.get_instance_id()] = bounds
			if part is MeshInstance3D:
				result.roofs.append(part)
		elif part is MeshInstance3D:
			if role == 2:
				result.caps.append(part)
			elif role == 4:
				result.borders.append(part)
	return result

# TileData+0x70/current is rendered now. +0x74/next is published before
# the following visibility traversal. +0x78 is a signed, latched delay.
static func advance(alpha: float, timer: float, decision: Transition, frame_delta: float) -> Vector2:
	if decision == Transition.NONE:
		return Vector2(alpha, timer)
	var delta := _single(frame_delta)
	if decision == Transition.OUT:
		if timer <= FADE_DELAY:
			timer = _single(maxf(timer, 0.0) + delta)
		if timer > FADE_DELAY:
			alpha = maxf(0.0, _single(alpha - _single(delta * FADE_RATE)))
	else:
		if timer >= -FADE_DELAY:
			timer = _single(minf(timer, 0.0) - delta)
		if timer < -FADE_DELAY:
			alpha = minf(1.0, _single(alpha + _single(delta * FADE_RATE)))
	return Vector2(alpha, timer)

static func part_route(authored_class: int, mode: int, decision: Transition, alpha: float, outside: bool) -> DrawRoute:
	# ProcessStaticParts removes these from the ordinary draw list. The cap
	# handlers can reintroduce them through the owner/borrower relationship.
	if authored_class == 2 or authored_class == 4:
		return DrawRoute.OMIT
	if authored_class != 1 or decision == Transition.NONE:
		return DrawRoute.OMIT if outside else DrawRoute.REGULAR
	if outside and mode != Mode.ALWAYS:
		return DrawRoute.OMIT
	if alpha <= 0.0:
		return DrawRoute.OMIT
	return DrawRoute.FADE if decision == Transition.OUT or alpha < 1.0 else DrawRoute.REGULAR

static func cap_route(decision: Transition, tile_alpha: float, borrowed: bool, owner_alpha: float) -> DrawRoute:
	if decision == Transition.NONE or tile_alpha >= 1.0:
		return DrawRoute.OMIT
	if not borrowed or owner_alpha >= 1.0:
		return DrawRoute.CAP
	return DrawRoute.FADE if owner_alpha > 0.0 else DrawRoute.OMIT

func add_tile(id: int, parts: Dictionary) -> void:
	remove_tile(id)
	_tiles[id] = {"parts": parts, "current": 1.0, "next": 1.0, "timer": 0.0, "neighbors": []}

# The scene's native tile lookup supplies the four resolved cardinal neighbors.
# Keep the actual TileData identities so replacing one withdraws both links.
func link_tiles(first: int, second: int) -> void:
	if first == second or not _tiles.has(first) or not _tiles.has(second):
		return
	if not _tiles[first].neighbors.has(second): _tiles[first].neighbors.append(second)
	if not _tiles[second].neighbors.has(first): _tiles[second].neighbors.append(first)

func remove_tile(id: int) -> void:
	if not _tiles.has(id):
		return
	for neighbor: int in _tiles[id].neighbors:
		_tiles[neighbor].neighbors.erase(id)
	_tiles.erase(id)
	_queued.erase(id)

func reset_queued_fading() -> void:
	for id: int in _queued:
		_tiles[id].current = _tiles[id].next
	_queued.clear()

func begin_frame(following: bool, eye: Vector3, target: Vector3, delta: float) -> void:
	reset_queued_fading()
	_plane = follow_plane(following, eye, target) if mode == Mode.AUTO else Vector3.ZERO
	_delta = delta

func collect_class1_tile(id: int) -> Transition:
	var tile: Dictionary = _tiles.get(id, {})
	if tile.is_empty() or not tile.parts.unavailable.is_empty():
		return Transition.NONE
	if _queued.has(id):
		return _queued[id]
	var decision := transition(mode, _plane, true, tile.parts.boxes)
	if decision != Transition.NONE:
		_queued[id] = decision
	return decision

func current_alpha(id: int) -> float:
	return _tiles[id].current if _tiles.has(id) else 1.0

# Run once after the stock visible-tile collection step. Keep duplicate
# borrowed Part submissions when two separate fading Tiles have that alias.
func finish_frame() -> Array:
	var caps: Array = []
	for direction in [Transition.IN, Transition.OUT]:
		for id: int in _queued:
			if _queued[id] != direction: continue
			var tile: Dictionary = _tiles[id]
			var next := advance(tile.current, tile.timer, direction, _delta)
			tile.next = next.x
			tile.timer = next.y
			if tile.current >= 1.0: continue
			for part: MeshInstance3D in tile.parts.caps:
				caps.append({"part": part, "owner": id, "route": DrawRoute.CAP, "alpha": 1.0})
			for owner: int in tile.neighbors:
				var adjacent: Dictionary = _tiles[owner]
				var route := cap_route(direction, tile.current, true, adjacent.current)
				if route == DrawRoute.OMIT: continue
				for part: MeshInstance3D in adjacent.parts.borders:
					caps.append({"part": part, "owner": owner, "route": route, "alpha": adjacent.current})
	return caps
