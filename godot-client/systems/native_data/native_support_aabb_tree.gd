extends RefCounted
# MdlNodeAABB retains the authored CPU tree. A quad stores left, right,
# face index and split flags. Bounds are packed min xyz / max xyz per quad.
const Box := preload("res://tools/native_parity/doors/native_box_hit.gd")
const Polygon := preload("res://systems/native_data/polygon_hit.gd")
const MAX_NODES := 2000000

static func _valid_box(box: Array) -> bool:
	for axis in 3:
		if not is_finite(float(box[axis])) or not is_finite(float(box[axis+3])) or box[axis]>box[axis+3]:
			return false
	return true

static func binary_tree(reader, model_size: int, offset: int, face_count: int) -> Dictionary:
	if offset==0:
		return {}
	var nodes := PackedInt32Array()
	var bounds := PackedFloat32Array()
	var pending: Array[Vector4i] = [Vector4i(offset,-1,0,0)]
	var visited: Dictionary = {}
	while not pending.is_empty():
		var row: Vector4i = pending.pop_back()
		if row.x<0 or row.x>model_size-0x28 or row.w>128 or nodes.size()/4>=MAX_NODES or visited.has(row.x):
			return {}
		visited[row.x] = true
		var at := 12+row.x
		var box: Array = []
		for axis in 6:
			box.append(reader.f32(at+axis*4))
		var face: int = reader.i32(at+0x20)
		if not _valid_box(box) or face < -1 or face >= face_count:
			return {}
		var index := nodes.size()/4
		if row.y>=0:
			nodes[row.y*4+row.z] = index
		nodes.append_array(PackedInt32Array([-1,-1,face,reader.i32(at+0x24)]))
		bounds.append_array(PackedFloat32Array(box))
		if face==-1:
			var left: int = reader.u32(at+0x18)
			var right: int = reader.u32(at+0x1c)
			if left==0 or right==0:
				return {}
			pending.append(Vector4i(right,index,1,row.w+1))
			pending.append(Vector4i(left,index,0,row.w+1))
	return {"nodes":nodes,"bounds":bounds}

static func ascii_tree(rows: Array, face_count: int) -> Dictionary:
	if rows.is_empty() or rows.size()>MAX_NODES:
		return {}
	var nodes := PackedInt32Array()
	var bounds := PackedFloat32Array()
	var pending: Array[Vector3i] = [Vector3i(-1,0,0)]
	for row: Array in rows:
		if pending.is_empty() or row.size()<7 or row.size()>8:
			return {}
		var parent: Vector3i = pending.pop_back()
		var box := row.slice(0,6)
		var face := int(row[6])
		if not _valid_box(box) or row[6]!=face or face < -1 or face >= face_count or parent.z>128:
			return {}
		var flags := int(row[7]) if row.size()==8 else 0
		var index := nodes.size()/4
		if parent.x>=0:
			nodes[parent.x*4+parent.y] = index
		nodes.append_array(PackedInt32Array([-1,-1,face,flags]))
		bounds.append_array(PackedFloat32Array(box))
		if face==-1:
			pending.append(Vector3i(index,1,parent.z+1))
			pending.append(Vector3i(index,0,parent.z+1))
	return {"nodes":nodes,"bounds":bounds} if pending.is_empty() else {}

static func hit(geometry, start: Array, end: Array, mask: int) -> Dictionary:
	var nodes: PackedInt32Array = geometry.native_aabb_tree.nodes
	var bounds: PackedFloat32Array = geometry.native_aabb_tree.bounds
	var types: PackedInt32Array = geometry.surface_types
	var planes: PackedFloat32Array = geometry.planes
	var pending: Array[int] = [0]
	var point: Variant = null
	var normal: Array = []
	var tested := 0
	var origin := Vector3(start[0],start[1],start[2])
	var endpoint := Vector3(end[0],end[1],end[2])
	while not pending.is_empty():
		var index: int = pending.pop_back()
		var offset := index*6
		var low := Vector3(bounds[offset],bounds[offset+1],bounds[offset+2])
		var high := Vector3(bounds[offset+3],bounds[offset+4],bounds[offset+5])
		if int(Box.hit(origin,endpoint,low,high).get("face",0))==0:
			continue
		var face := nodes[index*4+2]
		if face==-1:
			# The original AABB walk visits its stored right child first.
			pending.append(nodes[index*4])
			pending.append(nodes[index*4+1])
			continue
		if (mask & (1 << (types[face]&63)))==0:
			continue
		tested += 1
		var plane := face*4
		var face_normal := [planes[plane],planes[plane+1],planes[plane+2]]
		var hit_point: Variant = Polygon.hit(geometry.face(face*3),face_normal,planes[plane+3],start,end)
		if hit_point!=null:
			point = hit_point
			end = hit_point
			endpoint = Vector3(point[0],point[1],point[2])
			normal = face_normal
	return {"available":true,"hit":point!=null,"position":point,"normal":normal,"triangle_tests":tested,"route":"gd-aabb-tree"}
