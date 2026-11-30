extends RefCounted
# Data only. These are exactly the original resource_pool/scene_geometry loops,
# prepared once on asset workers. Raw NWN geometry remains authoritative for
# skin/collision consumers. Main-thread ArrayMesh/Resource publication stays put.
const Polygon=preload("res://systems/native_data/polygon_hit.gd")
const Skins=preload("res://systems/native_data/skin_preparation.gd")
const REVISION:="mesh-upload-v2-colors"
static func colors(bytes: PackedByteArray,count: int) -> PackedColorArray:
	var result:=PackedColorArray()
	if bytes.is_empty() or bytes.size()!=count*4: return result
	result.resize(count)
	for index in count:
		var at:=index*4; result[index]=Color(bytes[at]/255.0,bytes[at+1]/255.0,bytes[at+2]/255.0,bytes[at+3]/255.0)
	return result
static func configured_enabled() -> bool: return not OS.get_cmdline_user_args().has("--mesh-preparation=main")
static func point(values: PackedFloat32Array,index: int) -> Vector3: return Vector3(values[index*3],values[index*3+2],-values[index*3+1])
static func _valid_vertex_upload(upload: Dictionary, count: int) -> bool:
	return upload.get("positions") is PackedVector3Array and upload.positions.size()==count \
		and upload.get("normals") is PackedVector3Array and upload.normals.size()==count \
		and upload.get("source_bounds") is AABB and upload.get("pick_bounds") is AABB

static func repair_saved_vertices(model: Dictionary) -> bool:
	for node: Dictionary in model.get("nodes",[]):
		var mesh: Dictionary=node.get("mesh",{})
		var prepared: Variant=mesh.get("native_upload")
		if prepared==null or (prepared is Dictionary and _valid_vertex_upload(prepared,mesh.vertices.size()/3)):
			continue
		var rebuilt:=prepare(mesh)
		if not str(rebuilt.error).is_empty():
			return false
		# This model has no upload packet when either original stream is empty.
		if rebuilt.get("empty",false):mesh.erase("native_upload")
		else:mesh.native_upload=rebuilt
	return true

static func prepare(data: Dictionary, native_vertices: bool=false) -> Dictionary:
	var vertices: PackedFloat32Array=data.vertices; var source_indices: PackedInt32Array=data.indices
	if vertices.size()%3!=0 or source_indices.size()%3!=0: return {"error":"Invalid native mesh stream lengths"}
	if vertices.is_empty() or source_indices.is_empty(): return {"error":"","empty":true}
	var count:=vertices.size()/3; var positions:=PackedVector3Array(); var normals:=PackedVector3Array(); var uv:=PackedVector2Array()
	var authored_colors: PackedByteArray=data.get("vertex_colors",PackedByteArray())
	if not authored_colors.is_empty() and authored_colors.size()!=count*4: return {"error":"Native vertex color count does not match geometry"}
	var authored_normals: PackedFloat32Array=data.normals; var authored_uv: PackedFloat32Array=data.uv[0] if not data.uv.is_empty() else PackedFloat32Array()
	if not authored_normals.is_empty() and authored_normals.size()!=vertices.size(): return {"error":"Native normal count does not match geometry"}
	if not authored_uv.is_empty() and authored_uv.size()!=count*2: return {"error":"Native UV count does not match geometry"}
	var source_bounds:=AABB(); var pick_bounds:=AABB()
	var upload: Dictionary={}
	if native_vertices and not authored_normals.is_empty():
		upload=ClassDB.class_call_static(&"NwnParticleKernel",&"mesh_vertex_upload",
			vertices.to_byte_array(),authored_normals.to_byte_array())
	var compiled_vertices:=_valid_vertex_upload(upload,count)
	if not compiled_vertices:
		positions.resize(count); normals.resize(count); uv.resize(count)
		for vertex in count:
			positions[vertex]=point(vertices,vertex)
			if not authored_normals.is_empty(): normals[vertex]=point(authored_normals,vertex)
			if not authored_uv.is_empty(): uv[vertex]=Vector2(authored_uv[vertex*2],authored_uv[vertex*2+1])
			var p:=Vector3(vertices[vertex*3],vertices[vertex*3+1],vertices[vertex*3+2])
			source_bounds=source_bounds.expand(p) if vertex>0 else AABB(p,Vector3.ZERO)
			pick_bounds=pick_bounds.expand(positions[vertex]) if vertex>0 else AABB(positions[vertex],Vector3.ZERO)
	else:
		positions=upload.positions
		normals=upload.normals
		source_bounds=upload.source_bounds
		pick_bounds=upload.pick_bounds
		if authored_uv.is_empty(): uv.resize(count)
		else: uv=authored_uv.to_byte_array().to_vector2_array()
	var indices:=source_indices.duplicate()
	for face in range(0,indices.size(),3):
		var a:=int(source_indices[face]); var b:=int(source_indices[face+1]); var c:=int(source_indices[face+2])
		if mini(a,mini(b,c))<0 or maxi(a,maxi(b,c))>=count: return {"error":"Native triangle exceeds vertices"}
		indices[face+1]=c; indices[face+2]=b
		if authored_normals.is_empty():
			var normal:=(positions[b]-positions[a]).cross(positions[c]-positions[a]); normals[a]+=normal; normals[b]+=normal; normals[c]+=normal
	if authored_normals.is_empty():
		for vertex in count: normals[vertex]=normals[vertex].normalized()
	# Native collision order/planes are independent of optimized draw indices.
	var collision: PackedInt32Array=data.get("collision_indices",source_indices); var planes: PackedFloat32Array=data.get("native_planes",PackedFloat32Array())
	if collision.size()%3!=0: return {"error":"Invalid native collision stream lengths"}
	if planes.is_empty():
		for face in range(0,collision.size(),3):
			var physical: Array=[]
			for corner in 3:
				var index:=int(collision[face+corner])*3
				if index<0 or index>vertices.size()-3: return {"error":"Native collision triangle exceeds vertices"}
				physical.append([vertices[index],vertices[index+1],vertices[index+2]])
			var p:=Polygon.plane(physical); planes.append_array(PackedFloat32Array([p.normal[0],p.normal[1],p.normal[2],p.constant]))
	source_bounds=source_bounds.grow(maxf(1.0,maxf(source_bounds.position.abs().length(),source_bounds.end.abs().length()))*0.000003814697265625)
	var result:={"error":"","revision":REVISION,"positions":positions,"normals":normals,"uv":uv,"colors":colors(authored_colors,count),"indices":indices,"pick_bounds":pick_bounds,"source_bounds":source_bounds,"planes":planes}
	if compiled_vertices: result.compiled_vertices=true
	return result
static func model(value: Dictionary,prepare_skins: bool=false,native_vertices: bool=false) -> Dictionary:
	var began:=Time.get_ticks_usec(); var meshes:=0; var vertices:=0; var faces:=0
	var skins:=0; var skin_vertices:=0; var skin_ms:=0.0; var skin_fallbacks: Array=[]
	var compiled_meshes:=0
	for node in value.nodes:
		if node.mesh.is_empty(): continue
		var prepared:=prepare(node.mesh,native_vertices)
		if not str(prepared.error).is_empty(): return {"error":prepared.error,"mesh_ms":(Time.get_ticks_usec()-began)/1000.0}
		if prepared.get("empty",false): continue
		if prepared.erase("compiled_vertices"): compiled_meshes+=1
		node.mesh.native_upload=prepared; meshes+=1; vertices+=prepared.positions.size(); faces+=prepared.indices.size()/3
		if prepare_skins and node.has("skin") and node.mesh.get("render",false):
			var skin_began:=Time.get_ticks_usec(); var cooked:=Skins.prepare(node); skin_ms+=(Time.get_ticks_usec()-skin_began)/1000.0
			if str(cooked.error).is_empty(): node.skin.native_upload=cooked; skins+=1; skin_vertices+=cooked.positions.size()
			else: skin_fallbacks.append(str(cooked.error)) # Preserve the original runtime validation/failure scope.
	return {"error":"","mesh_ms":(Time.get_ticks_usec()-began)/1000.0,"meshes":meshes,"compiled_vertex_meshes":compiled_meshes,"vertices":vertices,"faces":faces,"skins":skins,"skin_vertices":skin_vertices,"skin_ms":skin_ms,"skin_fallbacks":skin_fallbacks,"thread":OS.get_thread_caller_id()}
