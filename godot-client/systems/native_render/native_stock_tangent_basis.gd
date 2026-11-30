extends RefCounted

# The rigid, single triangle-group slice of MdlNodeTriMesh::CalculateTangentSpaceBasis.
# Keep native ordered indices and raw UVs until the render mesh has applied its
# coordinate and winding conventions. source_indices maps every split output
# vertex back to the immutable original row for all authored vertex channels.
const RIGID_TRI_MESH := 0x21
const MAX_VERTICES := 65535

static func bake_rigid(part: Dictionary,hint: int,primitive: int,draw_groups: int) -> Dictionary:
	if part.get("flags")!=RIGID_TRI_MESH or hint not in [2,3] or primitive!=3 or draw_groups!=1: return {}
	var mesh: Dictionary=part.get("mesh",{})
	var vertices: PackedFloat32Array=mesh.get("vertices",PackedFloat32Array())
	var normals: PackedFloat32Array=mesh.get("normals",PackedFloat32Array())
	var layers: Array=mesh.get("uv",[])
	var source: PackedInt32Array=mesh.get("indices",PackedInt32Array())
	if vertices.is_empty() or vertices.size()%3!=0 or normals.size()!=vertices.size() or layers.is_empty() or source.is_empty() or source.size()%3!=0: return {}
	var count:=vertices.size()/3
	var uv: PackedFloat32Array=layers[0]
	if count>MAX_VERTICES or uv.size()!=count*2: return {}
	if not _all_finite(vertices) or not _all_finite(normals) or not _all_finite(uv): return {}
	for index in source:
		if index<0 or index>=count: return {}
	var vertex_map:=PackedInt32Array()
	var sums:=PackedVector3Array()
	var signs:=PackedFloat32Array()
	var opposite:=PackedInt32Array()
	vertex_map.resize(count)
	sums.resize(count)
	signs.resize(count)
	opposite.resize(count)
	opposite.fill(-1)
	for i in count: vertex_map[i]=i
	var indices:=source.duplicate()
	for face in range(0,source.size(),3):
		var a:=source[face]
		var b:=source[face+1]
		var c:=source[face+2]
		var du1:=_f32(uv[b*2]-uv[a*2])
		var dv1:=_f32(uv[b*2+1]-uv[a*2+1])
		var du2:=_f32(uv[c*2]-uv[a*2])
		var dv2:=_f32(uv[c*2+1]-uv[a*2+1])
		var determinant:=_f32(_f32(dv2*du1)-_f32(dv1*du2))
		var sign_value: float=-1.0 if determinant<0.0 else 1.0
		var tangent:=Vector3.ZERO
		if determinant==0.0:
			# The stock zero-UV-area branch stores Y/Z from the packed XMM
			# lanes, followed by X, before the ordinary projection step.
			var average:=((_vector(normals,a)+_vector(normals,b))+_vector(normals,c))*0.33333334
			tangent=Vector3(average.y,average.z,average.x)
		else:
			var a_position:=_vector(vertices,a)
			var left:=(_vector(vertices,b)-a_position)*_f32(dv2/determinant)
			var right:=(_vector(vertices,c)-a_position)*_f32(dv1/determinant)
			tangent=left-right
		if not tangent.is_finite(): return {}
		for corner in range(face,face+3):
			var original:=source[corner]
			var target:=original
			if signs[original]!=0.0 and signs[original]!=sign_value:
				target=opposite[original]
				if target<0:
					target=vertex_map.size()
					if target>=MAX_VERTICES: return {}
					opposite[original]=target
					vertex_map.append(original)
					sums.append(tangent)
					signs.append(sign_value)
					indices[corner]=target
					continue
			sums[target]=sums[target]+tangent if signs[target]!=0.0 else tangent
			signs[target]=sign_value
			indices[corner]=target
	var output:=PackedFloat32Array()
	output.resize(vertex_map.size()*4)
	for i in vertex_map.size():
		# A vertex outside the draw group has no established initial tangent pool row.
		if signs[i]==0.0: return {}
		var normal:=_vector(normals,vertex_map[i])
		var tangent:=sums[i]-(normal*_dot(normal,sums[i]))
		if not tangent.is_finite(): return {}
		var length_squared:=_dot(tangent,tangent)
		if not is_finite(length_squared): return {}
		if length_squared==0.0:
			tangent=Vector3.RIGHT
		elif length_squared<_f32(0.99999) or length_squared>_f32(1.00001):
			tangent*=_f32(sqrt(_f32(1.0/length_squared)))
		if not tangent.is_finite(): return {}
		var offset:=i*4
		output[offset]=tangent.x
		output[offset+1]=tangent.y
		output[offset+2]=tangent.z
		output[offset+3]=signs[i]
	return {"source_indices":vertex_map,"indices":indices,"tangents":output}

static func _vector(values: PackedFloat32Array,index: int) -> Vector3:
	var at:=index*3
	return Vector3(values[at],values[at+1],values[at+2])

static func _dot(first: Vector3,second: Vector3) -> float:
	return _f32(_f32(_f32(first.x*second.x)+_f32(first.y*second.y))+_f32(first.z*second.z))

static func _f32(value: float) -> float:
	return Vector2(value,0.0).x

static func _all_finite(values: PackedFloat32Array) -> bool:
	for value in values:
		if not is_finite(value): return false
	return true
