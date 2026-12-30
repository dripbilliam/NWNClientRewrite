extends Node3D
signal equipment_colour_changed(slot: int,scope: int,rgb: Variant)
const MODEL_RESREF_META := &"native_model_resref"
const ColourScopes=preload("res://systems/native_data/model_colour_scopes.gd")
const StockAppendTree=preload("res://systems/native_render/native_stock_append_model_tree.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const VisualCurve=preload("res://systems/native_data/visual_curve.gd")
# Game-side Parts retain authored anchors and picking geometry. CX owns all draw resources.
const ActorModel=preload("res://systems/native_data/actor_model.gd")
const Rigs=preload("res://systems/model_rigs.gd")
const MeshProvenance=preload("res://systems/native_render/visibility/mesh_provenance.gd")
const ActorAlpha=preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")
var actor_alpha_enabled:=false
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
var _equipment_colours_dirty := false
var body_model_scopes: Dictionary={}
var _visual_scale_input: Variant
var _visual_scale_source: Dictionary={}
var _visual_scale_curve: Dictionary={}
var _visual_base_scale:=Vector3.ONE
var _visual_scale:=1.0
# The gameplay owner schedules one publication for any number of updates.
# Only the native scene retains and compares the last submitted transform.
var alloy_pose_pending := false

func renderer_visual_scale() -> float:
	return _visual_scale

func sync_creature_visual_scale(input: Variant,world_timer: Variant=null, timer_query: Callable=Callable()) -> void:
	var source := _visual_scale_source
	if is_same(input,_visual_scale_input):
		if _visual_scale_curve.is_empty() or int(_visual_scale_curve.kind)==0:return
	else:
		var root: Variant=null
		if input is Dictionary:
			root=input.get("legacy")
			if root==null:
				for entry in input.get("entries",[]):
					if int(entry.key)==0:root=entry.value;break
		source = {}
		if root is Dictionary and not root.get("identity",false):
			var channels: Array=root.get("channels",[])
			if not channels.is_empty() and channels[0] is Dictionary:source=channels[0]
	# A world-time curve needs its owning calendar both at admission and on
	# every sample. Do not consume a new input during an area transition.
	if timer_query.is_valid() and int(source.get("type",0)) == 1 and int(source.get("duration",0)) != 0:
		world_timer = timer_query.call()
		if world_timer == null: return
	_visual_scale_input = input
	if source!=_visual_scale_source:
		_visual_scale_source=source
		_visual_scale_curve=VisualCurve.copy_channel(source,0,world_timer) if not source.is_empty() else {}
	var value:=1.0 if _visual_scale_curve.is_empty() else VisualCurve.sample(_visual_scale_curve,world_timer)
	if not is_finite(value) or value==_visual_scale:return
	# Scope zero adjusts the rendered model and its children. The published
	# movement position and the authored scales inside the rig stay intact.
	if _visual_scale==1.0:_visual_base_scale=scale
	_visual_scale=value
	alloy_pose_pending = true
	scale=_visual_base_scale*value
	if is_instance_valid(rigs) and rigs.entities.has(object_id):
		rigs.entities[object_id]["wearer_visual_scale"]=value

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

func admitted_pieces(pieces: Array, models: Array = []) -> Array:
	# The unbundled model inputs follow exactly the same attachment decisions
	# as the actor. Preserve order, including repeated models on distinct parts.
	var kept: Array = []
	var accepted: Array=[]; var anchors: Dictionary={}
	var right_primary := -1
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
		var parent_model := -1 if index == 0 else 0
		var parent_part := -1
		# The gameplay rig can have a physical parent on an earlier body
		# piece. Leave the native graft on the wearer with its exact socket.
		if index > 0 and piece.get("graft", false) and not anchor.is_empty() and not anchors.has(anchor):
			var physical := _earlier_body_anchor(accepted, anchor)
			if not physical.is_empty():
				piece = piece.duplicate()
				piece.anchor_part = physical
		elif index > 0 and piece.get("optional_appearance_anchor", false) and not anchor.is_empty() and not anchors.has(anchor):
			var source := _earlier_body_anchor(accepted, anchor)
			if source.is_empty():
				var bundle: Dictionary = piece.get("bundle", {})
				unattached_appearance.append({"model":bundle.get("resource_name", bundle.get("value", {}).get("name","")),
					"anchor":anchor, "reason":"Optional appearance attachment has no matching physical part"})
				continue
			parent_model = source[0]
			parent_part = source[1]
		# Select the physical owner once for the rig and CX. A bow's other
		# components attach to the primary model's root, away from the hand.
		if StockAppendTree.dropped_compound_secondary(piece):
			parent_part = 0
		elif int(piece.get("equipmentSlot", 0)) == 16:
			if right_primary < 0:
				right_primary = accepted.size()
			elif piece.get("nativeVisualScope") in [254,253] and StockAppendTree.bow_attachment(piece) \
					and accepted[right_primary].get("nativeVisualScope") == 255 and StockAppendTree.bow_attachment(accepted[right_primary]):
				parent_model = right_primary
				parent_part = 0
		if parent_part >= 0:
			piece = piece.duplicate()
			piece.anchor_part = [parent_model, parent_part]
		accepted.append(piece)
		if not models.is_empty():
			var input: Dictionary = models[index]
			input.parent_model = parent_model
			if parent_part == 0: input.anchor = "root"
			kept.append(input)
	# Keep the exact producer array in the stream. Only the admitted rows
	# survive. A gameplay bundle never enters the native model list.
	if kept.size() != models.size(): models.assign(kept)
	return accepted
# Check the original order before attachment filtering or creating any rig nodes.
# A CX creature has a model plan. A door or animated placeable has a single
# appearance-table resref. Neither can borrow a cached Godot material bundle.
func _validate_actor_materials(pieces: Array, plan: Array) -> bool:
	if plan.is_empty():
		var placement: Variant = get_meta(MODEL_RESREF_META, "")
		if not placement is String or placement.is_empty() or pieces.size() != 1:
			failure = "Missing Alloy model placement for animated object"
			return false
	elif plan.size() != pieces.size() or has_meta(MODEL_RESREF_META):
		failure = "Alloy actor model plan does not match the prepared pieces"
		return false
	for piece: Dictionary in pieces:
		var bundle: Dictionary = piece.bundle
		var owned: Variant = bundle.get("alloy_actor_materials", false)
		if not owned is bool or not owned:
			failure = "Actor material owner does not match the Alloy model plan"
			return false
		if not ActorModel.gameplay_bundle(bundle):
			failure = "Alloy actor requires gameplay-only model data"
			return false
	return true

func install(pieces: Array,shared_pool,id: int,maps: Dictionary,initial_animation: int=0,animation_context: Dictionary={},native_models: Array=[]) -> bool:
	if rigs!=null or retired or pieces.is_empty(): failure="Native actor owner is unavailable/already used"; return false
	if not _validate_actor_materials(pieces, native_models): return false
	if actor_alpha_enabled:actor_alpha=ActorAlpha.new()
	var began:=Timing.begin()
	object_id=id
	pieces=admitted_pieces(pieces, native_models)
	renderer_alpha_primary_models=ActorAlpha.primary_model_indices(pieces)
	var nodes: Array=[]; var models: Array=[]; var assets: Array=[]; var bindings: Array=[]; var anchors: Dictionary={}; var attachments: Array=[]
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
			if piece.has("anchor_part"):
				var source: Array = piece.anchor_part
				parent = int(models[source[0]].parts[source[1]])
			elif anchor_name.is_empty(): parent=0
			elif not anchors.has(anchor_name): failure="Original actor attachment anchor is absent: "+anchor_name; holder.free(); return false
			else: parent=int(anchors[anchor_name])
		var root_index:=nodes.size(); var scale_value:=float(piece.get("scale",1.0))
		var physical_parent:=parent if parent>0 else int(models[0].parts[0]) if model_index>0 else -1
		if str(piece.get("attachment",""))=="pq":
			attachments.append({"node":root_index,"anchor":parent,"scale":[scale_value,scale_value,scale_value]}); parent=-1
		nodes.append({"name":str(model.name)+"_owner","parent":parent,"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[scale_value,scale_value,scale_value]})
		var converted:=asset(model); var parts: Array=[]
		if converted.is_empty(): failure="Native worker rig preparation is absent"; holder.free(); return false
		for index in model.nodes.size():
			var row: Dictionary=model.nodes[index]; var original_parent:=int(row.parent); var target:=nodes.size(); parts.append(target)
			if original_parent>=index or original_parent< -1: failure="Original actor physical parent is invalid"; holder.free(); return false
			var rest: Dictionary=converted.defaults[index]
			impact_parts.append({"index":target,"parent":parts[original_parent] if original_parent>=0 else physical_parent,"name":str(row.name),"area":row.mesh.get("native_area") if (int(row.flags)&0x21)==0x21 or int(row.flags)==0 and not row.mesh.is_empty() else 0.0,"model":model_index})
			if not impact_lookup.has(str(row.name).to_lower()): impact_lookup[str(row.name).to_lower()]=target
			nodes.append({"name":row.name,"parent":root_index if original_parent<0 else parts[original_parent],"position":rest.position,"quaternion":rest.quaternion,"scale":rest.scale,"visible":true})
			if model_index==0 and not anchors.has(str(row.name).to_lower()): anchors[str(row.name).to_lower()]=target
			if not _install_actor_mesh(shared_pool, piece, row, provenance, model_index, index, target, holder, bindings):
				holder.free()
				return false
		assets.append(converted)
		models.append(_rig_model_source(piece, converted, parts, model_index, maps, initial_animation))
	var source:={"id":id,"nodes":nodes,"models":models,"attachments":attachments,"clipMap":maps.get("0",{}),"sideMaps":maps,"animationSource":0,"context":animation_context,"bodyType":int(animation_context.get("fieldDE",0)),"model18":pieces.any(func(piece):return int(piece.get("partIndex",-1))==18)}
	_configure_look(animation_context)
	Timing.finish("actor_install_bindings_ms",began); began=Timing.begin()
	rigs=Rigs.new()
	rigs.set_meta("_nwn_rig_phase_owner", true)
	add_child(rigs)
	rigs.configure(registry,{id:self},{"rigs":{"version":1,"assets":assets,"entities":[source]},"meshes":bindings})
	Timing.finish("actor_install_rigs_ms",began); began=Timing.begin()
	if not rigs.stats.failures.is_empty(): failure=str(rigs.stats.failures); holder.queue_free(); return false
	for source_row in provenance:
		var part: Node3D=rigs.node_at(id,int(source_row.node))
		_publish_actor_source(part, source_row)
	holder.queue_free()
	Timing.finish("actor_install_helpers_ms",began)
	# Publish the same readiness flag as the final cooperative install step.
	installation_complete=true
	return true

var _actor_install: Dictionary={}
var installation_complete:=false
var installation_steps:=0
var installation_max_step_us:=0
func begin_install(pieces: Array,shared_pool,id: int,maps: Dictionary,initial_animation: int=0,animation_context: Dictionary={},native_models: Array=[]) -> bool:
	if rigs!=null or retired or pieces.is_empty() or not _actor_install.is_empty() or OS.get_thread_caller_id()!=OS.get_main_thread_id():failure="Native actor owner is unavailable/already used";return false
	if not _validate_actor_materials(pieces, native_models): return false
	if actor_alpha_enabled:actor_alpha=ActorAlpha.new()
	object_id=id;pieces=admitted_pieces(pieces, native_models);renderer_alpha_primary_models=ActorAlpha.primary_model_indices(pieces)
	var holder:=Node3D.new();add_child(holder)
	_actor_install={"pieces":pieces,"pool":shared_pool,"id":id,"maps":maps,"initial_animation":initial_animation,"animation_context":animation_context,"holder":holder,"phase":"model","model_index":0,"index":0,"nodes":[],"models":[],"assets":[],"bindings":[],"anchors":{},"attachments":[],"provenance":[],"current":{}}
	return true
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
		if piece.has("anchor_part"):
			var source: Array = piece.anchor_part
			parent = int(models[source[0]].parts[source[1]])
		elif anchor_name.is_empty(): parent=0
		elif not anchors.has(anchor_name): failure="Original actor attachment anchor is absent: "+anchor_name; holder.free(); return false
		else: parent=int(anchors[anchor_name])
	var root_index:=nodes.size(); var scale_value:=float(piece.get("scale",1.0))
	var physical_parent:=parent if parent>0 else int(models[0].parts[0]) if model_index>0 else -1
	if str(piece.get("attachment",""))=="pq":
		attachments.append({"node":root_index,"anchor":parent,"scale":[scale_value,scale_value,scale_value]}); parent=-1
	nodes.append({"name":str(model.name)+"_owner","parent":parent,"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[scale_value,scale_value,scale_value]})
	var converted:=asset(model); var parts: Array=[]
	if converted.is_empty(): failure="Native worker rig preparation is absent"; holder.free(); return false
	state.current={"piece":piece,"bundle":bundle,"model":model,"converted":converted,"parts":parts,"root_index":root_index,"physical_parent":physical_parent};state.index=0;return true
func _install_model_part(state: Dictionary) -> bool:
	var shared_pool=state.pool
	var nodes: Array=state.nodes
	var bindings: Array=state.bindings
	var anchors: Dictionary=state.anchors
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
	if not _install_actor_mesh(shared_pool, state.current.piece, row, provenance, model_index, index, target, holder, bindings):
		holder.free()
		return false
	return true

func _install_actor_mesh(shared_pool, piece: Dictionary, row: Dictionary, provenance: Array, model_index: int, index: int,
		target: int, holder: Node3D, bindings: Array) -> bool:
	var bundle: Dictionary = piece.bundle
	var data: Dictionary = row.mesh
	var source_facts: Dictionary = MeshProvenance.capture(bundle, row, index, model_index) if not data.is_empty() else {}
	if not source_facts.is_empty():
		# Physical source metadata still serves gameplay and resource invalidation.
		# Absence from a Godot texture cache says nothing about CX availability.
		source_facts.texture_resolution = "not_available"
		source_facts.missing_texture = null
		provenance.append({"node":target, "facts":source_facts})
	if data.is_empty() or not data.get("render", false) or data.indices.is_empty(): return true
	var model: Dictionary = bundle.value
	if row.features.has("skin") and not row.has("skin"):
		failure = "Original ASCII skin data requires native decoding: " + str(model.name)
		return false
	var geometry = shared_pool.hidden_geometry(bundle.sha256, index, data)
	if geometry == null: failure = shared_pool.failure; return false
	var mesh := MeshInstance3D.new()
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.name = "actor_mesh_" + str(object_id) + "_" + str(bindings.size())
	mesh.visible = float(row.get("alpha", 1)) > 0
	mesh.set_meta("native_source_part_index", index)
	mesh.set_meta("native_source_model_index", model_index)
	mesh.set_meta("native_mesh_source", source_facts)
	# Rig bindings and EntityRegistry keep a typed anchor, with only the
	# shared CPU triangles. No draw surface, skeleton, material or caster.
	mesh.layers = 0
	# This anchor never has a Godot mesh. Keep its live global transform for
	# CPU hits without queuing transform notifications for an empty draw RID.
	mesh.set_notify_transform(false)
	mesh.set_meta("native_pick_geometry", geometry)
	mesh.set_meta("native_pick_bounds", geometry.bounds)
	if not source_facts.is_empty(): provenance.back().pick_geometry = geometry
	holder.add_child(mesh)
	meshes.append(mesh)
	registry.meshes_by_name[str(mesh.name)] = mesh
	var binding := {"name":str(mesh.name), "objectId":object_id, "rigNode":target, "rigLocal":{"position":[0.0,0.0,0.0],"quaternion":[0.0,0.0,0.0,1.0],"scale":[1.0,1.0,1.0]}}
	bindings.append(binding)
	return true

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
	rigs=Rigs.new()
	rigs.set_meta("_nwn_rig_phase_owner", true)
	add_child(rigs)
	return rigs.begin_configure(registry,{id:self},{"rigs":{"version":1,"assets":assets,"entities":[source]},"meshes":bindings})
func _publish_actor_source(part: Node3D, source_row: Dictionary) -> void:
	if not is_instance_valid(part): return
	part.set_meta("native_mesh_source", source_row.facts)
	# Stock scene picks query the physical Part directly when there is no
	# rendered surface. Share the exact geometry registered on its anchor.
	if source_row.has("pick_geometry"): part.set_meta("native_pick_geometry", source_row.pick_geometry)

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
			"provenance":
				if index >= state.provenance.size():
					state.holder.queue_free()
					rigs.set_process(not rigs.idle_suspended)
					_actor_install = {}
					installation_complete = true
				else:
					var source_row: Dictionary = state.provenance[index]
					_publish_actor_source(rigs.node_at(object_id, int(source_row.node)), source_row)
					state.index += 1
		units+=1
		if not accepted:cancel_install();break
	var elapsed:=Time.get_ticks_usec()-began;installation_steps+=1;installation_max_step_us=maxi(installation_max_step_us,elapsed)
	return {"status":"failed" if not accepted else "ready" if installation_complete else "pending","reason":failure,"units":units,"step_us":elapsed}
func cancel_install() -> void:
	if _actor_install.is_empty():return
	var state: Dictionary=_actor_install;_actor_install={}
	if actor_alpha!=null:actor_alpha.close();actor_alpha=null
	if is_instance_valid(rigs):
		rigs.cancel_configure()
		var entry: Dictionary=rigs.entities.get(object_id,{})
		rigs.forget_entity(object_id)
		if not entry.is_empty() and is_instance_valid(entry.root):entry.root.free()
		rigs.free();rigs=null
	if is_instance_valid(state.holder):state.holder.free()
	renderer_alpha_primary_models.clear();registry.meshes_by_name.clear();meshes.clear();model_names.clear();source_dependencies.clear();unattached_equipment.clear();unattached_appearance.clear();impact_parts.clear();impact_lookup.clear();equipment_models.clear();equipment_visuals.clear();equipment_colour_scopes.clear();body_model_scopes.clear()
func _exit_tree() -> void:
	_cancel_renderer_disclosure_fade()
	if not _actor_install.is_empty():cancel_install()

func _configure_look(context: Dictionary) -> void:
	look_part = context.get("look_part", "head_g")
	look_index = impact_lookup.get(look_part, -1)
	look_enabled = look_index >= 0 and context.has("look_arcs")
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
	_equipment_colours_dirty = true
	equipment_colour_changed.emit(slot,scope,rgb)
	return true

func publish_equipment_colours(generation: int, admitted := false) -> String:
	if not _equipment_colours_dirty and not admitted: return ""
	for slot in equipment_colour_scopes:
		var rgb: Variant = ColourScopes.selected(equipment_colour_scopes[slot])
		if rgb == null:
			if admitted: continue
			rgb = [1.0, 1.0, 1.0]
		for piece in equipment_models[slot]:
			var error: String = ClassDB.class_call_static(&"NwnAlloy", &"equipment_colour",
					generation, object_id, piece, rgb[0], rgb[1], rgb[2])
			if not error.is_empty(): return error
	_equipment_colours_dirty = false
	return ""

func equipment_colour_state(slot: int) -> Dictionary:
	return equipment_colour_scopes[slot].duplicate(true) if equipment_colour_scopes.has(slot) else ColourScopes.create()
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
	rigs.set_pose_advancement_suspended(value)
	return true

func set_animation(code: int,speed: float=1.0,loop: Variant=null) -> void:
	if is_instance_valid(rigs): rigs.set_playback(object_id,code,speed,loop)
func set_renderer_alpha(value: float,model_indices: Array=[0],gob_flag18: bool=false,colour_shift: bool=true) -> bool:
	return not retired and actor_alpha!=null and actor_alpha.set_alpha(value,model_indices,gob_flag18,colour_shift)
func set_renderer_visibility_fade_word(word: int) -> bool:
	return not retired and actor_alpha != null and actor_alpha.set_visibility_fade_word(word)

func watch_draw_admission(listener: Callable) -> void:
	if actor_alpha != null: actor_alpha.watch_draw_admission(listener)

func presentation_draw_enabled() -> bool:
	return actor_alpha == null or actor_alpha.root_draw_enabled()

func renderer_disclosure_opacity() -> float:
	return actor_alpha.disclosure_opacity if actor_alpha != null else 1.0

func set_renderer_disclosure_opacity(value: float) -> bool:
	if retired or actor_alpha == null or not actor_alpha.set_disclosure_opacity(value): return false
	alloy_pose_pending = true
	return true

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
	var sources: Array=[]
	if is_instance_valid(rigs) and rigs.entities.has(object_id):
		for model in rigs.entities[object_id].models:
			if model.has("asset_source"): sources.append(model.asset_source)
	var payload: Dictionary={}
	if not sources.is_empty(): payload.rig_sources=sources
	return payload
func retire() -> void:
	cancel_install()
	if retired: return
	retired=true
	_cancel_renderer_disclosure_fade()
	renderer_alpha_primary_models.clear()
	if actor_alpha!=null:actor_alpha.close();actor_alpha=null
	if is_instance_valid(rigs): rigs.forget_entity(object_id)
	registry.meshes_by_name.clear(); meshes.clear(); model_names.clear(); source_dependencies.clear(); unattached_equipment.clear();unattached_appearance.clear(); impact_parts.clear(); impact_lookup.clear(); random_part_model.clear(); equipment_models.clear(); equipment_visuals.clear(); equipment_colour_scopes.clear(); body_model_scopes.clear(); queue_free()
