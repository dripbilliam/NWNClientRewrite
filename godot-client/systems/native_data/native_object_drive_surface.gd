extends RefCounted

# Collision-only placement for stock area and door polygons. Call once when
# the placed collision source or door state changes and retain the result.
const Surface = preload("tile_surface.gd")
const Trig = preload("res://systems/native_data/stock_collision_trig.gd")
const Area = preload("native_area_collision.gd")
const DriveTile = preload("native_tile_drive_surface.gd")

static func placement(object: Dictionary) -> Dictionary:
	var current: Dictionary = object.get("replicated",{})
	var fixed: Dictionary = object.get("staticState",object.get("lightState",{}))
	var position: Variant = current.get("position",fixed.get("position"))
	if not position is Array or position.size() < 3: return {}
	var raw: Variant = current.get("orientation",fixed.get("orientation"))
	var vector: Variant = raw.get("vector") if raw is Dictionary else raw
	var bearing := 0.0
	if vector is Array and vector.size() >= 2:
		bearing = atan2(float(vector[1]),float(vector[0]))
	elif raw is Dictionary:
		bearing = Surface.f(float(raw.get("yaw",0.0)) * PI / 180.0)
	var origin := Vector3(position[0],position[1],position[2])
	if not origin.is_finite() or not is_finite(bearing): return {}
	var half := Surface.f(Surface.f(bearing) * 0.5)
	var sine := Trig.sin32(half)
	var cosine := Trig.cos32(half)
	var side := Surface.f(-Surface.f(cosine * sine))
	var squared := Surface.f(sine * sine)
	var orientation := Surface.normalize([Surface.f(side + side),Surface.f(1.0 - Surface.f(squared + squared)),0.0])
	return {"position":origin,"orientation":orientation}

static func placeable(model: Dictionary, pose: Dictionary) -> Dictionary:
	var states: Array = model.get("states",[])
	if states.is_empty() or states[0].faces.is_empty(): return {}
	var vertices: Array[Vector3] = []
	var origin: Vector3 = pose.position
	var orientation: Array = pose.orientation
	var minimum := Vector3.ONE * 1000000.0
	var maximum := Vector3.ONE * -1000000.0
	for source: Vector3 in states[0].vertices:
		var point := _world_point(source, origin, float(orientation[0]), float(orientation[1]))
		minimum = minimum.min(point)
		maximum = maximum.max(point)
		vertices.append(point)
	var triangles: Array[Dictionary] = []
	for face: Array in states[0].faces:
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		triangles.append({"a":a,"b":b,"c":c,"min":a.min(b).min(c),"max":a.max(b).max(c)})
	return {"min":minimum,"max":maximum,"triangles":triangles}

static func _world_point(local: Vector3, origin: Vector3, ox: float, oy: float) -> Vector3:
	var x := Surface.f(Surface.f(ox * local.y) + Surface.f(local.x * oy))
	var y := Surface.f(Surface.f(local.y * oy) - Surface.f(ox * local.x))
	return Vector3(Surface.f(x + origin.x),Surface.f(y + origin.y),Surface.f(local.z + origin.z))

static func door(model: Dictionary, pose: Dictionary, state: int) -> Dictionary:
	var origin: Vector3 = pose.position
	var orientation: Array = pose.orientation
	var minimum := Vector3(INF,INF,INF)
	var maximum := -minimum
	var states: Array = model.get("states",[])
	var surfaces: Array = []
	for row: Dictionary in states:
		var vertices: Array = []
		for vertex: Vector3 in row.vertices:
			var world_point := _world_point(vertex,origin,-float(orientation[0]),float(orientation[1]))
			minimum = minimum.min(world_point)
			maximum = maximum.max(world_point)
			vertices.append([vertex.x,vertex.y,vertex.z])
		surfaces.append({"denied":{"vertices":vertices,"faces":row.faces}})
	if not minimum.is_finite() or not maximum.is_finite(): return {}
	var collision_basis := Surface.normalize(orientation)
	return {"min":minimum,"max":maximum,"clear":_door_clear.bind(surfaces,origin,collision_basis,state)}

static func _door_clear(entry: Vector2, exit: Vector2, low: float, high: float, radius: float, surfaces: Array, origin: Vector3, orientation: Array, state: int) -> int:
	if state == 3: return 1
	if state < 0 or state >= surfaces.size(): return 0
	var result: Variant = DriveTile.no_denied_tile_polygons(
		surfaces[state],_door_local(entry,origin,orientation),_door_local(exit,origin,orientation),
		Surface.f(low - origin.z),Surface.f(high - origin.z),radius,0,[null,null,null],false,_door_intersect,"door")
	return -1 if result is Dictionary else int(result)

static func _door_local(point: Vector2, origin: Vector3, orientation: Array) -> Array:
	var x := Surface.f(point.x - origin.x)
	var y := Surface.f(point.y - origin.y)
	var ox := float(orientation[0])
	var oy := float(orientation[1])
	return [Surface.f(Surface.f(-ox * y) + Surface.f(oy * x)),Surface.f(Surface.f(oy * y) - Surface.f(-ox * x))]

static func _door_intersect(start: Array, end: Array, edge_start: Array, edge_end: Array) -> Variant:
	var dx := Surface.f(float(end[0]) - float(start[0]))
	var dy := Surface.f(float(end[1]) - float(start[1]))
	var ex := Surface.f(float(edge_end[0]) - float(edge_start[0]))
	var ey := Surface.f(float(edge_end[1]) - float(edge_start[1]))
	var a := Surface.f(sqrt(Surface.f(Surface.f(dx * dx) + Surface.f(dy * dy))))
	var b := Surface.f(sqrt(Surface.f(Surface.f(ex * ex) + Surface.f(ey * ey))))
	if a != 0.0 and b != 0.0 and Surface.f(Surface.f(Surface.f(Surface.f(dx * ex) + Surface.f(dy * ey)) / a) / b) == 1.0: return null
	return Area.intersect_area_segments(start,end,edge_start,edge_end)
