extends RefCounted
# The actor material clone and its live animation endpoint are installed
# together. Keep that binding intact while changing its texture reference.
const Native=preload("res://systems/native_render/native_model_material.gd")
const Sampler=preload("res://systems/native_render/native_texture_anisotropy.gd")
const Shadows=preload("res://systems/native_render/actor_shadow_mesh.gd")

static func sampler(material: Material) -> int:
	return int(material.texture_filter) if material is StandardMaterial3D else int(material.filter_mode)

static func apply_binding(material: Material,texture: Texture2D,filter: int) -> void:
	if material is StandardMaterial3D:
		material.texture_filter=filter
	else:
		material.filter_mode=filter
	material.albedo_texture=texture

static func culling(material: Material) -> int:
	if material is StandardMaterial3D: return int(material.cull_mode)
	return BaseMaterial3D.CULL_DISABLED if material.programmed_two_sided else BaseMaterial3D.CULL_BACK

static func apply_culling(mesh: MeshInstance3D,material: Material,value: int) -> void:
	if culling(material)==value: return
	if material is StandardMaterial3D:
		material.cull_mode=value
	else:
		material.programmed_two_sided=(value==BaseMaterial3D.CULL_DISABLED)
	Shadows.invalidate(mesh)

static func owned_material(mesh: MeshInstance3D) -> Material:
	if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return null
	var material:=mesh.material_override
	if not (material is StandardMaterial3D or material is Native) or not material.has_method("publish_actor_part_pose"): return null
	var endpoint: Resource=material.actor_alpha_endpoint
	return material if is_instance_valid(endpoint) and endpoint.mesh_id==mesh.get_instance_id() and not endpoint.closed else null

static func replace(actor: Node3D,pool,record: Dictionary,saved: Dictionary) -> bool:
	if not is_instance_valid(actor) or actor.get("retired")==true or not actor.has_method("renderer_alpha_model_indices"): return false
	var model_scope: Array=actor.renderer_alpha_model_indices()
	var receivers: Array=[]
	for mesh: MeshInstance3D in actor.meshes:
		if not is_instance_valid(mesh) or mesh.is_queued_for_deletion(): return false
		if not model_scope.has(int(mesh.get_meta("native_source_model_index",-1))): continue
		var material:=owned_material(mesh)
		if material==null: return false
		receivers.append({"mesh":mesh,"material":material})
	if receivers.is_empty(): return true
	var raster: Dictionary=record.raster
	var texture: Texture2D
	if not raster.is_empty():
		texture=pool.texture(raster)
		if texture==null: return false
	var filter:=Sampler.filter_for_raster(pool.texture_filter,raster)
	var shared:=bool(record.get("shared_material",false))
	for target: Dictionary in receivers:
		var mesh: MeshInstance3D=target.mesh
		var material: Material=target.material
		if owned_material(mesh)!=material: return false
		var id:=mesh.get_instance_id()
		if not saved.has(id):
			saved[id]={"mesh":weakref(mesh),"texture":material.albedo_texture,"filter":sampler(material),"cull":culling(material),"shared_primary":false}
		var baseline: Dictionary=saved[id]
		if shared:
			# A named SharedMaterial refreshes the same Material. Its own
			# slot0 outranks the saved ordinary primary texture when present.
			baseline.shared_primary=texture!=null
			var two_sided: bool=record.recipe.twosided
			apply_culling(mesh,material,BaseMaterial3D.CULL_DISABLED if two_sided else BaseMaterial3D.CULL_BACK)
			if baseline.shared_primary: apply_binding(material,texture,filter)
			else: apply_binding(material,baseline.texture,int(baseline.filter))
		elif not baseline.shared_primary and baseline.texture!=null:
			# The direct texture fallback changes only the ordinary slot.
			# An earlier shared binding still supplies the active slot0.
			# Stock ReplaceTexture exits when the ordinary reference is absent.
			apply_binding(material,texture,filter)
	return true

static func restore(saved: Dictionary) -> void:
	for row: Dictionary in saved.values():
		var mesh: MeshInstance3D=row.mesh.get_ref()
		var material:=owned_material(mesh)
		if material!=null:
			apply_culling(mesh,material,int(row.cull))
			apply_binding(material,row.texture,row.filter)
	saved.clear()
