extends RefCounted

const Early := preload("res://systems/native_render/native_stock_legacy_vertex_light.gd")
const Fog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
const Held := preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const Target := preload("res://systems/native_render/native_target_preview_shader.gd")
const WORLD_SCOPE := &"stock_legacy_actor_source_scope"
const PART_SOURCE := &"stock_legacy_actor_lighting_source"
const MODULAR_WORLD_SCOPE := &"stock_legacy_modular_actor_source_scope"
const MODULAR_PART_SOURCE := &"stock_legacy_modular_actor_part_source"
const MODULAR_DRAW_FRAME := &"stock_legacy_modular_actor_draw_frame"
const DYNAMIC_ALPHA_BUCKET := 3

static func stamp(pool, mesh: MeshInstance3D, row: Dictionary, raster: Dictionary, model_index: int,
		piece: Dictionary={}, rig_part: int=-1, model_flags: Variant=null) -> void:
	if model_index<0 or (model_index>0 and not (piece.has("paletteColors") or raster.has("stock_held_reflection"))) or pool.publication_world==null:
		return
	var world: Node3D=pool.publication_world.get_ref()
	if not is_instance_valid(world) or world.closed or world.retiring or world.get_meta(WORLD_SCOPE,-1)!=world.generation:
		return
	if model_index>0:
		if raster.has("stock_held_reflection"):
			Held.stamp(world,mesh,raster,model_index,piece,rig_part,model_flags)
			return
		if rig_part>=0 and world.get_meta(MODULAR_WORLD_SCOPE,-1)==world.generation:
			_stamp_modular_player(world,mesh,row,raster,model_index,piece,rig_part)
		return
	var material:=mesh.material_override as ShaderMaterial
	if not configuration_supported(material) or not material.has_method("publish_actor_part_pose"):
		return
	var data: Dictionary=row.mesh
	if row.get("flags",0)!=33 or row.alpha!=1.0 or data.get("transparency_hint",false) \
		or data.get("static_light_hint",0)!=0 or str(data.get("material_name","")).to_lower() not in ["","null"]:
		return
	var textures: Array=data.textures
	var name := str(textures[0]).to_lower() if not textures.is_empty() else ""
	for index in range(1,textures.size()):
		if str(textures[index]).to_lower() not in ["","null"]: return
	if name not in ["","null"]:
		var data_raster: Dictionary=raster.get("value",{})
		if str(data.get("material_bitmap","")).to_lower()!=name or world.catalog.has_resource(name,2022) or world.catalog.has_resource(name,2072) \
			or material.albedo_texture==null or raster.get("reflection_alpha",false) or raster.has("stock_bumpy_shiny") \
			or data_raster.get("type")!=2033 or data_raster.get("stock_alpha_mean")!=1.0 or data_raster.get("format")!="dxt1_rgb":
			return
	elif material.albedo_texture!=null: return
	mesh.set_meta(PART_SOURCE, {"generation":world.generation,"world_id":world.get_instance_id(),
		"material":material.get_instance_id(),"texture":texture_identity(material)})

static func _stamp_modular_player(world: Node3D, mesh: MeshInstance3D, row: Dictionary, raster: Dictionary,
		model_index: int, piece: Dictionary, rig_part: int) -> void:
	# The head and CAPart slots 0–17 are appended to the primary Gob. The
	# robe, cloak, weapons and other attached Gobs have their own admission.
	var slot: int=piece.get("partIndex",-1)
	if piece.has("equipmentSlot") or piece.get("attachment","")=="pq" or str(piece.get("anchor","")).is_empty() \
		or not (slot>=0 and slot<18 or piece.get("nativeVisualScope")==254):
		return
	var material:=mesh.material_override as ShaderMaterial
	if material==null or not material.has_method("set_stock_legacy_actor_light") or not material.has_method("publish_actor_part_pose") \
		or not material.native_surface_output or material.uses_godot_surface() or material.reflection_alpha \
		or material.stock_keyhole_terrain or not material.garment_blend.is_empty() or not material._stock_normal.is_empty() \
		or not material._stock_vertex_light.is_empty() or material.albedo_texture==null \
		or material.transparency!=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		return
	var data: Dictionary=row.mesh
	var names: Array=data.get("textures",[])
	if row.get("flags")!=33 or row.get("alpha")!=1.0 or not data.get("render",false) \
		or data.get("transparency_hint",false) or data.get("static_light_hint",0)!=0 \
		or not row.get("garment_material",{}).is_empty() or str(data.get("material_name","")).to_lower() not in ["","null"] \
		or names.is_empty():
		return
	var bitmap:=str(names[0]).to_lower()
	if bitmap in ["","null"] or str(data.get("material_bitmap","")).to_lower()!=bitmap:
		return
	for index in range(1,names.size()):
		if str(names[index]).to_lower() not in ["","null"]: return
	var value: Dictionary=raster.get("value",{})
	# This is the Basic's classification scalar, independent of expanded
	# pixel alpha. The CPU PLT decoder does not store the scalar in its image.
	if value.get("type")!=6 or value.get("format")!="rgba8" or value.get("stock_alpha_mean",0.5)!=0.5 \
		or raster.get("palette_dependencies",[]).is_empty() or str(raster.get("source_sha256","")).is_empty() \
		or raster.get("reflection_alpha",false) or raster.has("stock_bumpy_shiny"):
		return
	var winner:=bitmap
	for candidate: String in piece.get("pltCandidates",[]):
		if world.catalog.has_resource(candidate,6):
			winner=candidate
			break
	if world.catalog.has_resource(bitmap,2022) or world.catalog.has_resource(bitmap,2072) \
		or (winner!=bitmap and (world.catalog.has_resource(winner,2022) or world.catalog.has_resource(winner,2072))):
		return
	var endpoint: Resource=material.actor_alpha_endpoint
	if endpoint==null or endpoint.closed or endpoint.mesh_id!=mesh.get_instance_id(): return
	var source:={"generation":world.generation,"world_id":world.get_instance_id(),"model_index":model_index,"rig_part":rig_part,
		"material":material.get_instance_id(),"texture":texture_identity(material),"palette":raster.source_sha256,
		"bucket":DYNAMIC_ALPHA_BUCKET}
	source.make_read_only()
	mesh.set_meta(MODULAR_PART_SOURCE,source)

static func texture_identity(material: ShaderMaterial) -> int:
	return material.albedo_texture.get_instance_id() if material.albedo_texture!=null else 0

static func configuration_supported(material: ShaderMaterial, modular: bool=false) -> bool:
	var scissor := BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if modular else BaseMaterial3D.TRANSPARENCY_DISABLED
	return material!=null and material.has_method("set_stock_legacy_actor_light") and material.native_surface_output \
		and not material.stock_keyhole_terrain and not material.uses_godot_surface() and not material.reflection_alpha \
		and material.garment_blend.is_empty() and material._stock_normal.is_empty() and material._stock_vertex_light.is_empty() \
		and material.transparency in [scissor,BaseMaterial3D.TRANSPARENCY_ALPHA]

static func modular_player_source(world: Node3D, actor: Node3D, mesh: MeshInstance3D) -> Dictionary:
	var source: Dictionary=mesh.get_meta(MODULAR_PART_SOURCE,{})
	if source.is_empty() or not source.is_read_only() or world.get_meta(MODULAR_WORLD_SCOPE,-1)!=world.generation \
		or source.generation!=world.generation or source.world_id!=world.get_instance_id() or source.bucket!=DYNAMIC_ALPHA_BUCKET \
		or source.model_index!=mesh.get_meta("native_source_model_index",-1) or actor.actor_alpha==null or actor.actor_alpha.closed:
		return {}
	var material:=mesh.material_override as ShaderMaterial
	if not configuration_supported(material,true) or material.get_instance_id()!=source.material \
		or texture_identity(material)!=source.texture or material.actor_alpha_context!=actor.actor_alpha.models.get(source.model_index):
		return {}
	var endpoint: Resource=material.actor_alpha_endpoint
	return source if endpoint!=null and not endpoint.closed and endpoint.mesh_id==mesh.get_instance_id() else {}

static func modular_player_parts(world: Node3D, actor: Node3D, held: Array[MeshInstance3D]=[]) -> Array[MeshInstance3D]:
	var ordered: Array[MeshInstance3D]=[]
	if world.get_meta(MODULAR_WORLD_SCOPE,-1)!=world.generation or not is_instance_valid(actor) or actor.retired \
		or world.instances.get(world.controlled_id)!=actor or world.desired.size()!=1 or world.instances.size()!=1 \
		or not actor.emitter_listeners.is_empty() or actor.reference_graphs.any(func(value):return value!=null):
		return ordered
	var sources := {}
	for mesh: MeshInstance3D in actor.meshes:
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return []
		if mesh in held: continue
		var source:=modular_player_source(world,actor,mesh)
		if source.is_empty() or sources.has(source.rig_part): return []
		sources[source.rig_part]=mesh
	# Gob::Append appends at the physical Part anchor. Reuse that published
	# parent/index tree once on adoption, so model build order cannot affect alpha.
	var children:={}
	for part: Dictionary in actor.impact_parts:
		if part.parent>=part.index: return []
		if not children.has(part.parent): children[part.parent]=[]
		children[part.parent].append(part.index)
	var pending: Array[int]=[-1]
	while not pending.is_empty():
		var index: int=pending.pop_back()
		if sources.has(index): ordered.append(sources[index])
		var branches: Array=children.get(index,[])
		for child in range(branches.size()-1,-1,-1): pending.append(branches[child])
	return ordered if ordered.size()==sources.size() else []

static func parts(world: Node3D, actor: Node3D) -> Array[ShaderMaterial]:
	var admission: Array[ShaderMaterial]=[]
	if not is_instance_valid(actor) or actor.retired or actor.actor_alpha==null or actor.actor_alpha.closed \
		or actor.actor_alpha.models.size()!=1 or actor.model_names.size()!=1:
		return admission
	for mesh: MeshInstance3D in actor.meshes:
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return []
		var material:=mesh.material_override as ShaderMaterial
		if not configuration_supported(material): return []
		var source: Dictionary=mesh.get_meta(PART_SOURCE,{})
		var endpoint: Resource=material.actor_alpha_endpoint
		if source.get("generation")!=world.generation or source.get("world_id")!=world.get_instance_id() \
			or source.get("material")!=material.get_instance_id() or source.get("texture")!=texture_identity(material) \
			or endpoint==null or endpoint.closed or endpoint.mesh_id!=mesh.get_instance_id() \
			or material.actor_alpha_context!=actor.actor_alpha.models.get(0): return []
		admission.append(material)
	return admission

static func shader_code(filter: String, cull: String, blend: bool, target: bool, environment_filter: String="") -> String:
	var modes := "unshaded,fog_disabled,"+cull
	if blend: modes+=",blend_mix,depth_draw_always"
	var target_source := ""
	var target_mix := ""
	if target:
		Target.ensure()
		target_source=Target.code()
		target_mix="result=mix(result,vec3(1.0),nwn_target_overlay((INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz));"
	var code := ("""
shader_type spatial;
render_mode %s;
uniform sampler2D native_texture : repeat_enable,%s;
uniform bool native_has_texture;
uniform vec3 native_ambient;
uniform vec3 native_diffuse;
uniform vec3 native_emission;
uniform bool native_emission_enabled;
uniform float native_alpha;
varying vec3 stock_vertex_light;
%s
float stock_actor_display_channel(float value){
 return value>0.0?pow(value,1.0/2.2):value;
}
vec3 stock_actor_display(vec3 value){
 return vec3(stock_actor_display_channel(value.r),stock_actor_display_channel(value.g),stock_actor_display_channel(value.b));
}
void vertex(){
 vec3 stock_material_ambient=stock_actor_display(native_ambient);
 vec3 stock_material_diffuse=stock_actor_display(native_diffuse);
 vec3 stock_material_emission=native_emission_enabled?stock_actor_display(native_emission):vec3(0.0);
 vec3 normal_world=mat3(MODEL_MATRIX)*NORMAL;
 stock_vertex_light=clamp(total,vec3(0.0),vec3(1.0));
}
void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,UV):vec4(1.0);
 %s
 vec3 result=texel.rgb*stock_vertex_light;
 %s
 ALBEDO=OUTPUT_IS_SRGB?result:sign(result)*pow(abs(result),vec3(2.2));
}
""" % [modes,filter,target_source,
		"float alpha=clamp(native_alpha,0.0,1.0)*texel.a;if(alpha<=0.2)discard;ALPHA=alpha;" if blend else "",
		target_mix]).strip_edges()
	# The ordinary dynamic Gob does not have the terrain Part's static color
	# pool. Use the same light equation and raw layout with its own phase.
	code=Early.surface_shader(code).replace("(diffuse+COLOR.rgb)","diffuse")
	if not environment_filter.is_empty():
		code=Held.legacy_surface_shader(code,environment_filter)
	return Fog.surface_shader(code) if not code.is_empty() else ""
