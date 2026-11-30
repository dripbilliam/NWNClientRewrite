extends RefCounted

const Recipe:=preload("res://systems/native_data/programmed_material_recipe.gd")
const Cache:=preload("res://systems/native_data/prepared_cache.gd")
const Tangent:=preload("res://systems/native_render/native_stock_tangent_basis.gd")
const Reflection:=preload("res://systems/native_render/native_stock_reflection_quality.gd")
const REVISION:="stock-nm-direct-rigid-2"
const PROGRAM:="vslit_nm/fslit_nm"
const COMBINED_PROGRAM:="vslit_sm_nm/fslit_sm_nm"

static func prepare(reader,model: Dictionary,raw_model: PackedByteArray,textures: Dictionary,raster_reader: Callable) -> Dictionary:
	if not model.get("animations",[]).is_empty(): return model
	if raw_model.size()<12 or raw_model.decode_u32(0)!=0: return model
	var parts: Array=model.nodes
	var prepared: Dictionary={}
	var identity_by_part: Dictionary={}
	var sources: Dictionary={}
	for index in parts.size():
		var part: Dictionary=parts[index]
		var mesh: Dictionary=part.mesh
		if part.flags!=33 or not mesh.get("render",false) or mesh.get("transparency_hint",false) or part.alpha!=1.0: continue
		if mesh.get("native_tilefade",-1)!=0 or mesh.get("native_bounds_source")!="binary_mdl_header": continue
		var textures_in_mesh: Array=mesh.get("textures",[])
		var bitmap: String=mesh.get("material_bitmap","")
		var named_material: String=mesh.get("material_name","")
		if textures_in_mesh.size()!=1 or str(textures_in_mesh[0]).to_lower()!=bitmap or (not named_material.is_empty() and named_material!=bitmap): continue
		var primary: Dictionary=textures.get(bitmap,{})
		var format: String=primary.get("value",{}).get("format","")
		var reflected: Dictionary=primary.get("stock_vertex_reflection_source",{})
		var plain: bool=primary.get("stock_vertex_txi_absent","")==bitmap and format=="dxt1_rgb"
		var combined: bool=reflected.get("bitmap","")==bitmap and format in ["dxt1_rgba","dxt3","dxt5","rgba8"]
		if not (plain or combined):continue
		if not sources.has(bitmap):
			sources[bitmap]=_resolve(reader,bitmap,primary,reflected if combined else {},raster_reader)
		var material: Dictionary=sources[bitmap]
		if material.is_empty(): continue
		if not _companion_records_match(material.rasters,textures): continue
		var native_hint: int=mesh.get("static_light_hint",0)
		var hint: int=material.hint if native_hint==0 else native_hint
		# The binary decoder retains this absolute position from the exact
		# original header. Only the single original index group is supported.
		var mesh_header: int=mesh.native_bounds_offset-0x14
		if mesh_header<12 or mesh_header+437>raw_model.size(): continue
		var draw_groups:=raw_model.decode_u32(mesh_header+420)
		var primitive:=raw_model.decode_u8(mesh_header+436)
		var tangent:=Tangent.bake_rigid(part,hint,primitive,draw_groups)
		if tangent.is_empty(): continue
		var source: Dictionary=material.binding.merged({"hint":hint,"draw_groups":draw_groups,"primitive":primitive})
		if prepared.is_empty():
			prepared=model.duplicate()
			prepared.nodes=parts.duplicate()
		var owned:=part.duplicate()
		owned.stock_normal_quality=source
		owned.stock_normal_tangent=tangent
		prepared.nodes[index]=owned
		identity_by_part[index]=source
		textures.merge(material.rasters)
	if prepared.is_empty(): return model
	prepared.stock_normal_quality_parts=identity_by_part
	return prepared

static func _companion_records_match(rasters: Dictionary,textures: Dictionary) -> bool:
	for name in rasters:
		var previous: Dictionary=textures.get(name,{})
		if not previous.is_empty() and previous.get("sha256")!=rasters[name].sha256: return false
	return true

static func _resolve(reader,bitmap: String,primary: Dictionary,reflected: Dictionary,raster_reader: Callable) -> Dictionary:
	if not reader.has_resource(bitmap,2072): return {}
	var previous_failure: String=reader.failure
	var raw: PackedByteArray=reader.get_resource(bitmap,2072)
	var rejected: bool=not reader.failure.is_empty()
	reader.failure=previous_failure
	if rejected or not _known_fields(raw): return {}
	var recipe:=Recipe.parse(raw.get_string_from_ascii().replace("\r","\n"))
	var normal: String=recipe.textures.get(1,"")
	if recipe.render_hint!=2 or recipe.textures.get(0)!=bitmap or normal.is_empty() or normal in ["null",bitmap]: return {}
	if not Reflection.valid_resref(normal): return {}
	var raster: Dictionary=raster_reader.call(normal)
	if not _ordinary_raster(raster): return {}
	var binding:={"program":PROGRAM,"bitmap":bitmap,"bitmap_sha256":primary.sha256,"material_sha256":Cache.digest(raw),"normal":normal,"normal_sha256":raster.sha256}
	var rasters:={normal:raster}
	if not reflected.is_empty():
		var environment: String=reflected.companion
		# Bitmap TXI supplies the environment independently of MTR slots.
		var reflection_raster: Dictionary=raster if environment==normal else raster_reader.call(environment)
		if not _ordinary_raster(reflection_raster): return {}
		binding.merge({"program":COMBINED_PROGRAM,"reflection":environment,"reflection_sha256":reflection_raster.sha256,"txi_sha256":reflected.txi_sha256},true)
		rasters[environment]=reflection_raster
	return {"hint":recipe.render_hint,"rasters":rasters,"binding":binding}

static func _ordinary_raster(record: Dictionary) -> bool:
	return not record.is_empty() and not record.get("cube",false) and record.get("error","").is_empty() and record.has("sha256") and record.get("value",{}).get("format") in ["rgba8","dxt1_rgb","dxt1_rgba","dxt3","dxt5"]

static func _known_fields(data: PackedByteArray) -> bool:
	var fields: Dictionary={}
	for row in data.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var line:=row.strip_edges().to_lower()
		if line.is_empty() or line.begins_with("#"): continue
		var words:=line.replace("\t"," ").split(" ",false)
		if words.size()!=2 or words[0] not in ["renderhint","texture0","texture1"] or fields.has(words[0]): return false
		fields[words[0]]=true
	return fields.size()==3

