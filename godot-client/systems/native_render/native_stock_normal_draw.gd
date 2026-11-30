extends RefCounted

const Source:=preload("res://systems/native_data/native_stock_normal_material_source.gd")
const Cache:=preload("res://systems/native_data/prepared_cache.gd")
const GEOMETRY_REVISION:="stock-rigid-mapped-frame-2"
const ARRAY_FORMAT:=(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
const COMMON_HASHES:={
	"inc_material":"e6b53caa87429237c32b37606b956f3b6fc20eeff69ddedd35a3128c0a3992ac",
	"inc_envmap":"c63fad7bb9734cd566ff0923e30ebefbd36608dc39aef0610e1e21d0449da107",
	"inc_uniforms":"96f733ec07f010453066e63eb47b474329aa7804e9966d472c4b3bc3c81e98a6",
}
const PROGRAM_HASHES:={
	Source.PROGRAM:{
		"vslit_nm":"8b2ed4ffbe2ab19f5ec0795422d3e5c87d90a86a5f02a58e4c5e102ac82d8fa7",
		"fslit_nm":"08c88af8a8fddf0a3bf687f324f9b57d3eb47ba9fa8586686f44c748927931b0",
	},
	Source.COMBINED_PROGRAM:{
		"vslit_sm_nm":"123706a6d538efcb132fb755051d5b0cf11196ce471b961612cbc1202df99f4b",
		"fslit_sm_nm":"953caa82d1f59b60bb71f68c9530c2901c1d3ecf1390a15ca2634da657c73475",
	},
}
const VERTEX:="""
	nwn_stock_normal_view=mat3(MODELVIEW_MATRIX)*CUSTOM1.xyz;
	nwn_stock_tangent_view=vec4(mat3(MODELVIEW_MATRIX)*CUSTOM0.xyz,CUSTOM0.w);
"""
const FRAGMENT:="""
	nwn_stock_surface_normal=normalize(nwn_stock_normal_view);
	NORMAL=nwn_stock_map_normal(UV,nwn_stock_surface_normal);
"""

static func source_supported(catalog,program: String=Source.PROGRAM) -> bool:
	return _hashes_match(catalog,COMMON_HASHES) and _hashes_match(catalog,PROGRAM_HASHES.get(program,{}))

static func supported_programs(catalog) -> Dictionary:
	if not _hashes_match(catalog,COMMON_HASHES):return {}
	var result: Dictionary={}
	for program in PROGRAM_HASHES:
		result[program]=_hashes_match(catalog,PROGRAM_HASHES[program])
	return result

static func _hashes_match(catalog,hashes: Dictionary) -> bool:
	if hashes.is_empty():return false
	for name in hashes:
		if Cache.digest(catalog.get_resource(name,2069))!=hashes[name]: return false
	return true

static func source_matches(binding: Dictionary,primary: Dictionary,normal: Dictionary,reflection: Dictionary={}) -> bool:
	if primary.is_empty() or primary.get("sha256")!=binding.get("bitmap_sha256") or normal.is_empty() or normal.get("sha256")!=binding.get("normal_sha256"):return false
	if binding.get("program")==Source.PROGRAM:
		return primary.get("stock_vertex_txi_absent")==binding.get("bitmap") and reflection.is_empty()
	if binding.get("program")!=Source.COMBINED_PROGRAM or reflection.is_empty() or reflection.get("sha256")!=binding.get("reflection_sha256"):return false
	var authored: Dictionary=primary.get("stock_vertex_reflection_source",{})
	return not authored.is_empty() and authored.bitmap==binding.get("bitmap") and authored.companion==binding.get("reflection") and authored.txi_sha256==binding.get("txi_sha256")

static func prepare_arrays(arrays: Array,source_indices: PackedInt32Array,basis: Dictionary) -> Array:
	var original: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var source_map: PackedInt32Array=basis.get("source_indices",PackedInt32Array())
	var triangles: PackedInt32Array=basis.get("indices",PackedInt32Array())
	var tangents: PackedFloat32Array=basis.get("tangents",PackedFloat32Array())
	if source_map.size()<original.size() or source_map.size()*4!=tangents.size() or triangles.size()!=source_indices.size(): return []
	for i in source_map.size():
		var origin:=source_map[i]
		if origin<0 or origin>=original.size() or (i<original.size() and origin!=i): return []
	for i in triangles.size():
		if triangles[i]<0 or triangles[i]>=source_map.size() or source_map[triangles[i]]!=source_indices[i]: return []
	var draw:=arrays.duplicate()
	if source_map.size()!=original.size():
		for channel in [Mesh.ARRAY_VERTEX,Mesh.ARRAY_NORMAL,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2,Mesh.ARRAY_COLOR]:
			if arrays[channel]==null: continue
			var mapped: Variant=arrays[channel].duplicate()
			for i in range(original.size(),source_map.size()): mapped.append(arrays[channel][source_map[i]])
			draw[channel]=mapped
		var indices:=triangles.duplicate()
		for face in range(0,indices.size(),3):
			indices[face+1]=triangles[face+2]
			indices[face+2]=triangles[face+1]
		draw[Mesh.ARRAY_INDEX]=indices
	var normals: PackedVector3Array=draw[Mesh.ARRAY_NORMAL]
	if normals.size()!=source_map.size(): return []
	var transformed:=PackedFloat32Array()
	transformed.resize(tangents.size())
	var raw_normals:=PackedFloat32Array()
	raw_normals.resize(normals.size()*3)
	for i in source_map.size():
		var at:=i*4
		var xyz:=Vector3(tangents[at],tangents[at+2],-tangents[at+1])
		var normal:=normals[i]
		if not xyz.is_finite() or not normal.is_finite() or tangents[at+3] not in [-1.0,1.0]: return []
		transformed[at]=xyz.x
		transformed[at+1]=xyz.y
		transformed[at+2]=xyz.z
		transformed[at+3]=tangents[at+3]
		raw_normals[i*3]=normal.x
		raw_normals[i*3+1]=normal.y
		raw_normals[i*3+2]=normal.z
	draw[Mesh.ARRAY_TANGENT]=transformed
	# Stock interpolates float normals, tangents and handedness. Godot's
	# built-in octahedral frame can move a perpendicular light across zero.
	draw[Mesh.ARRAY_CUSTOM0]=transformed
	draw[Mesh.ARRAY_CUSTOM1]=raw_normals
	return draw

static func shader_code(filtering: String) -> String:
	return """
uniform sampler2D nwn_stock_normal_slot1 : repeat_enable,%s;
varying vec3 nwn_stock_normal_view;
varying vec4 nwn_stock_tangent_view;
varying vec3 nwn_stock_surface_normal;
vec3 nwn_stock_map_normal(vec2 uv,vec3 surface_normal){
	vec3 tangent=normalize(nwn_stock_tangent_view.xyz);
	vec3 bitangent=cross(surface_normal,tangent)*(2.0*step(0.0,nwn_stock_tangent_view.w)-1.0);
	vec2 normal_xy=texture(nwn_stock_normal_slot1,uv).rg*2.0-1.0;
	float normal_z=sqrt(max(1.0-dot(normal_xy,normal_xy),0.0));
	return mat3(tangent,bitangent,surface_normal)*vec3(normal_xy,normal_z);
}
""" % filtering
