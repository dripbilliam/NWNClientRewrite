extends RefCounted

# Stock BuildNeighborLists compares authored position IDs before the
# vertex-stream and tangent passes can split corners for draw attributes.
const FaceBytes:=32
const MissingNeighbor:=65535
const NearlyUnitMinimum:=0.9999899864196777 # 0x3f7fff58
const NearlyUnitMaximum:=1.0000100135803223 # 0x3f800054

var _fp:=PackedFloat32Array([0.0])

func attach_clothing(nodes: Array,sources: Array) -> void:
	if nodes.size()!=sources.size():return
	var records: Array[Dictionary]=[]
	var skin_count:=0
	for node: Dictionary in nodes:
		var source: Dictionary=sources[node.source_index]
		var properties: Dictionary=source.properties
		# ImportMaxTree may sort transparent siblings. The proven scope keeps
		# author order and uses the ordinary unprocessed text geometry branch.
		if source.name!=node.name or source.transparencyhint!=0 or properties.has("vertexindices") \
			or properties.has("vertexindicescount") or properties.has("leftoverfaces") or properties.get("beaming","0")!="0":
			return
		var record: Dictionary={}
		match source.kind:
			"dummy":
				if not node.mesh.is_empty():return
			"skin":
				if not node.has("skin") or not bool(source.render):return
				var bounds:=sphere(raw_positions(source.verts))
				if bounds.is_empty():return
				record={"sphere":bounds,"skin_bounds_only":true}
				skin_count+=1
			"trimesh":
				if bool(source.render):return
				var topology: Dictionary={}
				var positions: PackedFloat32Array
				if bool(source.shadow):
					topology=prepare(source.verts,source.faces)
					if topology.is_empty():return
					positions=topology.vertices
					topology.casts_shadow=true
					topology.beaming=false
				else:
					positions=raw_positions(source.verts)
				var bounds:=sphere(positions)
				if bounds.is_empty():return
				record={"sphere":bounds,"shape":topology}
			_:
				return
		records.append(record)
	if skin_count!=1:return
	for index in nodes.size():
		var node: Dictionary=nodes[index]
		var record: Dictionary=records[index]
		if not record.is_empty():
			node.stock_ascii_shadow=record

func attach_bow(nodes: Array, sources: Array) -> bool:
	return _attach_rigid_parts(nodes,sources,false)

func attach_static_gob(nodes: Array, sources: Array) -> bool:
	return _attach_rigid_parts(nodes,sources,true)

func _attach_rigid_parts(nodes: Array, sources: Array, static_gob: bool) -> bool:
	if nodes.size() != sources.size() or nodes.is_empty():
		return false
	var records: Array[Dictionary] = []
	var casters := 0
	var skins := 0
	for node: Dictionary in nodes:
		var source: Dictionary = sources[node.source_index]
		var properties: Dictionary = source.properties
		if (source.name != node.name or source.scale != 1.0 or source.transparencyhint != 0
			or properties.has("vertexindices") or properties.has("vertexindicescount")
			or properties.has("leftoverfaces") or properties.get("beaming","0") != "0"):
			return false
		if node.parent >= 0 and records[node.parent].get("skin_bounds_only", false):
			return false
		match source.kind:
			"dummy":
				if not node.mesh.is_empty():
					return false
				records.append({})
			"skin":
				if static_gob or not node.has("skin") or not bool(source.render):
					return false
				var bounds := sphere(raw_positions(source.verts))
				if bounds.is_empty():
					return false
				records.append({"sphere":bounds,"skin_bounds_only":true})
				skins += 1
			"trimesh":
				if static_gob and (not bool(source.render) or node.mesh.is_empty() or source.alpha != 1.0 \
						or source.material_name not in ["","null"]):
					return false
				var shape: Dictionary = {}
				var vertices: PackedFloat32Array
				if bool(source.shadow):
					shape = prepare(source.verts,source.faces)
					if shape.is_empty():
						return false
					vertices = shape.vertices
					shape.casts_shadow = true
					shape.beaming = false
					casters += 1
				else:
					vertices = raw_positions(source.verts)
				var bounds := sphere(vertices)
				if bounds.is_empty():
					return false
				records.append({"sphere":bounds,"shape":shape})
			_:
				return false
	if skins > 1 or casters == 0:
		return false
	for index in nodes.size():
		if not records[index].is_empty():
			nodes[index].stock_ascii_shadow = records[index]
	return true

func prepare(positions: Array, corners: Array) -> Dictionary:
	if corners.is_empty() or corners.size()>65534:
		return {}
	var vertices:=raw_positions(positions)
	if vertices.is_empty():return {}
	var indexes:=PackedInt32Array()
	indexes.resize(corners.size()*3)
	var edges: Dictionary={}
	for i in corners.size():
		var face: Array=corners[i]
		if face.size()<3:return {}
		var indices:=Vector3i(face[0],face[1],face[2])
		for slot in 3:
			if indices[slot]!=face[slot] or indices[slot]<0 or indices[slot]>=positions.size():return {}
			indexes[i*3+slot]=indices[slot]
			var key:=_edge(indices[slot],indices[(slot+1)%3])
			var found: Vector2i=edges.get(key,Vector2i(-1,-1))
			if found.x<0:edges[key]=Vector2i(i,-1)
			elif found.x!=i and found.y<0:edges[key]=Vector2i(found.x,i)
	var bytes:=PackedByteArray()
	bytes.resize(corners.size()*FaceBytes)
	for i in corners.size():
		var face:=Vector3i(indexes[i*3],indexes[i*3+1],indexes[i*3+2])
		var plane:=_plane(_point(vertices,face.x),_point(vertices,face.y),_point(vertices,face.z))
		if not plane.is_finite():return {}
		var at:=i*FaceBytes
		for axis in 4:
			bytes.encode_float(at+axis*4,plane[axis])
		for slot in 3:
			var found: Vector2i=edges[_edge(face[slot],face[(slot+1)%3])]
			var other:=found.y if found.x==i else found.x
			bytes.encode_u16(at+20+slot*2,MissingNeighbor if other<0 else other)
			bytes.encode_u16(at+26+slot*2,face[slot])
	return {"vertices":vertices,"faces":bytes}

static func raw_positions(positions: Array) -> PackedFloat32Array:
	if positions.is_empty() or positions.size()>65535:return []
	var vertices:=PackedFloat32Array()
	vertices.resize(positions.size()*3)
	for i in positions.size():
		var point: Array=positions[i]
		if point.size()<3:return []
		for axis in 3:
			vertices[i*3+axis]=point[axis]
			if not is_finite(vertices[i*3+axis]):return []
	return vertices

func sphere(vertices: PackedFloat32Array) -> Dictionary:
	# ProcessVerts' shape sphere uses the original source positions, not
	# the former/between draw-index copies or the authored AABB.
	if vertices.is_empty() or vertices.size()%3!=0:return {}
	@warning_ignore("integer_division")
	var count:=vertices.size()/3
	var centroid:=Vector3.ZERO
	for index in count:
		centroid+=_point(vertices,index)
	centroid*=_rounded(1.0/count)
	var largest:=0.0
	for index in count:
		var offset:=_point(vertices,index)-centroid
		var squared:=_rounded(_rounded(_rounded(offset.y*offset.y)+_rounded(offset.x*offset.x))+_rounded(offset.z*offset.z))
		largest=maxf(largest,squared)
	var radius:=_rounded(sqrt(largest))
	return {"center":centroid,"radius":radius} if centroid.is_finite() and is_finite(radius) else {}

static func _edge(a: int,b: int) -> Vector2i:
	return Vector2i(mini(a,b),maxi(a,b))

static func _point(vertices: PackedFloat32Array,index: int) -> Vector3:
	return Vector3(vertices[index*3],vertices[index*3+1],vertices[index*3+2])

func _rounded(value: float) -> float:
	_fp[0]=value
	return _fp[0]

func _plane(first: Vector3,second: Vector3,third: Vector3) -> Vector4:
	# NormalOf 0x14022d960 uses (second-first) x (third-second);
	# 0x140230920 retains almost-unit input and resets a zero to +X.
	var a:=second-first
	var b:=third-second
	var x:=_rounded(_rounded(a.y*b.z)-_rounded(a.z*b.y))
	var y:=_rounded(_rounded(a.z*b.x)-_rounded(a.x*b.z))
	var z:=_rounded(_rounded(a.x*b.y)-_rounded(a.y*b.x))
	var squared:=_rounded(_rounded(_rounded(x*x)+_rounded(y*y))+_rounded(z*z))
	if squared==0.0:
		x=1.0
		y=0.0
		z=0.0
	elif squared<NearlyUnitMinimum or squared>NearlyUnitMaximum:
		var reciprocal:=_rounded(sqrt(_rounded(1.0/squared)))
		x=_rounded(x*reciprocal)
		y=_rounded(y*reciprocal)
		z=_rounded(z*reciprocal)
	var distance:=-_rounded(_rounded(_rounded(y*first.y)+_rounded(x*first.x))+_rounded(z*first.z))
	return Vector4(x,y,z,distance)
