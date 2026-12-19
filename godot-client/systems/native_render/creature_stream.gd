extends Node3D
const StockGobShadow=preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const StockAppendTree=preload("res://systems/native_render/native_stock_append_model_tree.gd")
const HeldReflection:=preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Assets=preload("res://systems/native_data/asset_service.gd")
const DEFAULT_ASSET_WORKERS:=32
const Appearance=preload("res://systems/native_data/creature_appearance.gd")
const Items=preload("res://systems/native_data/item_appearance.gd")
const Lookup=preload("res://systems/native_data/animation_lookup.gd")
const Actor=preload("res://systems/native_render/actor_instance.gd")
const Priority=preload("res://systems/native_render/stream_priority.gd")
const Template=preload("res://systems/native_render/model_template.gd")
const LiveCatalog=preload("res://systems/native_data/resource_catalog.gd")
const ACTOR_RULES_META:=&"native_actor_stream_rules"
const ACTOR_RULE_TABLES: Array[String]=[
	"appearance","racialtypes","gender","phenotype","capart","parts_robe",
	"tailmodel","wingmodel","cloakmodel","baseitems","parts_chest",
]
const PreviewRigHandoff := preload("res://systems/native_data/preview_rig_handoff.gd")
var capture_preview_model_ticket := false
var preview_appearance_recipe: Array = []
var preview_model_tickets: Dictionary = {}

func arm_preview_handoff(selected_source_digest: String) -> void:
	var proofs := {}
	for key in bundles:
		var proof: Dictionary = bundles[key].get("preview_model_ticket", {})
		if proof.is_empty(): continue
		proofs[key] = proof
	PreviewRigHandoff.arm(catalog,preview_appearance_recipe,proofs,selected_source_digest)

var _actor_rules_scope: Array=[]
var _borrowed_actor_rules:=false
var _planning_active:=false
var _planning_cursor:=0
var _actor_pending: Dictionary={}
var publication_keys: Dictionary={}
func publication_current(id: int) -> bool:
	if publication_keys.is_empty():return true
	return is_instance_valid(admission_parent) and not admission_parent.closed and not admission_parent.retiring and admission_parent.desired.has(id) and str(admission_parent.desired[id].key)==str(publication_keys.get(id,""))
func cancel_actor_publication() -> void:
	if _actor_pending.is_empty():return
	var actor=_actor_pending.actor;_actor_pending={}
	if is_instance_valid(actor):actor.cancel_install();actor.retire()
func resume_actor_publication() -> void:
	var began:=Time.get_ticks_usec();var attempts:=0;var callback_budget:=Template.callback_budget(pool)
	while not _actor_pending.is_empty():
		var state: Dictionary=_actor_pending;var plan: Dictionary=state.plan;var priority:=int(plan.id)==controlled_priority
		if not publication_current(int(plan.id)):cancel_actor_publication();stats.stale_publications=int(stats.get("stale_publications",0))+1;return
		if entry_resume_publication_allowed.is_valid() and not entry_resume_publication_allowed.call(int(plan.id)):return
		if attempts>0 and Time.get_ticks_usec()-began>=callback_budget:return
		if pool.has_method("can_publish") and not pool.can_publish(priority):return
		var unit_began:=Time.get_ticks_usec();var actor=state.actor;var budget_owner=pool
		var progress: Dictionary=actor.install_step(32,Template.step_budget(budget_owner));attempts+=1
		# A helper's _ready() can retire this scope, cancel it, or replace it.
		# Charge that work to its original ledger without publishing stale state.
		if closed or not is_same(_actor_pending,state) or not publication_current(int(plan.id)):
			if is_same(_actor_pending,state):cancel_actor_publication()
			if budget_owner.has_method("construction_finished"):budget_owner.construction_finished(unit_began)
			elif budget_owner.has_method("publication_finished"):budget_owner.publication_finished(unit_began,priority)
			return
		if progress.status=="pending":
			var elapsed:=(Time.get_ticks_usec()-unit_began)/1000.0;stats.publication_ms+=elapsed;stats.max_publication_ms=maxf(stats.max_publication_ms,elapsed);state.cpu_ms+=elapsed;state.max_step_ms=maxf(state.max_step_ms,elapsed)
			if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"):pool.publication_finished(unit_began,priority)
			continue
		if progress.status=="failed":object_failed(int(plan.id),actor.failure);actor.retire()
		else:_finish_actor(plan,actor)
		var elapsed:=(Time.get_ticks_usec()-unit_began)/1000.0;stats.publication_ms+=elapsed;stats.max_publication_ms=maxf(stats.max_publication_ms,elapsed);state.cpu_ms+=elapsed;state.max_step_ms=maxf(state.max_step_ms,elapsed)
		stats.publications.append({"id":plan.id,"ms":state.cpu_ms,"latency_ms":(Time.get_ticks_usec()-int(state.began))/1000.0,"max_step_ms":state.max_step_ms,"meshes":actor.meshes.size(),"success":progress.status=="ready","staged":true})
		_actor_pending={}
		if pool.has_method("publication_finished"):pool.publication_finished(unit_began,priority)
func _finish_actor(plan: Dictionary,actor) -> void:
	if actor.alloy_object_references:
		alloy_creature_models[int(plan.id)] = plan.pieces
	if plan.has("combat_actor"):actor.set_meta("native_combat_actor",plan.combat_actor)
	actor.position=plan.position;actor.rotation.y=plan.rotation;actor.set_meta("world_object_id",plan.id);actors[plan.id]=actor
	for diagnostic in actor.unattached_equipment + actor.unattached_appearance:
		var warning: Dictionary=diagnostic.duplicate(true);warning.id=plan.id;stats.warnings.append(warning)
	actor.set_meta("native_movement",plan.get("movement",{}))
	stats["rendered_creatures" if int(plan.kind)==5 else "rendered_items"]+=1;stats.skin_meshes+=int(actor.rigs.stats.skin_meshes);stats.meshes+=actor.meshes.size()
	stats.skin_prepared_meshes+=int(actor.rigs.stats.skin_prepared_meshes);stats.skin_main_meshes+=int(actor.rigs.stats.skin_main_meshes)
func begin_planning() -> void:
	_planning_active=true;_planning_cursor=0
func planning_step() -> bool:
	if not _planning_active:return true
	var began:=Time.get_ticks_usec();var units:=0
	var plans_before:=plans.size()
	while _planning_cursor<objects.size() and units<32:
		if units>0 and Time.get_ticks_usec()-began>=1500:break
		if pool!=null and pool.has_method("can_publish") and not pool.can_publish(_planning_cursor==0 and int(objects[_planning_cursor].id)==controlled_priority):break
		var unit_began:=Time.get_ticks_usec()
		var object: Dictionary=objects[_planning_cursor]
		if publication_current(int(object.id)):
			if _borrowed_actor_rules and not revalidate_borrowed_actor_rules():
				if pool!=null and pool.has_method("construction_finished"):pool.construction_finished(unit_began)
				return false
			_plan_object(object)
		else:
			stats.stale_plans=int(stats.get("stale_plans",0))+1
		_planning_cursor+=1;units+=1
		if pool!=null and pool.has_method("construction_finished"):pool.construction_finished(unit_began)
	if plans.size()!=plans_before:priority_dirty=true
	if _planning_cursor<objects.size():return false
	_planning_active=false;_planning_cursor=0;objects.clear();stats.plans_built_ms=Time.get_ticks_usec()/1000.0;return true
var priority_origin:=Vector3.ZERO
var has_priority_origin:=false
var priority_dirty:=false
var controlled_priority:=-1
func set_priority_origin(value: Vector3) -> void:
	if not value.is_finite() or has_priority_origin and priority_origin.distance_squared_to(value)<4.0: return
	priority_origin=value; has_priority_origin=true; priority_dirty=true
func refresh_priority() -> void:
	if not priority_dirty or not has_priority_origin: return
	priority_dirty=false
	Priority.sort_rows(plans,priority_origin)
	for index in plans.size():
		if int(plans[index].id)==controlled_priority: plans.push_front(plans.pop_at(index)); break
	var names: Array=[]
	for plan in plans:
		for piece in plan.pieces:
			if not names.has(piece.key): names.append(piece.key)
	var ranks: Dictionary={}
	for index in names.size(): ranks[names[index]]=index
	waiting.sort_custom(func(a,b):return int(ranks.get(a,2147483647))<int(ranks.get(b,2147483647)))
	assets.prioritize(Priority.request_order(model_jobs,names))
var assets
var initial_asset_worker_limit:=-1
var _ordinary_asset_worker_limit:=0
var catalog
var pool
var objects: Array=[]
var tables: Dictionary={}
var table_jobs: Dictionary={}
var model_jobs: Dictionary={}
var model_specs: Dictionary={}
var bundles: Dictionary={}
var actors: Dictionary={}
# Ordered original inputs are held by this stream only until keyed
# world adoption. There are no rig nodes or model bundles in this array.
var alloy_creature_models: Dictionary[int, Array] = {}
var waiting: Array=[]
var plans: Array=[]
var done:=false
var use_skeleton:=false
var render_cloaks_query: Callable
var recover_invalid_visuals := false
var admission_parent: Node3D
var entry_publication_allowed: Callable
var entry_resume_publication_allowed: Callable
var entry_resident_plan_only := false
var closed:=false
var stats:={"planned_creatures":0,"rendered_creatures":0,"planned_items":0,"rendered_items":0,"model_jobs":0,"skin_meshes":0,"skin_prepared_meshes":0,"skin_main_meshes":0,"meshes":0,"publication_ms":0.0,"max_publication_ms":0.0,"publications":[],"errors":[],"scope_errors":[],"object_failures":{},"warnings":[],"memory_hits":0,"worker_ms":0.0,"jobs":[]}
func object_failed(id: int,reason: String,model: String="",causes: Array=[]) -> void:
	var diagnostic:={"id":id,"reason":reason}
	if not model.is_empty(): diagnostic.model=model
	if not causes.is_empty(): diagnostic.causes=causes
	stats.errors.append(diagnostic); stats.object_failures[id]=diagnostic
func configure(source,shared_pool,snapshot: Array,area_id: int,cache_path: String,priority_id: int=-1) -> void:
	catalog=source; pool=shared_pool; controlled_priority=priority_id
	stats.configured_ms=Time.get_ticks_usec()/1000.0; stats.table_jobs=[]
	stats.actor_rule_cache_hit=false
	stats.actor_rule_cache_invalidations=0
	stats.model_requests_before_planning_complete=0
	for object in snapshot:
		if int(object.get("areaId",-1))==area_id and not object.get("replicationRemoved",false) and int(object.get("objectType",0)) in [5,6]:
			if int(object.id)==priority_id: objects.push_front(object)
			else: objects.append(object)
	assets=Assets.new(); add_child(assets);assets.configure(catalog);assets.completion_pool=pool; assets.cache_directory=cache_path; assets.completed.connect(prepared)
	assets.capture_preview_model_ticket=capture_preview_model_ticket
	_ordinary_asset_worker_limit=DEFAULT_ASSET_WORKERS
	assets.maximum_workers=initial_asset_worker_limit if initial_asset_worker_limit>=0 else _ordinary_asset_worker_limit
	assets.high_priority=objects.any(func(object):return int(object.id)==controlled_priority)
	_actor_rules_scope=current_actor_rules_scope()
	if not _actor_rules_scope.is_empty():
		var saved: Dictionary=catalog.get_meta(ACTOR_RULES_META,{})
		if saved.get("scope",[])==_actor_rules_scope:
			tables=saved.tables
			_borrowed_actor_rules=Template.cooperative(pool)
			stats.actor_rule_cache_hit=true
			complete_actor_rules()
			return
		if not saved.is_empty() and not entry_resident_plan_only:catalog.remove_meta(ACTOR_RULES_META)
	if not entry_resident_plan_only: request_actor_rules(_actor_rules_scope)
func entry_model_requests_submitted(id: int) -> bool:
	if closed or controlled_priority != id or not is_instance_valid(assets) or not publication_current(id): return false
	if _planning_active or not table_jobs.is_empty() or not waiting.is_empty() or not assets.pending.is_empty() or int(stats.model_jobs) == 0:
		return false
	if not _actor_pending.is_empty() and int(_actor_pending.plan.id) == id: return true
	for plan in plans:
		# A failed cloak may still request replacement body pieces.
		if int(plan.id) == id: return not plan.has("cloak_key")
	return actors.has(id)

func restore_asset_worker_limit() -> void:
	assets.maximum_workers=_ordinary_asset_worker_limit
func request_actor_rules(scope: Array) -> void:
	_actor_rules_scope=scope
	tables={}
	for name in ACTOR_RULE_TABLES:
		var request_id: int=assets.request(name,2017,"2da",{"immutable_source":true})
		if request_id>=0:table_jobs[request_id]=name
		else:actor_rule_failed(name,assets.failure)
	if table_jobs.is_empty():complete_actor_rules()
func revalidate_borrowed_actor_rules() -> bool:
	_borrowed_actor_rules=false
	var current:=current_actor_rules_scope()
	if _actor_rules_scope==current:return true
	# No current actor has been planned from the borrowed map. Let the
	# existing table requests and alias retries bind the replacement inputs.
	_planning_active=false
	stats.actor_rule_cache_hit=false
	stats.actor_rule_cache_invalidations+=1
	if not entry_resident_plan_only: request_actor_rules(current)
	return false
func current_actor_rules_scope() -> Array: return _actor_rules_scope_for(catalog)

static func has_resident_actor_rules(source) -> bool:
	var scope := _actor_rules_scope_for(source)
	if scope.is_empty(): return false
	var saved: Dictionary = source.get_meta(ACTOR_RULES_META, {})
	var rows: Variant = saved.get("tables")
	return saved.get("scope", []) == scope and rows is Dictionary and rows.is_read_only()

func entry_resident_scope_current() -> bool:
	if _actor_rules_scope.is_empty() or _actor_rules_scope != current_actor_rules_scope() or not stats.actor_rule_cache_hit or not tables.is_read_only():
		return false
	# Preplanned resource requests still belong to the exact received rows.
	for id in publication_keys:
		if not publication_current(int(id)): return false
	return true

static func _actor_rules_scope_for(source) -> Array:
	if source == null: return []
	if source is LiveCatalog:
		if source.recording!=null or source.source_store==null:return []
		# IDs keep the retired source stores out of the catalog metadata.
		return [source.source_store.get_instance_id(),source.source_store.generation(),
			source.prepared_store.get_instance_id(),source.prepared_store.generation(),
			source.resource_alias_revision]
	if source.has_method("cache_source_scope_v1") and source.has_method("preparation_cache"):
		# The replay provider attests to sealed data and its selected sources.
		var witness=source.cache_source_scope_v1()
		var store=source.preparation_cache()
		if witness!=null and store!=null:
			return [witness.get_instance_id(),store.get_instance_id(),store.generation()]
	return []
func actor_rule_failed(name: String,reason: String) -> void:
	var diagnostic:={"table":name,"reason":reason}
	stats.errors.append(diagnostic)
	stats.scope_errors.append(diagnostic)
func complete_actor_rules() -> void:
	if not stats.scope_errors.is_empty():
		objects.clear()
		stats.plans_built_ms=Time.get_ticks_usec()/1000.0
		return
	if not stats.actor_rule_cache_hit and not _actor_rules_scope.is_empty() and _actor_rules_scope==current_actor_rules_scope():
		# Table jobs request immutable source rows. Retain only a read-only
		# name map and borrow the same rows the original planners already use.
		tables.make_read_only()
		catalog.set_meta(ACTOR_RULES_META,{"scope":_actor_rules_scope,"tables":tables})
	if Template.cooperative(pool):begin_planning()
	else:build_plans();stats.plans_built_ms=Time.get_ticks_usec()/1000.0
static func pose(object: Dictionary, native_item := false) -> Dictionary:
	var state: Dictionary=object.get("replicated",{}); var position: Variant=state.get("position")
	if not position is Array or position.size()<3: return {}
	var orientation: Variant=state.get("orientation"); var vector: Variant=orientation.get("vector") if orientation is Dictionary else orientation; var rotation:=0.0
	if vector is Array and vector.size()>=2: rotation=-atan2(float(vector[0]),float(vector[1]))
	elif orientation is Dictionary: rotation=deg_to_rad(float(orientation.get("yaw",0)))
	var result := {"position":Vector3(position[0],position[2],-position[1]),"rotation":rotation}
	if native_item:
		# Keep the original NWN point for the item owner. Loose items have
		# no path, motion corrections or creature heading controller.
		result.model = {"point":Vector3(position[0],position[1],position[2]),"yaw":rotation}
	return result
func row(name: String,index: int) -> Dictionary:
	var rows: Array=tables.get(name,{}).get("orderedRows",[])
	return rows[index] if index>=0 and index<rows.size() else {}
func _alloy_actor_materials() -> bool:
	return not capture_preview_model_ticket and is_instance_valid(admission_parent) \
		and admission_parent.get_meta(&"alloy_world_output", false) == true

func item_descriptors(item: Dictionary,anchor: String="",scale_value: float=1.0,equipment_slot: int=0,owner_id: int=-1) -> Array:
	var native_materials := _alloy_actor_materials()
	var parser:=Items.new(); var plan:=parser.plan(item,tables,native_materials)
	if plan.is_empty(): object_failed(owner_id,parser.failure); return []
	var selected:=parser.select(plan,catalog,native_materials)
	if not parser.failure.is_empty(): object_failed(owner_id,parser.failure); return []
	var ground_bow: bool=anchor.is_empty() and equipment_slot==0 and plan.modelType==2 and int(item.baseItem) in [8,11]
	var output: Array=[]
	for selection in selected:
		var piece:={"model":selection.name,"anchor":anchor,"scale":scale_value,"follow":false,"initial_clip":"default" if plan.defaultAnimation else "","nativeVisualScope":selection.selector}
		piece.equipmentSlot=equipment_slot
		if anchor.is_empty() and equipment_slot==0:
			if plan.modelType==0:piece.stock_simple_ground_shadow=true
			elif plan.modelType==2:
				piece.nativeGroundCompound=true
				if ground_bow:
					# CreateItem applies the default environment map, leaving the bow at its authored rest.
					piece.initial_clip=""
					piece.nativeGroundBow=not selection.fallback
				if StockAppendTree.dropped_compound_secondary(piece):piece.attachment="pq"
		if equipment_slot in [16,32]:
			var original:=row("baseitems",int(item.baseItem))
			piece.equipmentVisual={"baseItem":int(item.baseItem),"modelType":int(original.get("ModelType","0"))&255,"itemClass":str(original.get("ItemClass","")).left(10),"itemFlag2a8":int(item.get("field2a8",0))&255}
			if plan.modelType==2:piece.nativeCompoundFallback=selection.fallback
		if not anchor.is_empty(): piece.attachment="pq"
		if native_materials:
			if plan.plt_rows != null: piece.plt_rows = plan.plt_rows
		elif plan.palette!=null: piece.paletteColors=plan.palette
		if plan.modelType==1 and catalog.has_resource(selection.name,6): piece.itemPalette=selection.name
		output.append(piece)
	return output
func equipment(object: Dictionary,appearance_row: Dictionary,planner) -> Array:
	var output: Array=[]; var right: Dictionary=planner.equipped(object,16); var left: Dictionary=planner.equipped(object,32); var scale_value: float=planner.number(appearance_row.get("WEAPONSCALE","1"))
	if not right.is_empty():
		var special: bool=int(right.item.baseItem) in [8,11]
		output.append_array(item_descriptors(right.item,"lhand" if special else "rhand",scale_value,16,int(object.id)))
		if special: left={}
	if not left.is_empty(): output.append_array(item_descriptors(left.item,"lforearm" if int(left.item.baseItem) in [14,56,57] else "lhand",scale_value,32,int(object.id)))
	var helmet: Dictionary=planner.equipped(object,1)
	if not helmet.is_empty():
		var field:="HELMET_SCALE_F" if int(object.appearance.get("gender",0))==1 else "HELMET_SCALE_M"
		output.append_array(item_descriptors(helmet.item,"head_g",planner.number(appearance_row.get(field,"1")),0,int(object.id)))
	return output
func build_plans() -> void:
	for object in objects:_plan_object(object)
	objects.clear();priority_dirty=true
func _plan_object(object: Dictionary) -> void:
	var placement:=pose(object)
	if placement.is_empty(): return # Equipped/non-world item registry rows.
	var pieces: Array=[]; var maps: Dictionary={}; var kind:=int(object.objectType)
	var native_materials := _alloy_actor_materials()
	var cloak_hidden_scopes: Array=[]
	if kind==5:
		stats.planned_creatures+=1
		var render_cloaks: bool=not render_cloaks_query.is_valid() or render_cloaks_query.call()
		var planner:=Appearance.new(); var plan:=planner.plan(object,tables,render_cloaks,native_materials)
		if plan.is_empty(): object_failed(int(object.id),planner.failure); return
		for warning in planner.warnings: stats.warnings.append({"id":object.id,"reason":warning})
		var root_piece := {"model":plan.model,"fallbackModel":plan.get("fallbackModel",""),"anchor":"","follow":true}
		if native_materials: root_piece.plt_rows = plan.plt_rows
		pieces.append(root_piece)
		for part in plan.parts:
			var piece: Dictionary=part.duplicate(); piece.anchor=part.get("node","") if part.get("node")!=null else ""; piece.follow=int(part.get("partIndex",-1))==18
			if native_materials and not str(piece.anchor).is_empty(): piece.graft = true
			pieces.append(piece)
		for part in plan.attachments:
			var piece: Dictionary=part.duplicate(); piece.anchor=part.node; piece.follow=true
			if int(piece.get("nativeVisualScope",-1))==243:
				if not Items.model_available(catalog,str(piece.model),native_materials) and not Items.model_available(catalog,str(piece.get("fallbackModel","")),native_materials):
					stats.warnings.append({"id":object.id,"reason":"Original worn-cloak model is unavailable: "+str(piece.model)})
					continue
				# Stock applies cloak occlusion after successfully loading slot 243.
				# A missing worn model leaves the original body and attachments intact.
				cloak_hidden_scopes=piece.hiddenScopes
			pieces.append(piece)
		var original: Dictionary=row("appearance",int(object.appearance.appearance))
		pieces.append_array(equipment(object,original,planner))
		if stats.object_failures.has(int(object.id)): return
		var lookup:=Lookup.new(); var context:=lookup.context(object,tables)
		if context.is_empty(): object_failed(int(object.id),lookup.failure); return
		maps=lookup.maps(context)
		# 140803f20 resolves both actors' head names independently. Even
		# creatures that never turn their own heads can be looked at.
		var head_name := str(original.get("HEAD_NAME", "")).strip_edges().to_lower()
		context.look_part = "head_g" if head_name in ["", "****", "<null>"] else head_name
		if int(planner.number(original.get("HEADTRACK", "0"), 0.0)) != 0:
			context.look_arcs = Vector2(planner.number(original.get("HEAD_ARC_H"), 60.0),
				planner.number(original.get("HEAD_ARC_V"), 30.0))
		placement.animation_context=context
		placement.combat_actor=preload("res://systems/native_data/combat_actor.gd").project(object,tables)
		placement.movement={"modelType":int(context.fieldDE),"walkDistance":Vector3(planner.number(original.get("WALKDIST","0"),0),0,0).x,"runDistance":Vector3(planner.number(original.get("RUNDIST","0"),0),0,0).x}
	else:
		stats.planned_items+=1; pieces=item_descriptors(object.get("item",object.get("replicated",{}).get("item",{})),"",1.0,0,int(object.id))
	if pieces.is_empty(): return
	var resolved_pieces: Array=[]
	for piece in pieces:
		var covered_by_cloak:=int(piece.get("partIndex",piece.get("nativeVisualScope",-1))) in cloak_hidden_scopes
		var name:=str(piece.model)
		var available: bool=Items.model_available(catalog,name,native_materials)
		if not available:
			name=str(piece.get("fallbackModel",""))
			available=not name.is_empty() and Items.model_available(catalog,name,native_materials)
		if name.is_empty() or not available:
			if covered_by_cloak: continue
			var part_index:=int(piece.get("partIndex",-1))
			if kind==5 and part_index>=0 and part_index<18:
				# A missing modular mesh does not invalidate the body rig or its other parts.
				stats.warnings.append({"id":object.id,"model":str(piece.model),"partIndex":part_index,"reason":"Original creature body part and fallback are absent"})
				continue
			object_failed(int(object.id),"Original actor model and fallback are absent",str(piece.model))
			return
		var options: Dictionary
		if native_materials:
			# Original model selection belongs to this appearance, independent
			# of any mesh, texture or palette prepared for a Godot preview.
			piece.model = name
			# Retain the original appearance name for CX admission. The CPU
			# rig and its request key use the actual level-zero model.
			name = assets.alloy_primary_model(name)
			if name.is_empty():
				object_failed(int(object.id), assets.failure, str(piece.model))
				return
			piece.bitmap = ""
			piece.is_plt = false
			for candidate: String in piece.get("pltCandidates", []):
				if not catalog.has_resource(candidate, 6): continue
				# Worn body and cloak replacement may use an ordinary image
				# with the same name. The catalog chooses its actual format.
				var worn: bool = piece.has("partIndex") or int(piece.get("nativeVisualScope",-1)) == 243
				piece.bitmap = candidate
				piece.is_plt = not worn or catalog.raster_type(candidate) == 0
				break
			# No dye, texture or material state contributes to the gameplay
			# model cache. Different wearers can share one decoded skeleton.
			options = {"relevant_tracks":true, "alloy_actor_materials":true}
		else:
			options = {"plt_candidates":piece.get("pltCandidates",[]),"relevant_tracks":true}
			if piece.has("paletteColors"): options.palette_colors=piece.paletteColors
			if piece.has("itemPalette"): options.item_plt=piece.itemPalette
			if piece.has("metalPalette"): options.metal_palette=piece.metalPalette
			if piece.get("reflectionAlpha",false):
				options.reflection_alpha=true
				options.reflection_map=piece.reflectionMap
			if kind==5 and (int(piece.get("nativeVisualScope",-1))==243 or int(piece.get("partIndex",-1))==18):
				options.garment_material_txi=true
			if (kind==5 or piece.get("stock_simple_ground_shadow",false) or piece.get("nativeGroundCompound",false)) and StockGobShadow.prepares(pool):
				options.stock_dynamic_shadow_topology=true
				if StockAppendTree.uses_ascii_bow_shadow(piece):
					# Invalidate the prepared and named bundle keys as well as the decoded model.
					options.stock_bow_shadow_source_revision=1
			if kind==5 and HeldReflection.request(pool,piece):options[HeldReflection.SOURCE]=true
		var key:=JSON.stringify([name,options]); piece.key=key
		piece.source_model=name; piece.source_options=options
		if covered_by_cloak: piece.covered_by_cloak=true
		if int(piece.get("nativeVisualScope",-1))==243: placement.cloak_key=key
		resolved_pieces.append(piece)
	if capture_preview_model_ticket:
		preview_appearance_recipe = PreviewRigHandoff.recipe(resolved_pieces)
	elif not native_materials and kind==5 and int(object.id)==controlled_priority and is_instance_valid(admission_parent) and publication_current(controlled_priority) and catalog.has_meta(PreviewRigHandoff.META):
		var lease := PreviewRigHandoff.claim(catalog,PreviewRigHandoff.recipe(resolved_pieces))
		var by_request: Dictionary = lease.get("tickets",{})
		for piece in resolved_pieces:
			if by_request.has(piece.key): preview_model_tickets[piece.key] = by_request[piece.key]
		stats.preview_rig_handoff = {"status":str(lease.get("status","unavailable")),
			"selected_source_digest":lease.get("source_digest",""),"preview_tickets":lease.get("preview_tickets",0),
			"matching_request_options":preview_model_tickets.size(),"hits":0,
			"first_hit_ms_after_stream":null,"last_hit_ms_after_stream":null,"drawable_assets_ready_ms_after_stream":null}
	for piece in resolved_pieces:
		if not piece.get("covered_by_cloak",false): queue_piece(piece)
	placement.merge({"id":int(object.id),"kind":kind,"pieces":resolved_pieces,"maps":maps,"animation":int(object.get("replicated",{}).get("animation",0))}); plans.append(placement)
func queue_piece(piece: Dictionary) -> void:
	if not model_specs.has(piece.key):
		model_specs[piece.key]={"name":piece.source_model,"options":piece.source_options}
		waiting.append(piece.key)
	piece.erase("source_model"); piece.erase("source_options")
func resolve_cloak_coverage(plan: Dictionary) -> bool:
	var cloak_key: String=plan.get("cloak_key","")
	if cloak_key.is_empty(): return true
	if not bundles.has(cloak_key): return false
	var error:=str(bundles[cloak_key].error)
	if not error.is_empty():
		stats.warnings.append({"id":plan.id,"model":model_specs[cloak_key].name,"reason":error})
		priority_dirty=true
	var visible_pieces: Array=[]
	for piece in plan.pieces:
		if int(piece.get("nativeVisualScope",-1))==243 and not error.is_empty(): continue
		if piece.get("covered_by_cloak",false):
			if error.is_empty(): continue
			queue_piece(piece)
		visible_pieces.append(piece)
	plan.pieces=visible_pieces
	plan.erase("cloak_key")
	return true
func prepared(id: int,result: Dictionary) -> void:
	if closed: return
	if table_jobs.has(id):
		var name: String=table_jobs[id]; table_jobs.erase(id)
		stats.table_jobs.append({"name":name,"requested_ms":result.get("requested_ms",0),"started_ms":result.get("started_ms",0),"received_ms":Time.get_ticks_usec()/1000.0,"worker_ms":result.worker_ms,"decode_timings":result.get("timings",{}),"phases":result.get("phases",{})})
		if not str(result.error).is_empty(): actor_rule_failed(name,str(result.error))
		else: tables[name]=result.value
		if table_jobs.is_empty():complete_actor_rules()
		return
	if not model_jobs.has(id): return
	var key: String=model_jobs[id]; model_jobs.erase(id); bundles[key]=result
	if bool(result.get("memory_cache_hit",false)): stats.memory_hits+=1
	if result.get("phases",{}).get("preview_rig_handoff_hit",false) and stats.has("preview_rig_handoff"):
		stats.preview_rig_handoff.hits += 1
		var elapsed := Time.get_ticks_usec()/1000.0 - float(stats.configured_ms)
		stats.preview_rig_handoff.last_hit_ms_after_stream = elapsed
		if stats.preview_rig_handoff.first_hit_ms_after_stream == null:
			stats.preview_rig_handoff.first_hit_ms_after_stream = elapsed
	stats.worker_ms+=float(result.worker_ms)
	stats.jobs.append({"model":model_specs[key].name,"error":result.error,"memory_hit":bool(result.get("memory_cache_hit",false)),"read_ms":result.read_ms,"worker_ms":result.worker_ms,"phases":result.get("phases",{})})
	for dependency in result.get("dependencies",[]):
		if dependency.get("role")=="emitter" and dependency.get("missing",false): stats.warnings.append({"model":model_specs[key].name,"texture":dependency.name,"reason":"Original emitter bitmap is unavailable; geometry retained, no replacement bitmap supplied"})
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_creatures",began)
func _profile_process(_delta: float) -> void:
	if closed or done or not is_instance_valid(assets) or not table_jobs.is_empty(): return
	if entry_resident_plan_only:
		# Use the existing planner and pool without opening any worker requests.
		if not entry_resident_scope_current():
			done = true
			return
		if assets.maximum_workers <= 0:
			var planned_before := int(stats.planned_creatures)
			planning_step()
			if int(stats.planned_creatures) > planned_before:
				stats.entry_plan_ahead_slices = int(stats.get("entry_plan_ahead_slices", 0)) + 1
			return
		entry_resident_plan_only = false
	if entry_resume_publication_allowed.is_valid() and assets.maximum_workers <= 0: return
	var planning_complete:=planning_step()
	refresh_priority()
	while not waiting.is_empty() and assets.pending.size()+assets.running.size()<mini(assets.maximum_pending,assets.maximum_workers*2):
		var key:=str(waiting.pop_front()); var spec: Dictionary=model_specs[key]
		var id: int=assets.request(spec.name,2002,"actor-model",spec.options,preview_model_tickets.get(key,{}))
		if id<0: bundles[key]={"error":assets.failure}
		else:
			model_jobs[id]=key; stats.model_jobs+=1
			if not planning_complete:stats.model_requests_before_planning_complete+=1
	# Requests may overlap later planning slices. Scene publication keeps the
	# original all-plans, ready-pieces, lifetime and entry-authority gates.
	if not planning_complete:return
	if not _actor_pending.is_empty():
		resume_actor_publication()
		if waiting.is_empty() and model_jobs.is_empty() and plans.is_empty() and _actor_pending.is_empty():done=true
		return
	# Each actor owns a complete hierarchy, including robe and equipment roots.
	# Publish one ready actor per frame; never attach a half-prepared skeleton.
	for index in plans.size():
		var plan: Dictionary=plans[index]; var ready:=true; var failures: Array=[]
		if not publication_current(int(plan.id)):
			plans.remove_at(index); stats.stale_publications=int(stats.get("stale_publications",0))+1
			break
		if not resolve_cloak_coverage(plan): continue
		var rejected_held: Variant = null
		for piece: Dictionary in plan.pieces:
			if not bundles.has(piece.key):
				ready = false
				continue
			var error := str(bundles[piece.key].error)
			if error.is_empty():
				continue
			var failure := {"model": model_specs[piece.key].name, "reason": error}
			var slot := int(piece.get("equipmentSlot", 0))
			# The Alloy plan is also the input to CX. A worker failure must
			# reject this appearance before it can publish an unequipped actor.
			if recover_invalid_visuals and not _alloy_actor_materials() and int(plan.kind) == 5 and slot in [16, 32] and piece.has("equipmentVisual"):
				if rejected_held == null:
					rejected_held = {}
				if not rejected_held.has(slot):
					rejected_held[slot] = failure.merged({"id": plan.id, "slot": slot, "recovered": true})
			else:
				failures.append(failure)
		if not failures.is_empty():
			object_failed(int(plan.id),str(failures[0].reason),str(failures[0].model),failures); plans.remove_at(index); break
		if rejected_held != null:
			# Keep the rig coherent by dropping the entire damaged held visual.
			# Equipment and combat state remain in the received actor snapshot.
			plan.pieces = plan.pieces.filter(func(piece: Dictionary) -> bool:
				return not rejected_held.has(int(piece.get("equipmentSlot", 0))))
			stats.warnings.append_array(rejected_held.values())
			ready = plan.pieces.all(func(piece: Dictionary) -> bool:
				return bundles.has(piece.key))
		if not ready: continue
		if int(plan.id)==controlled_priority and stats.has("preview_rig_handoff") and stats.preview_rig_handoff.drawable_assets_ready_ms_after_stream == null:
			stats.preview_rig_handoff.drawable_assets_ready_ms_after_stream = Time.get_ticks_usec()/1000.0 - float(stats.configured_ms)
		if entry_publication_allowed.is_valid() and not entry_publication_allowed.call(int(plan.id)):continue
		if pool.has_method("can_publish") and not pool.can_publish(int(plan.id)==controlled_priority): break
		plans.remove_at(index)
		var began:=Time.get_ticks_usec()
		var pieces: Array=[]
		for source in plan.pieces:
			var piece: Dictionary=source.duplicate(); piece.bundle=bundles[source.key]; pieces.append(piece)
		# Ground items and creatures both admit the renderer's selection channels.
		var actor:=Actor.new();actor.actor_alpha_enabled=true; actor.use_skeleton=use_skeleton; actor.position=plan.position; actor.rotation.y=plan.rotation
		var native_models: Array = []
		if _alloy_actor_materials():
			for piece: Dictionary in plan.pieces:
				if bundles[piece.key].get("alloy_actor_materials", false) != true:
					object_failed(int(plan.id), "Unexpected Godot material bundle", piece.model)
					actor.free()
					return
			native_models = plan.pieces
			actor.use_skeleton = false
			actor.alloy_object_references = true
		if is_instance_valid(admission_parent): actor.hide(); admission_parent.add_child(actor)
		else: add_child(actor)
		if Template.cooperative(pool):
			if not actor.begin_install(pieces,pool,int(plan.id),plan.maps,int(plan.animation),plan.get("animation_context",{}),native_models):object_failed(int(plan.id),actor.failure);actor.retire()
			else:
				var initial_ms:=(Time.get_ticks_usec()-began)/1000.0
				stats.publication_ms+=initial_ms;stats.max_publication_ms=maxf(stats.max_publication_ms,initial_ms)
				_actor_pending={"actor":actor,"plan":plan,"began":began,"cpu_ms":initial_ms,"max_step_ms":initial_ms}
				if pool.has_method("construction_finished"):pool.construction_finished(began)
				resume_actor_publication()
			break
		if not actor.install(pieces,pool,int(plan.id),plan.maps,int(plan.animation),plan.get("animation_context",{}),native_models): object_failed(int(plan.id),actor.failure); actor.retire()
		else: _finish_actor(plan, actor)
		var elapsed:=(Time.get_ticks_usec()-began)/1000.0
		if pool.has_method("publication_finished"): pool.publication_finished(began,int(plan.id)==controlled_priority)
		stats.publication_ms+=elapsed; stats.max_publication_ms=maxf(stats.max_publication_ms,elapsed); stats.publications.append({"id":plan.id,"ms":elapsed,"meshes":actor.meshes.size(),"success":actor.failure.is_empty()})
		break
	if waiting.is_empty() and model_jobs.is_empty() and plans.is_empty() and _actor_pending.is_empty(): done=true
func snapshot() -> Dictionary:
	return stats.duplicate(true)
func detach_prepared_data() -> Dictionary:
	_planning_active=false;_planning_cursor=0;_borrowed_actor_rules=false
	cancel_actor_publication()
	var payload:={"bundles":bundles,"model_specs":model_specs,"plans":plans,"objects":objects,"tables":tables}
	bundles={}; model_specs={}; plans=[]; objects=[]; tables={}
	return payload
func close() -> void:
	if closed: return
	_planning_active=false;_planning_cursor=0;_borrowed_actor_rules=false
	cancel_actor_publication();publication_keys.clear()
	closed=true
	if is_instance_valid(assets): assets.close()
	for actor in actors.values():
		if is_instance_valid(actor): actor.retire()
	alloy_creature_models.clear()
	actors.clear(); plans.clear(); bundles.clear(); model_specs.clear(); model_jobs.clear(); table_jobs.clear(); waiting.clear(); objects.clear(); tables={}; catalog=null
func _exit_tree() -> void: close()
