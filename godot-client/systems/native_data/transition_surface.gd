extends RefCounted

# Interact receives the original world positions. Only the indexed
# trigger surface uses the client's 0.05 height offset.
static func interaction_outline(state: Dictionary) -> PackedVector3Array:
	var source: Variant = state.get("vertices")
	if not source is Array or source.size() < 3 or source.size() > 255: return PackedVector3Array()
	var outline := PackedVector3Array()
	for point in source:
		if not point is Array or point.size() != 3 or not point.all(func(v): return (v is int or v is float) and is_finite(float(v))):
			return PackedVector3Array()
		var p := Vector3(point[0], point[1], point[2])
		if not p.is_finite(): return PackedVector3Array()
		outline.append(p)
	return outline

static func world_geometry(object: Dictionary) -> Dictionary:
	var vertices := interaction_outline(object.get("replicated", {}))
	if vertices.is_empty(): return {}
	if vertices.size() > 3 and vertices[0] == vertices[-1]: vertices.resize(vertices.size() - 1)
	var polygon := PackedVector2Array()
	for i in vertices.size():
		var point := vertices[i]
		polygon.append(Vector2(point.x, point.y))
		vertices[i] = Vector3(point.x, point.y, point.z + 0.05)
	var indices := Geometry2D.triangulate_polygon(polygon)
	if indices.is_empty(): return {}
	return {"vertices":vertices, "indices":indices}
