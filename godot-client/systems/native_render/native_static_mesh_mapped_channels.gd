extends RefCounted

const MeshPreparation := preload("res://systems/native_data/mesh_preparation.gd")
const DRAW_TO_SOURCE := &"stock_normal_draw_source_vertices"

static func project(source: ArrayMesh, draw: Array, vertices: PackedFloat32Array, rgba: PackedByteArray,
		directions: PackedFloat32Array) -> Dictionary:
	if not source.has_meta("stock_normal_mapped_geometry") or not draw[Mesh.ARRAY_VERTEX] is PackedVector3Array \
		or not draw[Mesh.ARRAY_INDEX] is PackedInt32Array or draw[Mesh.ARRAY_CUSTOM0] == null or draw[Mesh.ARRAY_CUSTOM1] == null:
		return {}
	var positions: PackedVector3Array = draw[Mesh.ARRAY_VERTEX]
	var source_count := vertices.size() / 3
	if source_count == 0 or vertices.size() % 3 != 0 or positions.size() < source_count \
		or rgba.size() != source_count*4 or directions.size() != vertices.size():
		return {}
	for direction in directions:
		if not is_finite(direction): return {}
	if positions.size() == source_count:
		if source.has_meta(DRAW_TO_SOURCE): return {}
		for index in source_count:
			if positions[index] != MeshPreparation.point(vertices,index): return {}
		return {"rgba":rgba,"directions":directions}
	if not source.has_meta(DRAW_TO_SOURCE) or not source.has_meta("native_pick_geometry"): return {}
	var mapping: Variant = source.get_meta(DRAW_TO_SOURCE)
	if not mapping is PackedInt32Array or mapping.size() != positions.size(): return {}
	for index in mapping.size():
		var origin: int = mapping[index]
		if origin < 0 or origin >= source_count or (index < source_count and origin != index) \
			or positions[index] != MeshPreparation.point(vertices,origin):
			return {}
	var pick: Resource = source.get_meta("native_pick_geometry")
	var triangles: PackedInt32Array = draw[Mesh.ARRAY_INDEX]
	if pick == null or triangles.size() != pick.indices.size(): return {}
	for index in triangles.size():
		var vertex := triangles[index]
		if vertex < 0 or vertex >= mapping.size() or mapping[vertex] != pick.indices[index]: return {}
	var draw_colors := rgba.duplicate()
	var draw_directions := directions.duplicate()
	draw_colors.resize(mapping.size()*4)
	draw_directions.resize(mapping.size()*3)
	for index in range(source_count,mapping.size()):
		var origin: int = mapping[index]
		for channel in 4: draw_colors[index*4+channel] = rgba[origin*4+channel]
		for axis in 3: draw_directions[index*3+axis] = directions[origin*3+axis]
	return {"rgba":draw_colors,"directions":draw_directions}
