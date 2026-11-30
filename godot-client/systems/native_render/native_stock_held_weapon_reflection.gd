extends RefCounted
# Stock named environment maps make the ordinary held Gob opaque. Retain
# the precise source pair for this tested, private rigid-item cohort.
const WORLD_SCOPE := &"stock_legacy_held_weapon_source_scope"
const SOURCE := "stock_held_weapon_reflection_v1"
const Shape := preload("res://systems/native_render/native_stock_reflection_quality.gd")

static func bind_world(world: Node3D) -> bool:
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation<0:return false
	if world.get_meta(WORLD_SCOPE,-1)==world.generation:return true
	if not Shape.source_supported(world.catalog):return false
	world.set_meta(WORLD_SCOPE,world.generation)
	return true

static func request(pool, piece: Dictionary) -> bool:
	if pool.publication_world==null or not pool.native_standard or not pool.native_lighting or not pool.native_surface_output:
		return false
	var world: Node3D=pool.publication_world.get_ref()
	var visual: Dictionary=piece.get("equipmentVisual",{})
	return is_instance_valid(world) and not world.closed and not world.retiring and world.get_meta(WORLD_SCOPE,-1)==world.generation \
		and piece.get("equipmentSlot",0)==16 and piece.get("attachment","")=="pq" and piece.get("anchor","")=="rhand" \
		and visual.get("modelType",-1)==0 and visual.get("itemFlag2a8",-1)==0 and not piece.has("paletteColors")

static func bitmap(part: Dictionary) -> String:
	var mesh: Dictionary=part.mesh
	if part.get("flags",0)!=33 or part.get("alpha",0.0)!=1.0 or mesh.get("transparency_hint",false) or mesh.get("static_light_hint",0)!=0 \
		or str(mesh.get("material_name","")).to_lower() not in ["","null"]:
		return ""
	var names: Array=mesh.get("textures",[])
	var primary:=str(names[0]).to_lower() if not names.is_empty() else ""
	if primary in ["","null"] or str(mesh.get("material_bitmap","")).to_lower()!=primary: return ""
	for index in range(1,names.size()):
		if str(names[index]).to_lower() not in ["","null"]: return ""
	return primary

static func bind(name: String, raster: Dictionary, companion: Dictionary) -> Dictionary:
	var authored: Dictionary=raster.get("stock_vertex_reflection_source",{})
	var value: Dictionary=raster.get("value",{})
	var map_value: Dictionary=companion.get("value",{})
	if authored.is_empty() or authored.get("bitmap")!=name or not Shape.valid_resref(authored.get("companion","")) \
		or value.get("type")!=3 or value.get("format")!="rgba8" or not raster.get("stock_environment_txi",false) \
		or raster.get("reflection_alpha",false) or companion.is_empty() or companion.get("cube",false) \
		or map_value.get("type") not in [3,2033] or str(companion.get("sha256","")).is_empty() or not str(companion.get("error","")).is_empty():
		return {}
	var bound:=raster.duplicate()
	bound.reflection_alpha=true
	bound.reflection_map=companion
	bound.stock_held_reflection={"bitmap":name,"texture":raster.sha256,"txi":authored.txi_sha256,
		"companion":authored.companion,"companion_sha256":companion.sha256}
	return bound

const PART_SOURCE := &"stock_legacy_held_weapon_part_source"

static func material_supported(material: ShaderMaterial) -> bool:
	return material!=null and material.native_surface_output and not material.uses_godot_surface() \
		and not material.stock_keyhole_terrain and material.garment_blend.is_empty() \
		and material._stock_normal.is_empty() and material._stock_vertex_light.is_empty() \
		and material.reflection_alpha and material.named_reflection() \
		and material.reflection_texture is Texture2D and material.albedo_texture!=null \
		and material.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED

static func stamp(world: Node3D, mesh: MeshInstance3D, raster: Dictionary, model: int, piece: Dictionary, rig_part: int, flags: Variant) -> void:
	if world.get_meta(WORLD_SCOPE,-1)!=world.generation or piece.get("equipmentSlot",0)!=16 \
		or piece.get("attachment","")!="pq" or piece.get("anchor","")!="rhand" or rig_part<0 \
		or not flags is int or flags<0 or flags>255:return
	var companion: Dictionary=raster.stock_held_reflection
	if companion.get("texture")!=raster.get("sha256") or companion.get("companion_sha256")!=raster.get("reflection_map",{}).get("sha256"):
		return
	var material:=mesh.material_override as ShaderMaterial
	if not material_supported(material):return
	var endpoint: Resource=material.actor_alpha_endpoint
	if endpoint==null or endpoint.closed or endpoint.mesh_id!=mesh.get_instance_id():return
	var facts:={"world":world.get_instance_id(),"generation":world.generation,"model":model,"flags":flags,"rig_part":rig_part,
		"material":material.get_instance_id(),"base":material.albedo_texture.get_instance_id(),"environment":material.reflection_texture.get_instance_id()}
	facts.make_read_only()
	mesh.set_meta(PART_SOURCE,facts)

static func part_source(world: Node3D, actor: Node3D, mesh: MeshInstance3D) -> Dictionary:
	var facts: Dictionary=mesh.get_meta(PART_SOURCE,{})
	if not facts.is_read_only() or world.get_meta(WORLD_SCOPE,-1)!=world.generation or facts.generation!=world.generation \
		or facts.world!=world.get_instance_id() or facts.model!=mesh.get_meta("native_source_model_index",-1) \
		or actor.actor_alpha==null or actor.actor_alpha.closed:return {}
	var material:=mesh.material_override as ShaderMaterial
	if not material_supported(material) or material.get_instance_id()!=facts.material \
		or material.albedo_texture.get_instance_id()!=facts.base or material.reflection_texture.get_instance_id()!=facts.environment \
		or material.actor_alpha_context!=actor.actor_alpha.models.get(facts.model):return {}
	var endpoint: Resource=material.actor_alpha_endpoint
	return facts if endpoint!=null and not endpoint.closed and endpoint.mesh_id==mesh.get_instance_id() else {}

static func parts(world: Node3D, actor: Node3D) -> Array[MeshInstance3D]:
	var held: Array[MeshInstance3D]=[]
	if world.get_meta(WORLD_SCOPE,-1)!=world.generation or actor.retired or actor.use_skeleton or actor.rigs==null \
		or actor.equipment_models.size()!=1 or actor.equipment_models.get(16,[]).size()!=1:
		return held
	var slot: Array=actor.equipment_models[16]
	var rig: Dictionary=actor.rigs.entities.get(actor.object_id,{})
	var anchors: Array=rig.get("attachments",[])
	if anchors.size()!=1 or anchors[0].has("external_anchor") or anchors[0].anchor!=actor.impact_lookup.get("rhand",-1):return held
	var last:=-1
	var flags:=-1
	for mesh: MeshInstance3D in actor.meshes:
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return []
		if mesh.get_meta("native_source_model_index",-1)!=slot[0]: continue
		var facts:=part_source(world,actor,mesh)
		if facts.is_empty() or int(facts.rig_part)<=last or (flags>=0 and int(facts.flags)!=flags):return []
		last=facts.rig_part
		flags=facts.flags
		held.append(mesh)
	return held

static func legacy_surface_shader(code: String, filter: String) -> String:
	const HEADER := "varying vec3 stock_vertex_light;"
	const VERTEX := "stock_vertex_light=clamp(total,vec3(0.0),vec3(1.0));"
	const FRAGMENT := "vec3 result=texel.rgb*stock_vertex_light;"
	if code.count(HEADER)!=1 or code.count(VERTEX)!=1 or code.count(FRAGMENT)!=1: return ""
	# Original vslit_sm/fslit_sm with fragment lighting and gamma disabled.
	# Keep the raw first-full packet, target, planar fog and final Gamma paths.
	return code.replace(HEADER, HEADER+"\nuniform sampler2D native_reflection_map : %s,repeat_disable;\nvarying vec2 stock_held_environment_uv;"%filter) \
		.replace(VERTEX, VERTEX+"""
 vec2 reflected=normal_view.xy/(1.0+abs(normal_view.z));
 reflected+=0.5*(view_position.xy/(-view_position.z+0.2));
 stock_held_environment_uv=0.5*reflected+vec2(0.5,0.25);""") \
		.replace(FRAGMENT,"""vec3 reflected=texture(native_reflection_map,stock_held_environment_uv,0.0).rgb;
 vec3 result=mix(texel.rgb,reflected,1.0-texel.a)*stock_vertex_light;""")
