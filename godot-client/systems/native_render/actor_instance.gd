extends Node3D
signal equipment_colour_changed(slot: int,scope: int,rgb: Variant)
const MODEL_PLAN_META := &"native_creature_model_plan"
const ColourScopes=preload("res://systems/native_data/model_colour_scopes.gd")
const StockGobShadow=preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const StockAppendTree=preload("res://systems/native_render/native_stock_append_model_tree.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const SkinPreparation=preload("res://systems/native_data/skin_preparation.gd")
const NameplateAnchor=preload("res://systems/native_data/nameplate_anchor.gd")
const ShadowMesh=preload("res://systems/native_render/actor_shadow_mesh.gd")
const VisualCurve=preload("res://systems/native_data/visual_curve.gd")
var use_prepared_skins:=SkinPreparation.configured_enabled()
# Assemble original native model data into the existing Godot rig/skin owner.
# The adapter itself performs no JS export, GLB import or asset transfer.
const Rigs=preload("res://systems/model_rigs.gd")
const SkeletalRigs=preload("res://systems/native_render/skeletal_rigs.gd")
const PointLight=preload("res://systems/native_render/model_point_light.gd")
const ParticleEmitter=preload("res://systems/native_render/particle_emitter.gd")
const ModelReference=preload("res://systems/native_render/model_reference.gd")
const MeshProvenance=preload("res://systems/native_render/visibility/mesh_provenance.gd")
const StockDynamicParts=preload("res://systems/native_render/stock_second_story_dynamic_parts.gd")
const ReferenceGraph=preload("res://systems/native_render/reference_graph.gd")
const Keyhole=preload("res://systems/native_render/native_keyhole_shader.gd")
const ActorAlpha=preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")
var publishes_nameplate_height := true
# Explicit world-owner enrollment only. GUI/preview and ordinary actors retain
# their existing materials until the caller opts in before install().
var actor_alpha_enabled:=false
var stock_keyhole_geometry:=false
var stock_keyhole_owned_parts:=PackedByteArray()
var actor_alpha
var _renderer_disclosure_tween: Tween
var renderer_alpha_primary_models: Array[int]=[]
var failure:=""
var rigs
var object_id:=-1
var meshes: Array=[]
var model_names: Array=[]
var source_dependencies: Array=[]
var registry: Dictionary={"meshes_by_name":{}}
var retired:=false
var use_skeleton:=false
var reference_graphs: Array=[]
var emitter_listeners: Array=[]
var _install_activating:=false
var unattached_equipment: Array=[]
var unattached_appearance: Array = []
var impact_parts: Array=[]
var impact_lookup: Dictionary={}
var look_index := -1
var look_part := ""
var primary_resource_name := ""
var look_enabled := false
var look_arcs := Vector2.ZERO
var look_requested := false
var random_part_model: Dictionary={}
var equipment_models: Dictionary={}
var equipment_visuals: Dictionary={}
var equipment_colour_scopes: Dictionary={}
var body_model_scopes: Dictionary={}
var _visual_scale_input: Variant
var _visual_scale_source: Dictionary={}
var _visual_scale_curve: Dictionary={}
var _visual_base_scale:=Vector3.ONE
var _visual_scale:=1.0

# Called only after this lifetime passes the session's disclosure gate.
# Use the worker's resolved model and texture selections verbatim.
func admit_alloy(generation: int, id: int) -> String:
	var plan: Array = get_meta(MODEL_PLAN_META, [])
	if id != object_id or retired or plan.is_empty(): return "Missing native actor plan for " + str(id)
	_published_position = Vector3.INF
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"actor", generation, id)
	if not error.is_empty(): return error
	for piece: Dictionary in plan:
		error = ClassDB.class_call_static(&"NwnAlloy", &"piece", generation, id,
			piece.model, piece.anchor, float(piece.get("scale", 1.0)), int(piece.follow),
			piece.bitmap, int(piece.is_plt), str(piece.get("reflectionMap", "")))
		if not error.is_empty(): return error
		for slot: Dictionary in piece.item_slots:
			error = ClassDB.class_call_static(&"NwnAlloy", &"part_texture", generation, id,
				slot.node, slot.name, slot.bitmap, int(slot.is_plt))
			if not error.is_empty(): return error
		if not piece.has("paletteColors"): continue
		var c: Array = piece.paletteColors
		if c.size() != 10: return "Expected ten palette colors for " + str(piece.model)
		error = ClassDB.class_call_static(&"NwnAlloy", &"dye", generation, id, int(piece.get("metalPalette", "") == "pal_armor01"),
			int(c[0]), int(c[1]), int(c[2]), int(c[3]), int(c[4]), int(c[5]), int(c[6]), int(c[7]), int(c[8]), int(c[9]))
		if not error.is_empty(): return error
	return ""

var _published_position := Vector3.INF
var _published_facing := Vector3.INF
var _published_scale := -1.0
var _published_opacity := -1.0

func publish_alloy_pose(generation: int, movement: Dictionary) -> String:
	# The motion owner already holds NWN world coordinates. Never round-trip
	# them through the Godot scene transform.
	var point: Vector3 = movement.render
	var facing: Vector3 = movement.orientation
	var opacity := renderer_disclosure_opacity()
	if point == _published_position and facing == _published_facing and _visual_scale == _published_scale and opacity == _published_opacity:
		return ""
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"actor_pose", generation, object_id,
		point.x, point.y, point.z, -atan2(facing.x, facing.y), _visual_scale, opacity)
	if error.is_empty():
		_published_position = point
		_published_facing = facing
		_published_scale = _visual_scale
		_published_opacity = opacity
	return error

func renderer_visual_scale() -> float:
	return _visual_scale

func sync_creature_visual_scale(input: Variant,world_timer: Variant=null) -> void:
	if is_same(input,_visual_scale_input):
		if _visual_scale_curve.is_empty() or int(_visual_scale_curve.kind)==0:return
	else:
		_visual_scale_input=input
		var root: Variant=null
		if input is Dictionary:
			root=input.get("legacy")
			if root==null:
				for entry in input.get("entries",[]):
					if int(entry.key)==0:root=entry.value;break
		var source: Dictionary={}
		if root is Dictionary and not root.get("identity",false):
			var channels: Array=root.get("channels",[])
			if not channels.is_empty() and channels[0] is Dictionary:source=channels[0]
		if source!=_visual_scale_source:
			_visual_scale_source=source
			_visual_scale_curve=VisualCurve.copy_channel(source,0,world_timer) if not source.is_empty() else {}
	var value:=1.0 if _visual_scale_curve.is_empty() else VisualCurve.sample(_visual_scale_curve,world_timer)
	if not is_finite(value) or value==_visual_scale:return
	# Scope zero adjusts the rendered model and its children. The published
	# movement position and the authored scales inside the rig stay intact.
	if _visual_scale==1.0:_visual_base_scale=scale
	_visual_scale=value
	scale=_visual_base_scale*value
	if not use_skeleton and is_instance_valid(rigs) and rigs.entities.has(object_id):
		rigs.entities[object_id]["wearer_visual_scale"]=value

func vector(values: PackedFloat32Array,index: int) -> Vector3:
	return Vector3(values[index*3],values[index*3+2],-values[index*3+1])
func skin_source(row: Dictionary,model_index: int,part_index: int) -> Dictionary:
	var began:=Timing.begin()
	var source: Dictionary=row.skin; var data: Dictionary=row.mesh; var indices: PackedInt32Array=data.indices
	var prepared: Dictionary=source.get("native_upload",{})
	if use_prepared_skins and str(prepared.get("revision",""))==SkinPreparation.REVISION:
		Timing.finish("actor_install_skin_source_ms",began)
		return {"model":model_index,"part":part_index,"position":prepared.position,"normal":prepared.normal,"uv":prepared.source_uv,"weights":prepared.source_weights,"bones":prepared.source_bones,"slots":Array(source.boneConstantSlots),"inversePositions":source.tboneRefInv,"inverseQuaternions":source.qboneRefInv,"groups":[],"native_upload":prepared}
	var positions: Array=[]; var normals: Array=[]; var uv: Array=[]; var weights: Array=[]; var bones: Array=[]
	var authored: PackedFloat32Array=data.normals; var texcoords: PackedFloat32Array=data.uv[0] if not data.uv.is_empty() else PackedFloat32Array()
	for face in range(0,indices.size(),3):
		var a:=vector(data.vertices,int(indices[face])); var b:=vector(data.vertices,int(indices[face+1])); var c:=vector(data.vertices,int(indices[face+2])); var normal:=(b-a).cross(c-a).normalized()
		for corner in [0,2,1]:
			var index:=int(indices[face+corner]); var p:=vector(data.vertices,index); var n:=vector(authored,index) if not authored.is_empty() else normal
			positions.append_array([p.x,p.y,p.z]); normals.append_array([n.x,n.y,n.z])
			uv.append_array([texcoords[index*2],texcoords[index*2+1]] if not texcoords.is_empty() else [0.0,0.0])
			for component in 4: weights.append(source.weights[index*4+component]); bones.append(source.boneIndices[index*4+component])
	Timing.finish("actor_install_skin_source_ms",began)
	return {"model":model_index,"part":part_index,"position":positions,"normal":normals,"uv":uv,"weights":weights,"bones":bones,"slots":Array(source.boneConstantSlots),"inversePositions":source.tboneRefInv,"inverseQuaternions":source.qboneRefInv,"groups":[]}
func asset(model: Dictionary) -> Dictionary:
	return model.get("rig_asset",{})
static func _earlier_body_anchor(admitted: Array, anchor: String) -> Array[int]:
	for model_index in range(1, admitted.size()):
		var piece: Dictionary = admitted[model_index]
		if not piece.has("partIndex"): continue
		var nodes: Array = piece.get("bundle", {}).get("value", {}).get("nodes", [])
		for part_index in nodes.size():
			if str(nodes[part_index].name).to_lower() == anchor:
				return [model_index, part_index]
	return []

func admitted_pieces(pieces: Array) -> Array:
	# The unbundled model inputs follow exactly the same attachment decisions
	# as the actor. Preserve order, including repeated models on distinct parts.
	var original_plan: Array = get_meta(MODEL_PLAN_META, [])
	var kept: Array = []
	var accepted: Array=[]; var anchors: Dictionary={}
	for index in pieces.size():
		var piece: Dictionary=pieces[index]
		if index==0:
			for part in piece.get("bundle",{}).get("value",{}).get("nodes",[]): anchors[str(part.name).to_lower()]=true
		var anchor:=str(piece.get("anchor","")).to_lower()
		if index>0 and piece.get("attachment","")=="pq" and not anchor.is_empty() and not anchors.has(anchor) and str(piece.get("bundle",{}).get("error","")).is_empty():
			# Original Gob::AttachToObject08c540 clears the attachment and returns
			# null when the requested Part is absent; Wield99d340 does not reject
			# the creature. Do not fabricate a hand or draw the item at the origin.
			unattached_equipment.append({"model":piece.get("bundle",{}).get("value",{}).get("name",""),"anchor":anchor,"reason":"Original equipment attachment has no matching physical part"})
			continue
		if index > 0 and piece.get("optional_appearance_anchor", false) and not anchor.is_empty() and not anchors.has(anchor):
			var source := _earlier_body_anchor(accepted, anchor)
			if source.is_empty():
				var bundle: Dictionary = piece.get("bundle", {})
				unattached_appearance.append({"model":bundle.get("resource_name", bundle.get("value", {}).get("name","")),
					"anchor":anchor, "reason":"Optional appearance attachment has no matching physical part"})
				continue
			piece = piece.duplicate()
			piece.earlier_body_anchor = source
		accepted.append(piece)
		if not original_plan.is_empty(): kept.append(original_plan[index])
	if kept.size() != original_plan.size(): set_meta(MODEL_PLAN_META, kept)
	return accepted
func install(pieces: Array,shared_pool,id: int,maps: Dictionary,initial_animation: int=0,animation_context: Dictionary={}) -> bool:
	if rigs!=null or retired or pieces.is_empty(): failure="Native actor owner is unavailable/already used"; return false
	if actor_alpha_enabled:actor_alpha=ActorAlpha.new()
	set_meta("native_light_source",true)
	var began:=Timing.begin()
	object_id=id
	pieces=admitted_pieces(pieces)
	renderer_alpha_primary_models=ActorAlpha.primary_model_indices(pieces)
	var nodes: Array=[]; var models: Array=[]; var assets: Array=[]; var bindings: Array=[]; var anchors: Dictionary={}; var lights: Array=[]; var attachments: Array=[]; var emitters: Array=[]; var references: Array=[]
	var provenance: Array=[]
	var holder:=Node3D.new(); add_child(holder)
	for model_index in pieces.size():
		var piece: Dictionary=pieces[model_index]; var bundle: Dictionary=piece.bundle
		if actor_alpha!=null:actor_alpha.begin_model(model_index)
		var slot:=int(piece.get("equipmentSlot",0))
		if slot==0: body_model_scopes[int(piece.get("nativeVisualScope",255 if model_index==0 else -1))]=true
		if slot!=0:
			if not equipment_models.has(slot): equipment_models[slot]=[]
			equipment_models[slot].append(model_index)
			if piece.has("equipmentVisual"): equipment_visuals[slot]=piece.equipmentVisual.duplicate(true)
		if not str(bundle.get("error","")).is_empty(): failure=bundle.error; holder.free(); return false
		var model: Dictionary=bundle.value; model_names.append(model.name); source_dependencies.append_array(bundle.get("animation_sources",[]))
		if model_index == 0: primary_resource_name = str(bundle.get("resource_name", model.name))
		var anchor_name:=str(piece.get("anchor","")).to_lower(); var parent:=-1
		if model_index>0:
			if anchor_name.is_empty(): parent=0
			elif piece.has("earlier_body_anchor"):
				var source: Array = piece.earlier_body_anchor
				parent = int(models[source[0]].parts[source[1]])
			elif not anchors.has(anchor_name): failure="Original actor attachment anchor is absent: "+anchor_name; holder.free(); return false
			else: parent=int(anchors[anchor_name])
		parent=_compound_component_anchor(piece,pieces,models,parent)
		var root_index:=nodes.size(); var scale_value:=float(piece.get("scale",1.0))
		var physical_parent:=parent if parent>0 else int(models[0].parts[0]) if model_index>0 else -1
		if str(piece.get("attachment",""))=="pq":
			attachments.append({"node":root_index,"anchor":parent,"scale":[scale_value,scale_value,scale_value]}); parent=-1
		nodes.append({"name":str(model.name)+"_owner","parent":parent,"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[scale_value,scale_value,scale_value]})
		var converted:=asset(model); var parts: Array=[]
		if converted.is_empty(): failure="Native worker rig preparation is absent"; holder.free(); return false
		if model_index==0 and publishes_nameplate_height:
			set_meta("native_nameplate_height",NameplateAnchor.model_height(model)*scale_value)
		for index in model.nodes.size():
			var row: Dictionary=model.nodes[index]; var original_parent:=int(row.parent); var target:=nodes.size(); parts.append(target)
			if original_parent>=index or original_parent< -1: failure="Original actor physical parent is invalid"; holder.free(); return false
			var rest: Dictionary=converted.defaults[index]
			impact_parts.append({"index":target,"parent":parts[original_parent] if original_parent>=0 else physical_parent,"name":str(row.name),"area":row.mesh.get("native_area") if (int(row.flags)&0x21)==0x21 or int(row.flags)==0 and not row.mesh.is_empty() else 0.0,"model":model_index})
			if not impact_lookup.has(str(row.name).to_lower()): impact_lookup[str(row.name).to_lower()]=target
			nodes.append({"name":row.name,"parent":root_index if original_parent<0 else parts[original_parent],"position":rest.position,"quaternion":rest.quaternion,"scale":rest.scale,"visible":true})
			if model_index==0 and not anchors.has(str(row.name).to_lower()): anchors[str(row.name).to_lower()]=target
			if row.features.has("light") and not row.get("light",{}).is_empty(): lights.append({"node":target,"data":row.light})
			if row.has("reference"): references.append({"node":target,"data":row.reference,"origin":bundle.get("resource_name",model.name)})
			if row.has("emitter"):
				var texture_name:=str(row.emitter.get("texture","")).to_lower()
				var emitter_bitmaps: Dictionary=bundle.get("emitter_textures",{})
				var emitter_raster: Dictionary=emitter_bitmaps.get(texture_name,{})
				var texture: Texture2D
				if not emitter_raster.is_empty():
					texture=shared_pool.texture(emitter_raster)
					if texture==null: failure=shared_pool.failure; holder.free(); return false
				emitters.append({"node":target,"root":root_index,"part":index,"model":model_index,"properties":row.emitter,"asset":converted,"texture":texture,"texture_absent":emitter_raster.is_empty() and emitter_bitmaps.has(texture_name),"anisotropic_texture":preload("res://systems/native_render/native_texture_anisotropy.gd").eligible(shared_pool.texture_filter,emitter_raster)})
			var data: Dictionary=row.mesh
			var source_facts: Dictionary=MeshProvenance.capture(bundle,row,index,model_index) if not data.is_empty() else {}
			if not source_facts.is_empty(): provenance.append({"node":target,"facts":source_facts})
			if data.is_empty() or not data.get("render",false) or data.indices.is_empty(): continue
			if row.features.has("skin") and not row.has("skin"): failure="Original ASCII skin data requires native decoding: "+str(model.name); holder.free(); return false
			var geometry=shared_pool.geometry(bundle.sha256,index,data,use_skeleton and not row.has("skin"))
			if geometry==null: failure=shared_pool.failure; holder.free(); return false
			var raster: Dictionary={}
			var texture_name:=primary_raster_name(row)
			if not texture_name.is_empty():
				if not bundle.get("textures",{}).has(texture_name): failure="Original actor texture is not prepared: "+texture_name; holder.free(); return false
				raster=bundle.textures[texture_name]
			var keyhole:=stock_keyhole_geometry and (stock_keyhole_owned_parts.is_empty() or stock_keyhole_owned_parts[index]==0)
			var material := _source_material(shared_pool, row, raster, bundle, keyhole)
			if material==null: failure=shared_pool.failure; holder.free(); return false
			var mesh:=ShadowMesh.new(); mesh.name="actor_mesh_"+str(id)+"_"+str(bindings.size()); mesh.mesh=geometry; mesh.material_override=material; mesh.visible=float(row.get("alpha",1))>0
			if actor_alpha!=null and not actor_alpha.enroll(mesh,model_index):
				failure=actor_alpha.failure;mesh.free();holder.free();return false
			if actor_alpha!=null:
				preload("res://systems/native_render/native_stock_legacy_actor_material.gd").stamp(shared_pool,mesh,row,raster,model_index,piece,target,model.get("classification_flags"))
			# Animated meshes are children of one rig holder, unlike static Parts.
			# Keep physical source identity for per-mesh consumers such as GUI TXI.
			mesh.set_meta("native_source_part_index",index); mesh.set_meta("native_source_model_index",model_index)
			mesh.set_meta("native_mesh_source",source_facts)
			if model_index==0: StockDynamicParts.stamp(shared_pool,mesh,row,raster,model.get("classification_flags"))
			if geometry.has_meta("native_pick_shape"): mesh.set_meta("native_pick_shape",geometry.get_meta("native_pick_shape"))
			mesh.set_meta("native_pick_geometry",geometry.get_meta("native_pick_geometry"))
			mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON if data.shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_stamp_flexible_mesh(mesh, data, parts)
			holder.add_child(mesh); meshes.append(mesh); registry.meshes_by_name[str(mesh.name)]=mesh
			if keyhole and material is ShaderMaterial and material.get("stock_keyhole_terrain")==true:Keyhole.bind_terrain_part(mesh)
			var binding:={"name":str(mesh.name),"objectId":id,"rigNode":target,"rigLocal":{"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[1.0,1.0,1.0]}}
			if row.has("skin"): binding.skin=skin_source(row,model_index,index)
			bindings.append(binding)
		assets.append(converted)
		models.append(_rig_model_source(piece, converted, parts, model_index, maps, initial_animation))
	var source:={"id":id,"nodes":nodes,"models":models,"attachments":attachments,"clipMap":maps.get("0",{}),"sideMaps":maps,"animationSource":0,"context":animation_context,"bodyType":int(animation_context.get("fieldDE",0)),"model18":pieces.any(func(piece):return int(piece.get("partIndex",-1))==18)}
	_configure_look(animation_context)
	Timing.finish("actor_install_bindings_ms",began); began=Timing.begin()
	rigs=SkeletalRigs.new() if use_skeleton else Rigs.new()
	if not use_skeleton:
		rigs.set_meta("_nwn_rig_phase_owner", true)
	add_child(rigs)
	rigs.configure(registry,{id:self},{"rigs":{"version":1,"assets":assets,"entities":[source]},"meshes":bindings})
	Timing.finish("actor_install_rigs_ms",began); began=Timing.begin()
	if not rigs.stats.failures.is_empty(): failure=str(rigs.stats.failures); holder.queue_free(); return false
	for source_row in provenance:
		var part: Node3D=rigs.node_at(id,int(source_row.node))
		if is_instance_valid(part): part.set_meta("native_mesh_source",source_row.facts)
	for row in lights:
		var light:=PointLight.new(); light.set_meta("native_enhanced_light",shared_pool.native_lighting and not shared_pool.unshaded); light.configure(row.data); rigs.node_at(id,int(row.node)).add_child(light)
	for row in references:
		var reference:=ModelReference.new(); reference.name="native_reference"; reference.original_header=row.data; reference.origin_resource=str(row.origin); rigs.node_at(id,int(row.node)).add_child(reference)
	for row in emitters:
		var emitter:=ParticleEmitter.new(); emitter.name="native_emitter"; emitter.original_properties=row.properties; emitter.channel_asset=row.asset; emitter.physical_part=int(row.part); emitter.original_texture=row.texture; emitter.clock_provider=rigs.playback_state.bind(id,int(row.model))
		emitter.anisotropic_texture=row.anisotropic_texture
		emitter.original_texture_absent=row.texture_absent
		var target: Node3D=rigs.node_at(id,int(row.node)); var source_root: Node3D=rigs.node_at(id,int(row.root))
		# Source path must be assigned before add_child invokes _ready.
		var piece_model: Dictionary=pieces[int(row.model)].bundle.value
		emitter.origin_resource=str(pieces[int(row.model)].bundle.get("resource_name",piece_model.name))
		# Source Gob owns the primary model, including held-part emitters.
		emitter.source_model_flags=int(pieces[0].bundle.value.get("classification_flags",-1))
		for child in piece_model.nodes.size():
			if int(piece_model.nodes[child].parent)==int(row.part) and piece_model.nodes[child].has("reference"):
				var reference=rigs.node_at(id,int(models[int(row.model)].parts[child])).get_node("native_reference")
				emitter.reference_paths.append(NodePath("../"+str(target.get_path_to(reference))))
		emitter.source_path=NodePath("../"+str(target.get_path_to(source_root))); target.add_child(emitter)
		# Original MdlNodeEmitter::InternalCreateInstance 1400622aa..2c7
		# registers Detonate on this Gob only for Explosion emitters.
		if str(row.properties.get("update",""))=="Explosion":
			var emitter_model_index:=int(row.model)
			var listener:=func(actor: int,index: int,event: String,_serial: int):
				if not retired and actor==object_id and index==emitter_model_index and event.to_lower()=="detonate" and is_instance_valid(emitter): emitter.detonate()
			rigs.model_event.connect(listener); emitter_listeners.append(listener)
	for model_index in pieces.size():
		var original: Dictionary=pieces[model_index].bundle.value; var physical: Array=[]; var part_indices: Array=models[model_index].parts
		if not original.nodes.any(func(row):return row.has("reference")): reference_graphs.append(null); continue
		for index in part_indices: physical.append(rigs.node_at(id,int(index)))
		var owner_index:=int(nodes[int(part_indices[0])].parent); var graph:=ReferenceGraph.new()
		if not graph.configure(rigs.node_at(id,owner_index),original.nodes,physical): failure=graph.failure; holder.queue_free(); return false
		reference_graphs.append(graph)
	if StockGobShadow.prepares(shared_pool): StockGobShadow.capture(self,pieces,shared_pool)
	holder.queue_free()
	Timing.finish("actor_install_helpers_ms",began)
	# Publish the same readiness flag as the final cooperative install step.
	installation_complete=true
	return true

var _actor_install: Dictionary={}
var installation_complete:=false
var installation_steps:=0
var installation_max_step_us:=0
func begin_install(pieces: Array,shared_pool,id: int,maps: Dictionary,initial_animation: int=0,animation_context: Dictionary={}) -> bool:
	if _install_activating:failure="Actor installation cannot restart during helper activation";return false
	if rigs!=null or retired or pieces.is_empty() or not _actor_install.is_empty() or OS.get_thread_caller_id()!=OS.get_main_thread_id():failure="Native actor owner is unavailable/already used";return false
	if actor_alpha_enabled:actor_alpha=ActorAlpha.new()
	set_meta("native_light_source",true);object_id=id;pieces=admitted_pieces(pieces);renderer_alpha_primary_models=ActorAlpha.primary_model_indices(pieces)
	var holder:=Node3D.new();add_child(holder)
	_actor_install={"pieces":pieces,"pool":shared_pool,"id":id,"maps":maps,"initial_animation":initial_animation,"animation_context":animation_context,"holder":holder,"phase":"model","model_index":0,"index":0,"nodes":[],"models":[],"assets":[],"bindings":[],"anchors":{},"lights":[],"attachments":[],"emitters":[],"references":[],"provenance":[],"current":{},"reference_models":{},"helper_lights":[],"helper_references":[],"helper_emitters":[],"helper_refs":{},"helper_listeners":[]}
	return true
func _compound_component_anchor(piece: Dictionary,pieces: Array,models: Array,anchor: int) -> int:
	# Gob::FindPart resolves the literal "root" to the primary Part regardless of its authored name.
	if StockAppendTree.dropped_compound_secondary(piece):return int(models[0].parts[0])
	if not StockAppendTree.bow_attachment(piece) or piece.get("nativeVisualScope") not in [254,253]:return anchor
	var slot_models: Array = equipment_models[16]
	var primary := int(slot_models[0])
	if primary>=models.size() or pieces[primary].get("nativeVisualScope")!=255 or not StockAppendTree.bow_attachment(pieces[primary]):return anchor
	return int(models[primary].parts[0])

func _install_model_begin(state: Dictionary) -> bool:
	var pieces: Array=state.pieces
	var nodes: Array=state.nodes
	var models: Array=state.models
	var anchors: Dictionary=state.anchors
	var attachments: Array=state.attachments
	var holder: Node3D=state.holder
	var model_index:=int(state.model_index)
	var piece: Dictionary=pieces[model_index]; var bundle: Dictionary=piece.bundle
	if actor_alpha!=null:actor_alpha.begin_model(model_index)
	var slot:=int(piece.get("equipmentSlot",0))
	if slot==0: body_model_scopes[int(piece.get("nativeVisualScope",255 if model_index==0 else -1))]=true
	if slot!=0:
		if not equipment_models.has(slot): equipment_models[slot]=[]
		equipment_models[slot].append(model_index)
		if piece.has("equipmentVisual"): equipment_visuals[slot]=piece.equipmentVisual.duplicate(true)
	if not str(bundle.get("error","")).is_empty(): failure=bundle.error; holder.free(); return false
	var model: Dictionary=bundle.value; model_names.append(model.name); source_dependencies.append_array(bundle.get("animation_sources",[]))
	if model_index == 0: primary_resource_name = str(bundle.get("resource_name", model.name))
	var anchor_name:=str(piece.get("anchor","")).to_lower(); var parent:=-1
	if model_index>0:
		if anchor_name.is_empty(): parent=0
		elif piece.has("earlier_body_anchor"):
			var source: Array = piece.earlier_body_anchor
			parent = int(models[source[0]].parts[source[1]])
		elif not anchors.has(anchor_name): failure="Original actor attachment anchor is absent: "+anchor_name; holder.free(); return false
		else: parent=int(anchors[anchor_name])
	parent=_compound_component_anchor(piece,pieces,models,parent)
	var root_index:=nodes.size(); var scale_value:=float(piece.get("scale",1.0))
	var physical_parent:=parent if parent>0 else int(models[0].parts[0]) if model_index>0 else -1
	if str(piece.get("attachment",""))=="pq":
		attachments.append({"node":root_index,"anchor":parent,"scale":[scale_value,scale_value,scale_value]}); parent=-1
	nodes.append({"name":str(model.name)+"_owner","parent":parent,"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[scale_value,scale_value,scale_value]})
	var converted:=asset(model); var parts: Array=[]
	if converted.is_empty(): failure="Native worker rig preparation is absent"; holder.free(); return false
	if model_index==0: set_meta("native_nameplate_height",NameplateAnchor.model_height(model)*scale_value)
	state.current={"piece":piece,"bundle":bundle,"model":model,"converted":converted,"parts":parts,"root_index":root_index,"physical_parent":physical_parent};state.index=0;return true
func _install_model_part(state: Dictionary) -> bool:
	var shared_pool=state.pool
	var id:=int(state.id)
	var nodes: Array=state.nodes
	var bindings: Array=state.bindings
	var anchors: Dictionary=state.anchors
	var lights: Array=state.lights
	var emitters: Array=state.emitters
	var references: Array=state.references
	var provenance: Array=state.provenance
	var holder: Node3D=state.holder
	var model_index:=int(state.model_index)
	var bundle: Dictionary=state.current.bundle
	var model: Dictionary=state.current.model
	var converted: Dictionary=state.current.converted
	var parts: Array=state.current.parts
	var root_index:=int(state.current.root_index)
	var physical_parent:=int(state.current.physical_parent)
	var index:=int(state.index)
	var row: Dictionary=model.nodes[index]; var original_parent:=int(row.parent); var target:=nodes.size(); parts.append(target)
	if original_parent>=index or original_parent< -1: failure="Original actor physical parent is invalid"; holder.free(); return false
	var rest: Dictionary=converted.defaults[index]
	impact_parts.append({"index":target,"parent":parts[original_parent] if original_parent>=0 else physical_parent,"name":str(row.name),"area":row.mesh.get("native_area") if (int(row.flags)&0x21)==0x21 or int(row.flags)==0 and not row.mesh.is_empty() else 0.0,"model":model_index})
	if not impact_lookup.has(str(row.name).to_lower()): impact_lookup[str(row.name).to_lower()]=target
	nodes.append({"name":row.name,"parent":root_index if original_parent<0 else parts[original_parent],"position":rest.position,"quaternion":rest.quaternion,"scale":rest.scale,"visible":true})
	if model_index==0 and not anchors.has(str(row.name).to_lower()): anchors[str(row.name).to_lower()]=target
	if row.features.has("light") and not row.get("light",{}).is_empty(): lights.append({"node":target,"data":row.light})
	if row.has("reference"):state.reference_models[model_index]=true;references.append({"node":target,"data":row.reference,"origin":bundle.get("resource_name",model.name)})
	if row.has("emitter"):
		var texture_name:=str(row.emitter.get("texture","")).to_lower()
		var emitter_bitmaps: Dictionary=bundle.get("emitter_textures",{})
		var emitter_raster: Dictionary=emitter_bitmaps.get(texture_name,{})
		var texture: Texture2D
		if not emitter_raster.is_empty():
			texture=shared_pool.texture(emitter_raster)
			if texture==null: failure=shared_pool.failure; holder.free(); return false
		emitters.append({"node":target,"root":root_index,"part":index,"model":model_index,"properties":row.emitter,"asset":converted,"texture":texture,"texture_absent":emitter_raster.is_empty() and emitter_bitmaps.has(texture_name),"anisotropic_texture":preload("res://systems/native_render/native_texture_anisotropy.gd").eligible(shared_pool.texture_filter,emitter_raster)})
	var data: Dictionary=row.mesh
	var source_facts: Dictionary=MeshProvenance.capture(bundle,row,index,model_index) if not data.is_empty() else {}
	if not source_facts.is_empty(): provenance.append({"node":target,"facts":source_facts})
	if data.is_empty() or not data.get("render",false) or data.indices.is_empty(): return true
	if row.features.has("skin") and not row.has("skin"): failure="Original ASCII skin data requires native decoding: "+str(model.name); holder.free(); return false
	var geometry=shared_pool.geometry(bundle.sha256,index,data,use_skeleton and not row.has("skin"))
	if geometry==null: failure=shared_pool.failure; holder.free(); return false
	var raster: Dictionary={}
	var texture_name:=primary_raster_name(row)
	if not texture_name.is_empty():
		if not bundle.get("textures",{}).has(texture_name): failure="Original actor texture is not prepared: "+texture_name; holder.free(); return false
		raster=bundle.textures[texture_name]
	var keyhole:=stock_keyhole_geometry and (stock_keyhole_owned_parts.is_empty() or stock_keyhole_owned_parts[index]==0)
	var material := _source_material(shared_pool, row, raster, bundle, keyhole)
	if material==null: failure=shared_pool.failure; holder.free(); return false
	var mesh:=ShadowMesh.new(); mesh.name="actor_mesh_"+str(id)+"_"+str(bindings.size()); mesh.mesh=geometry; mesh.material_override=material; mesh.visible=float(row.get("alpha",1))>0
	if actor_alpha!=null and not actor_alpha.enroll(mesh,model_index):
		failure=actor_alpha.failure;mesh.free();holder.free();return false
	if actor_alpha!=null:
		preload("res://systems/native_render/native_stock_legacy_actor_material.gd").stamp(shared_pool,mesh,row,raster,model_index,state.current.piece,target,model.get("classification_flags"))
	# Animated meshes are children of one rig holder, unlike static Parts.
	# Keep physical source identity for per-mesh consumers such as GUI TXI.
	mesh.set_meta("native_source_part_index",index); mesh.set_meta("native_source_model_index",model_index)
	mesh.set_meta("native_mesh_source",source_facts)
	if model_index==0: StockDynamicParts.stamp(shared_pool,mesh,row,raster,model.get("classification_flags"))
	if geometry.has_meta("native_pick_shape"): mesh.set_meta("native_pick_shape",geometry.get_meta("native_pick_shape"))
	mesh.set_meta("native_pick_geometry",geometry.get_meta("native_pick_geometry"))
	mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON if data.shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stamp_flexible_mesh(mesh, data, parts)
	holder.add_child(mesh); meshes.append(mesh); registry.meshes_by_name[str(mesh.name)]=mesh
	if keyhole and material is ShaderMaterial and material.get("stock_keyhole_terrain")==true:Keyhole.bind_terrain_part(mesh)
	var binding:={"name":str(mesh.name),"objectId":id,"rigNode":target,"rigLocal":{"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[1.0,1.0,1.0]}}
	if row.has("skin"): binding.skin=skin_source(row,model_index,index)
	bindings.append(binding)
	return true
func _source_material(pool, row: Dictionary, raster: Dictionary, bundle: Dictionary, keyhole: bool) -> Material:
	if row.has("enhanced_material"):
		return pool.material(row, raster, keyhole, {}, false, bundle.get("enhanced_material_textures", {}))
	return pool.material(row, raster, true) if keyhole else pool.material(row, raster)

func _stamp_flexible_mesh(mesh: MeshInstance3D, data: Dictionary, parts: Array) -> void:
	const FlexibleWind = preload("res://systems/native_render/flexible_mesh_wind.gd")
	var flexible: Dictionary = data.get("dangly", {})
	if flexible.is_empty() or flexible.owner_part < 0 or flexible.owner_part >= parts.size():
		return
	mesh.set_meta(&"native_flexible_character", true)
	FlexibleWind.stamp_source(mesh, flexible, NodePath(".."), parts[flexible.owner_part])

func primary_raster_name(row: Dictionary) -> String:
	var garment: Dictionary=row.get("garment_material",{})
	if garment.has("raster_name"): return garment.raster_name
	var slots: Array=row.mesh.textures
	var name:=str(slots[0]).to_lower() if not slots.is_empty() else ""
	return "" if name=="null" else name
func _install_model_finish(state: Dictionary) -> void:
	var maps: Dictionary=state.maps
	var initial_animation:=int(state.initial_animation)
	var models: Array=state.models
	var assets: Array=state.assets
	var model_index:=int(state.model_index)
	var piece: Dictionary=state.current.piece
	var converted: Dictionary=state.current.converted
	var parts: Array=state.current.parts
	assets.append(converted)
	models.append(_rig_model_source(piece, converted, parts, model_index, maps, initial_animation))

func _rig_model_source(piece: Dictionary, asset: Dictionary, parts: Array, model_index: int, maps: Dictionary, initial_animation: int) -> Dictionary:
	var requested := str(piece.get("initial_clip", maps.get("0", {}).get(str(initial_animation), "")))
	var available: bool = asset.clips.any(func(clip): return clip.name == requested)
	# The Parts wrapper reverses the robe and worn cloak along with the body.
	# Wield, tail and wing Gobs retain their incoming rate.
	var follows_body := model_index == 0 or int(piece.get("nativeVisualScope", -1)) in [18, 243]
	var starts_backwards := initial_animation == 3 and follows_body and not maps.is_empty() and not piece.has("initial_clip")
	return {"asset": model_index, "parts": parts, "defaults": asset.defaults,
		"follow": bool(piece.get("follow", true)), "body_playback_rate": follows_body,
		"moving_melee_scope": int(piece.get("nativeVisualScope", -1)),
		"compound_item_playback": StockAppendTree.bow_attachment(piece), "clip": requested if available else "",
		"time": 0.0, "speed": -1.0 if starts_backwards else 1.0, "loop": true, "playing": available}

func _install_rigs_begin(state: Dictionary) -> bool:
	var pieces: Array=state.pieces
	var id:=int(state.id)
	var maps: Dictionary=state.maps
	var animation_context: Dictionary=state.animation_context
	_configure_look(animation_context)
	var nodes: Array=state.nodes
	var models: Array=state.models
	var assets: Array=state.assets
	var bindings: Array=state.bindings
	var attachments: Array=state.attachments
	var source:={"id":id,"nodes":nodes,"models":models,"attachments":attachments,"clipMap":maps.get("0",{}),"sideMaps":maps,"animationSource":0,"context":animation_context,"bodyType":int(animation_context.get("fieldDE",0)),"model18":pieces.any(func(piece):return int(piece.get("partIndex",-1))==18)}
	rigs=SkeletalRigs.new() if use_skeleton else Rigs.new()
	if not use_skeleton:
		rigs.set_meta("_nwn_rig_phase_owner", true)
	add_child(rigs)
	return rigs.begin_configure(registry,{id:self},{"rigs":{"version":1,"assets":assets,"entities":[source]},"meshes":bindings})
func _install_helper_provenance(state: Dictionary) -> bool:
	var id:=int(state.id)
	var source_row: Dictionary=state.provenance[int(state.index)]
	var part: Node3D=rigs.node_at(id,int(source_row.node))
	if is_instance_valid(part): part.set_meta("native_mesh_source",source_row.facts)
	return true
func _install_helper_light(state: Dictionary) -> bool:
	var shared_pool=state.pool
	var id:=int(state.id)
	var row: Dictionary=state.lights[int(state.index)]
	var light:=PointLight.new(); light.set_meta("native_enhanced_light",shared_pool.native_lighting and not shared_pool.unshaded); light.configure(row.data); state.helper_lights.append({"target":rigs.node_at(id,int(row.node)),"helper":light})
	return true
func _install_helper_reference(state: Dictionary) -> bool:
	var id:=int(state.id)
	var row: Dictionary=state.references[int(state.index)]
	var reference:=ModelReference.new(); reference.name="native_reference"; reference.original_header=row.data; reference.origin_resource=str(row.origin); var target: Node3D=rigs.node_at(id,int(row.node));state.helper_references.append({"target":target,"helper":reference});state.helper_refs[target.get_instance_id()]=reference
	return true
func _install_helper_emitter(state: Dictionary) -> bool:
	var pieces: Array=state.pieces
	var id:=int(state.id)
	var models: Array=state.models
	var emitters: Array=state.emitters
	var row: Dictionary=state.emitters[int(state.index)]
	var emitter:=ParticleEmitter.new(); emitter.name="native_emitter"; emitter.original_properties=row.properties; emitter.channel_asset=row.asset; emitter.physical_part=int(row.part); emitter.original_texture=row.texture; emitter.clock_provider=rigs.playback_state.bind(id,int(row.model))
	emitter.anisotropic_texture=row.anisotropic_texture
	emitter.original_texture_absent=row.texture_absent
	var target: Node3D=rigs.node_at(id,int(row.node)); var source_root: Node3D=rigs.node_at(id,int(row.root))
	# Source path must be assigned before add_child invokes _ready.
	var piece_model: Dictionary=pieces[int(row.model)].bundle.value
	emitter.origin_resource=str(pieces[int(row.model)].bundle.get("resource_name",piece_model.name))
	# Source Gob owns the primary model, including held-part emitters.
	emitter.source_model_flags=int(pieces[0].bundle.value.get("classification_flags",-1))
	for child in piece_model.nodes.size():
		if int(piece_model.nodes[child].parent)==int(row.part) and piece_model.nodes[child].has("reference"):
			var reference_parent: Node3D=rigs.node_at(id,int(models[int(row.model)].parts[child]))
			emitter.reference_paths.append(NodePath("../"+str(target.get_path_to(reference_parent))+"/native_reference"))
	emitter.source_path=NodePath("../"+str(target.get_path_to(source_root))); state.helper_emitters.append({"target":target,"helper":emitter})
	# Original MdlNodeEmitter::InternalCreateInstance 1400622aa..2c7
	# registers Detonate on this Gob only for Explosion emitters.
	if str(row.properties.get("update",""))=="Explosion":
		var emitter_model_index:=int(row.model)
		var listener:=func(actor: int,index: int,event: String,_serial: int):
			if not retired and actor==object_id and index==emitter_model_index and event.to_lower()=="detonate" and is_instance_valid(emitter): emitter.detonate()
		state.helper_listeners.append(listener)
	return true
func _activate_install(state: Dictionary) -> bool:
	_install_activating=true
	var accepted:=_activate_install_helpers(state)
	_install_activating=false
	if bool(state.get("cancelled",false)):_discard_install_state(state)
	return accepted
func _activate_install_helpers(state: Dictionary) -> bool:
	for kind in ["helper_lights","helper_references","helper_emitters"]:
		for row in state[kind]:
			if retired or not is_same(_actor_install,state) or not is_instance_valid(row.target) or not is_instance_valid(row.helper):failure="Actor publication retired during helper activation";return false
			row.target.add_child(row.helper)
			if retired or not is_same(_actor_install,state):failure="Actor publication retired during helper activation";return false
	for listener in state.helper_listeners:rigs.model_event.connect(listener);emitter_listeners.append(listener)
	return true
func install_step(maximum_units: int=8,budget_us: int=1500) -> Dictionary:
	if OS.get_thread_caller_id()!=OS.get_main_thread_id():return {"status":"failed","reason":"Actor publication requires main thread","units":0}
	if _actor_install.is_empty():return {"status":"ready" if installation_complete else "failed","reason":failure,"units":0}
	var began:=Time.get_ticks_usec();var units:=0;var accepted:=true
	while not _actor_install.is_empty() and units<maxi(1,maximum_units):
		if units>0 and budget_us>0 and Time.get_ticks_usec()-began>=budget_us:break
		var state: Dictionary=_actor_install;var index:=int(state.index)
		match str(state.phase):
			"model":
				if int(state.model_index)>=state.pieces.size():state.phase="rig-begin";continue
				accepted=_install_model_begin(state);state.phase="parts"
			"parts":
				if index>=state.current.model.nodes.size():state.phase="model-finish";continue
				accepted=_install_model_part(state);state.index=index+1
			"model-finish":_install_model_finish(state);state.model_index=int(state.model_index)+1;state.index=0;state.phase="model"
			"rig-begin":accepted=_install_rigs_begin(state);state.phase="rig"
			"rig":
				var result: Dictionary=rigs.configure_step(maxi(1,maximum_units-units),maxi(1,budget_us-(Time.get_ticks_usec()-began)) if budget_us>0 else 0)
				units+=int(result.units)
				if result.status=="failed":failure=str(result.reason);accepted=false
				elif result.status=="pending":break
				elif not rigs.stats.failures.is_empty():failure=str(rigs.stats.failures);accepted=false
				else:rigs.set_process(false);state.phase="provenance";state.index=0
				if accepted:continue
			"graphs":
				if index>=state.pieces.size():state.phase="commit";continue
				if not state.reference_models.has(index):reference_graphs.append(null);state.index=index+1;units+=1;continue
				var part_indices: Array=state.models[index].parts
				if not state.has("graph_parts"):state.graph_parts=[];state.graph_cursor=0
				if int(state.graph_cursor)<part_indices.size():state.graph_parts.append(rigs.node_at(object_id,int(part_indices[int(state.graph_cursor)])));state.graph_cursor=int(state.graph_cursor)+1;units+=1;continue
				if not state.has("graph_job"):
					var owner_index:=int(state.nodes[int(part_indices[0])].parent);var graph:=ReferenceGraph.new()
					if not graph.begin_configure(rigs.node_at(object_id,owner_index),state.pieces[index].bundle.value.nodes,state.graph_parts,state.helper_refs):failure=graph.failure;accepted=false;cancel_install();break
					state.graph_job=graph
				var graph_progress: Dictionary=state.graph_job.configure_step(maxi(1,maximum_units-units),maxi(1,budget_us-(Time.get_ticks_usec()-began)) if budget_us>0 else 0);units+=int(graph_progress.units)
				if graph_progress.status=="pending":break
				if graph_progress.status=="failed":failure=str(graph_progress.reason);accepted=false;cancel_install();break
				reference_graphs.append(state.graph_job);state.erase("graph_job");state.erase("graph_parts");state.erase("graph_cursor");state.index=index+1;continue
			"provenance","lights","references","emitters":
				var phase:=str(state.phase);var collection: Array=state[phase]
				if index>=collection.size():
					state.phase={"provenance":"lights","lights":"references","references":"emitters","emitters":"graphs","graphs":"commit"}[phase];state.index=0;continue
				if phase=="provenance":accepted=_install_helper_provenance(state)
				elif phase=="lights":accepted=_install_helper_light(state)
				elif phase=="references":accepted=_install_helper_reference(state)
				elif phase=="emitters":accepted=_install_helper_emitter(state)
				state.index=index+1
			"commit":
				accepted=_activate_install(state)
				if accepted:
					if StockGobShadow.prepares(state.pool): StockGobShadow.capture(self,state.pieces,state.pool)
					state.holder.queue_free();rigs.set_process(not rigs.idle_suspended);_actor_install={};installation_complete=true
		units+=1
		if not accepted:cancel_install();break
	var elapsed:=Time.get_ticks_usec()-began;installation_steps+=1;installation_max_step_us=maxi(installation_max_step_us,elapsed)
	return {"status":"failed" if not accepted else "ready" if installation_complete else "pending","reason":failure,"units":units,"step_us":elapsed}
func cancel_install() -> void:
	if _actor_install.is_empty():return
	var state: Dictionary=_actor_install;_actor_install={}
	# add_child() invokes helper service callbacks synchronously. Keep its parent
	# alive until the callback unwinds, then dispose the cancelled private graph.
	if _install_activating:state.cancelled=true;return
	_discard_install_state(state)
func _discard_install_state(state: Dictionary) -> void:
	if actor_alpha!=null:actor_alpha.close();actor_alpha=null
	if state.has("graph_job"):state.graph_job.cancel_configure()
	for kind in ["helper_lights","helper_references","helper_emitters"]:
		for row in state[kind]:
			if is_instance_valid(row.helper) and row.helper.get_parent()==null:row.helper.free()
	if is_instance_valid(rigs):
		rigs.cancel_configure()
		var entry: Dictionary=rigs.entities.get(object_id,{})
		rigs.forget_entity(object_id)
		if not entry.is_empty() and is_instance_valid(entry.root):entry.root.free()
		rigs.free();rigs=null
	if is_instance_valid(state.holder):state.holder.free()
	emitter_listeners.clear();renderer_alpha_primary_models.clear();registry.meshes_by_name.clear();meshes.clear();model_names.clear();source_dependencies.clear();reference_graphs.clear();unattached_equipment.clear();unattached_appearance.clear();impact_parts.clear();impact_lookup.clear();equipment_models.clear();equipment_visuals.clear();equipment_colour_scopes.clear();body_model_scopes.clear()
func _exit_tree() -> void:
	_cancel_renderer_disclosure_fade()
	if not _actor_install.is_empty():cancel_install()

func reattach_references(target: Node3D,model_index: int=0) -> bool:
	return not retired and model_index>=0 and model_index<reference_graphs.size() and (reference_graphs[model_index]==null or reference_graphs[model_index].reattach(target))
func _configure_look(context: Dictionary) -> void:
	look_part = context.get("look_part", "head_g")
	look_index = impact_lookup.get(look_part, -1)
	look_enabled = look_index >= 0 and context.has("look_arcs") and not use_skeleton
	look_arcs = context.get("look_arcs", Vector2.ZERO)
	look_requested = false

func physical_part(name_value: String) -> Node3D:
	return rigs.node_at(object_id,int(impact_lookup[name_value.to_lower()])) if not retired and rigs!=null and impact_lookup.has(name_value.to_lower()) else null
func impact_model() -> Dictionary:
	if random_part_model.is_empty(): random_part_model=preload("res://systems/native_data/model_random_part.gd").graph(impact_parts)
	return random_part_model
func equipment_part(slot: int,part: String) -> Node3D:
	if retired or rigs==null: return null
	for model_index in equipment_models.get(slot,[]):
		var found: Node3D=rigs.node_for(object_id,int(model_index),part)
		if found!=null: return found
	return null
func equipment_colour_scope(slot: int,scope: int,rgb: Variant) -> bool:
	if retired or rigs==null or not equipment_models.has(slot): return false
	if not equipment_colour_scopes.has(slot): equipment_colour_scopes[slot]=ColourScopes.create()
	if not ColourScopes.set_colour(equipment_colour_scopes[slot],scope,rgb): return false
	var success:=true
	for index in equipment_models[slot]: success=rigs.set_model_colour_scope(object_id,int(index),scope,rgb) and success
	equipment_colour_changed.emit(slot,scope,rgb)
	return success
func equipment_colour_state(slot: int) -> Dictionary:
	return equipment_colour_scopes[slot].duplicate(true) if equipment_colour_scopes.has(slot) else ColourScopes.create()
func reference_binding_signature() -> Array:
	var result: Array=[]
	for graph in reference_graphs:
		if graph==null: continue
		for row in graph.rows:
			if not is_instance_valid(row.helper): continue
			var model=row.helper.model68
			result.append([row.helper.get_instance_id(),int(row.helper.revision),model.get_instance_id() if is_instance_valid(model) and not model.is_queued_for_deletion() else 0])
	return result
func set_retained_animation_suspended(value: bool) -> bool:
	if retired or is_queued_for_deletion() or not is_inside_tree() or not _actor_install.is_empty():
		return false
	if not is_instance_valid(rigs) or rigs.get_script() != Rigs or rigs.get_parent() != self:
		return false
	var entry: Dictionary = rigs.entities.get(object_id, {})
	var rig_root: Node3D = entry.get("root")
	if rigs.entities.size() != 1 or not is_instance_valid(rig_root) or rig_root.is_queued_for_deletion() or rig_root.get_parent() != self:
		return false
	if value:
		if is_visible_in_tree() or renderer_disclosure_opacity() != 0.0:
			return false
		# Only the actor's own rig and its internal attachments share this lifetime.
		for attachment: Dictionary in entry.attachments:
			if attachment.has("external_anchor"):
				return false
		for graph in reference_graphs:
			if graph != null:
				return false
	rigs.set_pose_advancement_suspended(value)
	return true

func set_animation(code: int,speed: float=1.0,loop: Variant=null) -> void:
	if is_instance_valid(rigs): rigs.set_playback(object_id,code,speed,loop)
func set_renderer_alpha(value: float,model_indices: Array=[0],gob_flag18: bool=false,colour_shift: bool=true) -> bool:
	return not retired and actor_alpha!=null and actor_alpha.set_alpha(value,model_indices,gob_flag18,colour_shift)
func set_renderer_visibility_fade_word(word: int) -> bool:
	return not retired and actor_alpha != null and actor_alpha.set_visibility_fade_word(word)

func renderer_disclosure_opacity() -> float:
	return actor_alpha.disclosure_opacity if actor_alpha != null else 1.0

func set_renderer_disclosure_opacity(value: float) -> bool:
	return not retired and actor_alpha != null and actor_alpha.set_disclosure_opacity(value)

func start_renderer_disclosure_fade(target: float, from: float = -1.0) -> Tween:
	if (retired or not is_inside_tree() or actor_alpha == null or actor_alpha.closed or actor_alpha.models.is_empty()
			or not is_finite(target) or not is_finite(from)):
		return null
	_cancel_renderer_disclosure_fade()
	var initial := renderer_disclosure_opacity() if from < 0.0 else clampf(from, 0.0, 1.0)
	var destination := clampf(target, 0.0, 1.0)
	if initial == destination:
		set_renderer_disclosure_opacity(initial)
		return null
	var tween := create_tween()
	_renderer_disclosure_tween = tween
	if not set_renderer_disclosure_opacity(initial) or _renderer_disclosure_tween != tween:
		tween.kill()
		return null
	tween.set_pause_mode(Tween.TWEEN_PAUSE_BOUND)
	tween.tween_method(set_renderer_disclosure_opacity, initial, destination, absf(destination - initial) * 2.0).set_trans(Tween.TRANS_LINEAR)
	return tween

func _cancel_renderer_disclosure_fade() -> void:
	if _renderer_disclosure_tween != null:
		_renderer_disclosure_tween.kill()
		_renderer_disclosure_tween = null

func renderer_alpha_model_indices() -> Array[int]:
	return renderer_alpha_primary_models.duplicate() if not retired else []
func set_renderer_vector(channel: int,value: Variant,model_indices: Array=[0],request_glow: Variant=null) -> bool:
	return not retired and actor_alpha!=null and actor_alpha.set_vector(channel,value,model_indices,request_glow)
func set_renderer_effect_highlight(value: Variant,model_indices: Array) -> bool:
	return set_renderer_vector(3,value,model_indices,true)
func set_presentation_draw_enabled(value: bool,model_indices: Array=[0]) -> bool:
	return not retired and actor_alpha!=null and actor_alpha.set_presentation_draw_enabled(value,model_indices)
func snapshot() -> Dictionary:
	return {"models":model_names.duplicate(),"meshes":meshes.size(),"rigs":rigs.stats.duplicate(true) if is_instance_valid(rigs) else {},"failure":failure,"unattached_equipment":unattached_equipment.duplicate(true),"unattached_appearance":unattached_appearance.duplicate(true),"actor_alpha":actor_alpha.snapshot() if actor_alpha!=null else {"enabled":false}}
func retain_decoded_data() -> Dictionary:
	# Keep only immutable parser/rig source graphs alive through main-thread
	# teardown. Their final destruction can then run on the data-disposal worker.
	# Never transfer scene Parts, animation players, materials or native owners.
	var sources: Array=[]; var skin_sources: Array=[]
	if is_instance_valid(rigs) and rigs.entities.has(object_id):
		for model in rigs.entities[object_id].models:
			if model.has("asset_source"): sources.append(model.asset_source)
		for skin in rigs.entities[object_id].get("skins",[]):
			if skin.has("source"): skin_sources.append(skin.source)
	var payload: Dictionary={}
	if not sources.is_empty(): payload.rig_sources=sources
	if not skin_sources.is_empty(): payload.skin_sources=skin_sources
	return payload
func retire() -> void:
	cancel_install()
	if retired: return
	retired=true
	_cancel_renderer_disclosure_fade()
	renderer_alpha_primary_models.clear()
	if actor_alpha!=null:actor_alpha.close();actor_alpha=null
	if is_instance_valid(rigs):
		for listener in emitter_listeners:
			if rigs.model_event.is_connected(listener): rigs.model_event.disconnect(listener)
	emitter_listeners.clear()
	if is_instance_valid(rigs): rigs.forget_entity(object_id)
	registry.meshes_by_name.clear(); meshes.clear(); model_names.clear(); source_dependencies.clear(); reference_graphs.clear(); unattached_equipment.clear();unattached_appearance.clear(); impact_parts.clear(); impact_lookup.clear(); random_part_model.clear(); equipment_models.clear(); equipment_visuals.clear(); equipment_colour_scopes.clear(); body_model_scopes.clear(); queue_free()
