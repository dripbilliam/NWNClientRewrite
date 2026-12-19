extends Node3D
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Native original-table/model selection for static replicated objects. Actor,
# equipment, animated door state and visual-transform consumers follow separately.
signal finished(state: Dictionary)
const Assets=preload("res://systems/native_data/asset_service.gd")
const DEFAULT_ASSET_WORKERS:=32
const Template=preload("res://systems/native_render/model_template.gd")
const Priority=preload("res://systems/native_render/stream_priority.gd")
const Placeable=preload("res://systems/native_render/placeable_instance.gd")
const BaseScenery=preload("res://systems/native_render/base_world_scenery.gd")
const Keyhole=preload("res://systems/native_render/native_keyhole_shader.gd")
const KeyholePolicy=preload("res://systems/native_render/native_keyhole_policy.gd")
const ModelLodRequests=preload("res://systems/native_render/native_model_lod_requests.gd")
const ModelLodData=preload("res://systems/native_data/native_model_lod_data.gd")
const ModelLodPublication=preload("res://systems/native_render/native_model_lod_publication.gd")
const AnimatedModelLodPublication=preload("res://systems/native_render/native_model_lod_animated_publication.gd")
const StaticRelightSources=preload("res://systems/native_render/native_static_mesh_relight_sources.gd")
const StockGobShadow=preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const EnvironmentShadowCasters = preload("res://systems/native_render/native_environment_shadow_casters.gd")
const STOCK_LOD_PREFERENCES_SCOPE:=&"native_stock_model_lod_preferences"
const LOD_STATIC_GROUP:="lod:static:"
const LOD_ANIMATED_GROUP:="lod:animated:"
const MODEL_RESREF_META := Placeable.MODEL_RESREF_META
const ALLOY_ANIMATED_GROUP := "alloy:animated:"
const ALLOY_STATIC_REFERENCES := &"alloy_static_references"
var stock_keyhole_base:=false
var recover_invalid_visuals := false
var environment_shadow_casters: EnvironmentShadowCasters
var stock_model_lod_preferences: Callable
var _stock_lod_requests: ModelLodRequests
var _stock_lod_publication: ModelLodPublication
var _stock_animated_lod_publication: AnimatedModelLodPublication
var _stock_lod_entry: Dictionary={}
var publication_keys: Dictionary={}
var _live_entry_refill_ids: Dictionary = {}
var _live_refill_alias_revision := -1
var _live_refill_model_options: Dictionary = {}
var _animated_instance
var _animated_entry: Dictionary={}
var _animated_state: Dictionary={}
func publication_current(id: int) -> bool:
	if publication_keys.is_empty():return true
	return is_instance_valid(admission_parent) and not admission_parent.closed and not admission_parent.retiring and admission_parent.desired.has(id) and str(admission_parent.desired[id].key)==str(publication_keys.get(id,"")) \
		and (_live_entry_refill_ids.is_empty() or live_entry_refill_current(id))
func publication_state(placement: Dictionary) -> Dictionary:
	return admission_parent.desired[int(placement.id)].object.get("replicated",{}) if not publication_keys.is_empty() and publication_current(int(placement.id)) else placement.object.get("replicated",{})
func _cancel_animated_publication() -> void:
	var instance=_animated_instance;_animated_instance=null;_animated_entry={};_animated_state={}
	if is_instance_valid(instance):instance.cancel_install();instance.retire()
func _alloy_world() -> bool:
	return is_instance_valid(admission_parent) and admission_parent.get_meta(&"alloy_world_output", false) == true

func _animated_instance_for(entry: Dictionary, door: bool):
	var instance = preload("res://systems/native_render/door_instance.gd").new() if door else Placeable.new()
	if _alloy_world():
		instance.alloy_object_references = true
		instance.set_meta(MODEL_RESREF_META, requested_model(entry.model))
	elif not door and stock_keyhole_base:
		instance.stock_keyhole_geometry = true
		instance.stock_keyhole_owned_parts = entry.bundle.stock_keyhole_owned_parts
	return instance

func _animated_publication(entry: Dictionary,door: bool) -> Dictionary:
	var placement: Dictionary=entry.placement
	var current: Dictionary=publication_state(placement);var selected: Dictionary={}
	for key in ["animation","animationSpeed","doorOpenState","destroyedModel"]:
		if current.has(key):selected[key]=current[key]
	if is_instance_valid(_animated_instance) and _animated_state!=selected:
		_cancel_animated_publication();stats.superseded_animated_states=int(stats.get("superseded_animated_states",0))+1
	if not is_instance_valid(_animated_instance):
		var instance = _animated_instance_for(entry, door)
		var accepted: bool=instance.begin_install_door(entry.bundle,pool,int(placement.id),publication_state(placement)) if door else instance.begin_install_placeable(entry.bundle,pool,int(placement.id),publication_state(placement))
		if not accepted:
			var reason: String=instance.failure;instance.retire();return {"status":"failed","reason":reason}
		_animated_instance=instance;_animated_entry=entry;_animated_state=selected
	var progress: Dictionary=_animated_instance.install_step(32,Template.step_budget(pool))
	if progress.status=="pending":return progress
	var instance=_animated_instance;_animated_instance=null;_animated_entry={};_animated_state={}
	if progress.status=="failed":instance.retire();return progress
	if door:instance.finish_install_door(entry.bundle,publication_state(placement))
	else:instance.finish_install_placeable(publication_state(placement))
	progress.instance=instance;return progress
var _template_pending: Dictionary={}
var _template_entry: Dictionary={}
var _clone_pending: Dictionary={}
var _clone_entry: Dictionary={}
var _planning_active:=false
var _planning_cursor:=0
var _retired_snapshot_rows: Dictionary={}
func begin_planning() -> void:
	_planning_active=true;_planning_cursor=0
func planning_step() -> bool:
	if not _planning_active:return true
	var began:=Time.get_ticks_usec();var units:=0
	while _planning_cursor<snapshot_objects.size() and units<32:
		if units>0 and Time.get_ticks_usec()-began>=1500:break
		if pool!=null and pool.has_method("can_publish") and not pool.can_publish():break
		var unit_began:=Time.get_ticks_usec()
		plan_object_rows([snapshot_objects[_planning_cursor]],not _retired_snapshot_rows.is_empty());_planning_cursor+=1;units+=1
		if pool!=null and pool.has_method("construction_finished"):pool.construction_finished(unit_began)
	if _planning_cursor<snapshot_objects.size():return false
	finish_planning()
	return true
func finish_planning() -> void:
	_planning_active=false
	_planning_cursor=0
	if continuous_base_stream:
		# Refills go straight to groups. Only the initial planner needs these rows.
		snapshot_objects=[]
		_retired_snapshot_rows.clear()
	waiting=groups.keys()
	priority_dirty=true
func _cancel_staged_publication() -> void:
	_cancel_animated_publication()
	_cancel_stock_lod_publication()
	if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
	else:
		if _template_pending.has("template"):_template_pending.template.cancel_staged_build()
		_template_pending.clear()
	Template.cancel_creation(_clone_pending);_clone_entry={};_template_entry={}
func _cancel_stock_lod_publication() -> void:
	if _stock_lod_publication!=null: _stock_lod_publication.clear(pool)
	if _stock_animated_lod_publication!=null:_stock_animated_lod_publication.close()
	_stock_lod_publication=null;_stock_lod_entry={}
	_stock_animated_lod_publication=null
func _resume_clone_head() -> void:
	var entry: Dictionary=_animated_entry if not _animated_entry.is_empty() else _clone_entry if not _clone_entry.is_empty() else _template_entry
	if entry.is_empty():entry=_stock_lod_entry
	if entry.is_empty():return
	for index in queue.size():
		if is_same(queue[index],entry):
			if index>0:queue.push_front(queue.pop_at(index))
			return
	# The exact queued row retired; cancel only its private publication work.
	if not _animated_entry.is_empty():_cancel_animated_publication()
	if not _clone_entry.is_empty():Template.cancel_creation(_clone_pending);_clone_entry={}
	if not _template_entry.is_empty():
		if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
		_template_entry={}
	_cancel_stock_lod_publication()
func _cancel_publication_row(entry: Dictionary) -> void:
	if not _animated_entry.is_empty() and is_same(entry,_animated_entry):_cancel_animated_publication()
	if not _clone_entry.is_empty() and is_same(entry,_clone_entry):
		Template.cancel_creation(_clone_pending);_clone_entry={}
	if not _template_entry.is_empty() and is_same(entry,_template_entry):
		if pool!=null and pool.has_method("cancel_template_step"):pool.cancel_template_step(_template_pending)
		_template_entry={}
	if not _stock_lod_entry.is_empty() and is_same(entry,_stock_lod_entry):_cancel_stock_lod_publication()
var _entry_prop_upgrade_rows: Dictionary = {}
var _prioritized_upgrade_ids: Dictionary = {}

func note_entry_prop_upgrade(id: int, receipt: Dictionary) -> void:
	if publication_keys.get(id) != receipt.key:
		return
	if not receipt.has("owner_usec"):
		receipt.owner_usec = Time.get_ticks_usec()
	_entry_prop_upgrade_rows[id] = receipt
	if receipt.prioritized:
		priority_dirty = true

func _entry_prop_upgrade_current(id: int) -> Dictionary:
	if not _entry_prop_upgrade_rows.has(id) or not publication_current(id):
		return {}
	var receipt: Dictionary = _entry_prop_upgrade_rows[id]
	return receipt if is_same(admission_parent.desired[id].get("entry_prop_upgrade"), receipt) else {}

func _entry_prop_ready_earlier(a: Dictionary, b: Dictionary) -> bool:
	var a_first := _prioritized_upgrade_ids.has(int(a.placement.id))
	var b_first := _prioritized_upgrade_ids.has(int(b.placement.id))
	if a_first != b_first:
		return a_first
	var da := priority_origin.distance_squared_to(a.placement.position)
	var db := priority_origin.distance_squared_to(b.placement.position)
	return da < db or (da == db and int(a.placement.id) < int(b.placement.id))

func _entry_prop_upgrade_group_phase(name: String, phase: String) -> void:
	if _entry_prop_upgrade_rows.is_empty():
		return
	for placement in groups[name]:
		var receipt := _entry_prop_upgrade_current(int(placement.id))
		if not receipt.is_empty() and not receipt.has(phase):
			receipt[phase] = Time.get_ticks_usec()
			receipt.model = requested_model(name)

var priority_origin:=Vector3.ZERO
var has_priority_origin:=false
var priority_dirty:=false
func set_priority_origin(value: Vector3) -> void:
	if not value.is_finite() or has_priority_origin and priority_origin.distance_squared_to(value)<4.0: return
	priority_origin=value; has_priority_origin=true; priority_dirty=true
func refresh_priority() -> void:
	if not priority_dirty or not has_priority_origin: return
	priority_dirty=false
	var names: Array=Priority.model_order(groups.keys(),groups,priority_origin)
	if not _entry_prop_upgrade_rows.is_empty():
		_prioritized_upgrade_ids.clear()
		var priority_names: Array = []
		var ordinary_names: Array = []
		for name in names:
			var first := false
			for row in groups[name]:
				var id := int(row.id)
				var upgrade := _entry_prop_upgrade_current(id)
				if upgrade.get("prioritized", false):
					_prioritized_upgrade_ids[id] = true
					first = true
			if first:priority_names.append(name)
			else:ordinary_names.append(name)
		priority_names.append_array(ordinary_names)
		names = priority_names
	var ranks: Dictionary={}
	for index in names.size(): ranks[names[index]]=index
	waiting.sort_custom(func(a,b):return int(ranks[a])<int(ranks[b]))
	assets.prioritize(Priority.request_order(model_requests,names))
	if _prioritized_upgrade_ids.is_empty():
		queue.sort_custom(func(a,b):
			var da: float=priority_origin.distance_squared_to(a.placement.position); var db: float=priority_origin.distance_squared_to(b.placement.position)
			return da<db or (da==db and int(a.placement.id)<int(b.placement.id)))
	else:queue.sort_custom(_entry_prop_ready_earlier)
var assets
var pool
var maximum_asset_workers:=DEFAULT_ASSET_WORKERS
var tables: Dictionary={}
var table_requests: Dictionary={}
var initial_static_tables_only:=false
var model_requests: Dictionary={}
var groups: Dictionary={}
var waiting: Array=[]
var queue: Array=[]
var maximum_objects_per_frame:=0 #0 uses the existing time/shared-pool budget; positive values cap units.
var templates: Dictionary={}
var instances: Dictionary={}
var invisible_ids: Array=[]
var snapshot_objects: Array=[]
var area_id: int=-1
var admission_parent: Node3D
var entry_publication_allowed: Callable
var done:=false
var closed:=false
# B1 retains only the table bank/service; per-wave templates and model jobs remain ordinary.
var wave_parked:=false
var reusable_table_scope: Dictionary={}
var reusable_asset_epoch:=-1
# B2 is separate and default-off; B1 continues to issue all ordinary model jobs.
var reuse_base_templates:=OS.get_cmdline_user_args().has("--base-scenery-templates=retained")
var base_templates
var base_retry_requests: Dictionary={}
# Default-off experiment: probe only the already-reserved current wave.
var probe_base_templates:=OS.get_cmdline_user_args().has("--base-scenery-template-probe=ready")
var base_template_probes: Dictionary={}
# Only the world's base-scenery stream retains rows between refills.
var continuous_base_stream:=false
var continuous_rows: Dictionary={}
var _indexed_base_retirement := true
var _base_placement_groups: Dictionary = {}
var discarded_base_rows: Array[int]=[]
var group_bundles: Dictionary={}
var maximum_continuous_rows:=64
var stats: Dictionary={"planned":0,"rendered":0,"invisible":0,"deferred_actors":0,"deferred_items":0,"errors":[],"scope_errors":[],"object_failures":{},"warnings":[],"limitations":[],"model_jobs":0}
func object_failed(id: int,reason: String,model: String="") -> void:
	var diagnostic:={"id":id,"reason":reason}
	if not model.is_empty(): diagnostic.model=requested_model(model)
	stats.errors.append(diagnostic); stats.object_failures[id]=diagnostic
func model_failed(name: String,reason: String) -> void:
	for placement in groups.get(name,[]): object_failed(int(placement.id),reason,name)
func configure(catalog, shared_pool, objects: Array, target_area: int, cache_path: String, enable_live_refill: bool = false) -> void:
	if enable_live_refill and catalog.has_method("resource_alias_identity"):
		_live_refill_alias_revision = int(catalog.resource_alias_revision)
	pool=shared_pool; snapshot_objects=objects; area_id=target_area
	assets=Assets.new(); add_child(assets); assets.maximum_workers=maxi(1,maximum_asset_workers); assets.configure(catalog);assets.completion_pool=pool; assets.cache_directory=cache_path; assets.completed.connect(prepared)
	reusable_table_scope=_table_scope(catalog);reusable_asset_epoch=assets.epoch;wave_parked=false
	initial_static_tables_only=base_static_snapshot()
	refresh_keyhole_base()
	# The world scope also serves terrain. Never attach its object selector
	# to Alloy, including a callback supplied directly to this stream.
	if _alloy_world():
		stock_model_lod_preferences = Callable()
	elif not stock_model_lod_preferences.is_valid() and is_instance_valid(admission_parent) and admission_parent.has_meta(STOCK_LOD_PREFERENCES_SCOPE):
		var receiver: Variant=admission_parent.get_meta(STOCK_LOD_PREFERENCES_SCOPE)
		if receiver is Callable:stock_model_lod_preferences=receiver
	var launch_args:=OS.get_cmdline_user_args()
	if (stock_model_lod_preferences.is_valid() and not reuse_base_templates
			and not launch_args.has("--static-scenery=merged") and not launch_args.has("--static-scenery=batched") and not launch_args.has("--base-scenery-draw=merged")):
		_stock_lod_requests=ModelLodRequests.new()
	if continuous_base_stream and initial_static_tables_only:
		for object in objects:continuous_rows[int(object.id)]=true
	if reuse_base_templates and initial_static_tables_only:
		base_templates=preload("res://systems/native_render/base_template_directory.gd").new();base_templates.begin_wave(assets,pool,area_id)
	for table_name in (["placeables"] if initial_static_tables_only else ["placeables","genericdoors","doortypes"]): table_requests[assets.request(table_name,2017,"2da")]=table_name
func base_static_snapshot() -> bool:
	if snapshot_objects.is_empty():return false
	for object in snapshot_objects:
		if int(object.get("objectType",-1))!=9 or not object.has("staticState"):return false
	return true
func refresh_keyhole_base() -> void:
	# The stock static-placeable list stamps a native scene tile. Live entity
	# batches do not acquire this provenance through a shared ModelName.
	var eligible:=initial_static_tables_only and not _alloy_world() and Keyhole.renderer_available(pool) and snapshot_objects.all(func(row):return BaseScenery.classify(row,area_id).base)
	if stock_keyhole_base!=eligible and base_templates!=null:base_templates.clear()
	stock_keyhole_base=eligible
func _fresh_wave_stats() -> Dictionary:
	return {"planned":0,"rendered":0,"invisible":0,"deferred_actors":0,"deferred_items":0,"errors":[],"scope_errors":[],"object_failures":{},"warnings":[],"limitations":[],"model_jobs":0}
func _table_scope(source) -> Dictionary:
	if source==null or not source.has_method("preparation_cache"):return {}
	var store=source.preparation_cache()
	if store==null or not store.has_method("generation"):return {}
	var epoch: Variant=store.generation()
	if not epoch is int or epoch<0:return {}
	return {"catalog":source,"store":store,"generation":epoch}
func _wave_empty() -> bool:
	if not (instances.is_empty() and invisible_ids.is_empty() and table_requests.is_empty() and model_requests.is_empty() and base_retry_requests.is_empty() and waiting.is_empty() and queue.is_empty() and is_instance_valid(assets) and not assets.closed and assets.pending.is_empty() and assets.running.is_empty()):return false
	if _stock_lod_requests!=null and _stock_lod_requests.pending():return false
	if not assets.mutex.try_lock():return false
	var empty: bool=assets.results.is_empty();assets.mutex.unlock();return empty
func can_park_wave() -> bool:
	return not closed and done and not wave_parked and _wave_empty() and (not continuous_base_stream or continuous_rows.is_empty()) and assets.epoch==reusable_asset_epoch and stats.scope_errors.is_empty() and not reusable_table_scope.is_empty()
func park_wave() -> Dictionary:
	if not can_park_wave():return {}
	_cancel_staged_publication()
	var payload:={"queue":queue,"groups":groups,"objects":snapshot_objects,"group_bundles":group_bundles}
	queue=[];groups={};snapshot_objects=[];templates.clear();model_requests.clear();waiting.clear();invisible_ids.clear();base_template_probes.clear();initial_static_tables_only=false
	group_bundles={};continuous_rows.clear();_base_placement_groups.clear()
	stats=_fresh_wave_stats();wave_parked=true;set_process(false);assets.set_process(false)
	return payload
func can_resume_wave(source,shared_pool,objects: Array,target_area: int,cache_path: String) -> bool:
	if closed or not wave_parked or not done or not _wave_empty() or not groups.is_empty() or not snapshot_objects.is_empty() or not templates.is_empty() or not base_template_probes.is_empty() or assets.epoch!=reusable_asset_epoch or pool!=shared_pool or area_id!=target_area or str(assets.cache_directory)!=cache_path or not stats.scope_errors.is_empty():return false
	var next_scope:=_table_scope(source)
	if next_scope.is_empty() or reusable_table_scope.is_empty() or next_scope.catalog!=reusable_table_scope.catalog or next_scope.store!=reusable_table_scope.store or next_scope.generation!=reusable_table_scope.generation:return false
	if objects.is_empty():return false
	for object in objects:
		if not object is Dictionary or int(object.get("objectType",-1))!=9 or not object.has("staticState"):return false
	return true
func resume_wave(source,shared_pool,objects: Array,target_area: int,cache_path: String) -> bool:
	if not can_resume_wave(source,shared_pool,objects,target_area,cache_path):return false
	snapshot_objects=objects;stats=_fresh_wave_stats();done=false;wave_parked=false
	if continuous_base_stream:
		continuous_rows.clear()
		for object in objects:continuous_rows[int(object.id)]=true
	priority_origin=Vector3.ZERO;has_priority_origin=false;priority_dirty=false
	# Match a fresh owner's worker policy before its first immediate request.
	assets.maximum_workers=maxi(1,maximum_asset_workers);set_process(true);assets.set_process(true)
	initial_static_tables_only=base_static_snapshot()
	refresh_keyhole_base()
	if base_templates!=null:base_templates.begin_wave(assets,pool,area_id)
	for table_name in (["placeables"] if initial_static_tables_only else ["placeables","genericdoors","doortypes"]):
		if not tables.has(table_name):table_requests[assets.request(table_name,2017,"2da")]=table_name
	if table_requests.is_empty():
		if Template.cooperative(pool):begin_planning()
		else:plan_objects()
	return true
static func nwn_position(object: Dictionary) -> Array:
	var state: Dictionary = object.get("replicated", {})
	var fixed: Dictionary = object.get("staticState", object.get("lightState", {}))
	var point: Variant = state.get("position", fixed.get("position"))
	return point if point is Array and point.size() >= 3 else []

const NWN_UP := Vector3(0, 0, 1)

static func model_placement(position: Array, yaw: float) -> Dictionary:
	return {"point":Vector3(position[0], position[1], position[2]), "turn":Quaternion(NWN_UP, yaw), "scale":1.0}

static func pose(object: Dictionary, include_model: bool = false) -> Dictionary:
	var position := nwn_position(object)
	if position.is_empty(): return {}
	var state: Dictionary = object.get("replicated", {})
	var fixed: Dictionary = object.get("staticState", object.get("lightState", {}))
	var yaw := placement_yaw(state.get("orientation", fixed.get("orientation")))
	var result := {"position":Vector3(position[0],position[2],-position[1]), "rotation":yaw}
	if not include_model: return result
	# Resolve the NWN root once, before any scene nodes or camera transforms.
	# Root offsets are local to the placement. Door poses omit placeable channels.
	result.model = model_placement(position, yaw)
	result.visual = placeable_visual_pose(state.get("visualTransform"), result.model) if int(object.objectType) == 9 else Transform3D.IDENTITY
	return result

static func placement_yaw(orientation: Variant) -> float:
	var vector: Variant=orientation.get("vector") if orientation is Dictionary else orientation
	if vector is Array and vector.size()>=2: return -atan2(float(vector[0]),float(vector[1]))
	if orientation is Dictionary: return deg_to_rad(float(orientation.get("yaw",0)))
	return 0.0

# The original NWN channels of the instantaneous root visual transform.
static func placeable_visual_channels(input: Variant) -> Array:
	if not input is Dictionary:
		return []
	var leaf: Variant = input.get("legacy")
	if leaf == null:
		for entry in input.get("entries", []):
			if entry is Dictionary and entry.get("key") == 0:
				leaf = entry.get("value")
				break
	if not leaf is Dictionary or leaf.get("identity", false):
		return []
	var channels: Variant = leaf.get("channels")
	if not channels is Array or channels.size() != 10:
		return []
	# Root scale is uniform. Channel 9 controls animation playback.
	for index in [0, 3, 4, 5, 6, 7, 8]:
		var channel: Variant = channels[index]
		if not channel is Dictionary or channel.get("duration", 0) != 0:
			return []
		var value: Variant = channel.get("value")
		if not (value is int or value is float) or not is_finite(float(value)):
			return []
	return channels

# Compose the root model visual transform below the received object placement.
static func placeable_visual_pose(input: Variant, model: Dictionary = {}) -> Transform3D:
	var channels := placeable_visual_channels(input)
	if channels.is_empty(): return Transform3D.IDENTITY
	var local := Vector3(channels[6].value, channels[7].value, channels[8].value)
	var q := Quaternion(NWN_UP, deg_to_rad(float(channels[3].value))) \
		* Quaternion(Vector3.RIGHT, deg_to_rad(float(channels[4].value))) \
		* Quaternion(Vector3.UP, deg_to_rad(float(channels[5].value)))
	var size := float(channels[0].value)
	if not model.is_empty():
		model.point += model.turn * local
		model.turn *= q
		model.scale = size
	# Gameplay collision and picking use the same local transform in Y-up.
	var visual := Transform3D(Basis(Quaternion(q.x, q.z, -q.y, q.w)).scaled(Vector3.ONE * size),
		Vector3(local.x, local.z, -local.y))
	return visual if visual.is_finite() else Transform3D.IDENTITY

static func appearance_row(table: Dictionary, index: int) -> Dictionary:
	var rows: Array=table.get("orderedRows",[])
	return rows[index] if index>=0 and index<rows.size() else {}

func table_row(name: String, index: int) -> Dictionary:
	return appearance_row(tables.get(name, {}), index)

static func appearance_model(row: Dictionary) -> String:
	return str(row.get("ModelName",row.get("Model",""))).to_lower()

static func requested_model(key: String) -> String:
	return key.trim_prefix(LOD_STATIC_GROUP).trim_prefix(LOD_ANIMATED_GROUP).trim_prefix(ALLOY_ANIMATED_GROUP)

func construction_group(name: String, object: Dictionary) -> String:
	# A static placement needs only physical Parts and CPU pick geometry.
	# Keep its job distinct from animated placements of the same MDL.
	if _alloy_world():
		return ALLOY_ANIMATED_GROUP + name if int(object.objectType) == 10 or Placeable.requires_animation(object.get("replicated", {})) else name
	if _stock_lod_requests==null or not stock_model_lod_preferences.is_valid() or int(object.objectType)!=9: return name
	if not bool(stock_model_lod_preferences.call().get("enabled",false)) or not assets.catalog.has_resource(name,ModelLodData.RESOURCE_TYPE): return name
	if not Placeable.requires_animation(object.get("replicated",{})): return LOD_STATIC_GROUP+name
	return name if object.has("staticState") else LOD_ANIMATED_GROUP+name

func plan_objects() -> void:
	plan_object_rows(snapshot_objects,not _retired_snapshot_rows.is_empty())
	finish_planning()
func plan_object_rows(objects: Array,exclude_retired_snapshot_rows: bool=false) -> Array:
	var planned: Array=[]
	for object in objects:
		if int(object.get("areaId",-1))!=area_id or object.get("replicationRemoved",false): continue
		if exclude_retired_snapshot_rows and _retired_snapshot_rows.has(int(object.id)): continue
		var kind:=int(object.objectType); var placement:=pose(object)
		if placement.is_empty(): continue
		if kind==5: stats.deferred_actors+=1; continue
		if kind==6: stats.deferred_items+=1; continue
		if kind not in [9,10]: continue
		var state: Dictionary=object.get("replicated",{}); var fixed: Dictionary=object.get("staticState",object.get("lightState",{})); var row: Dictionary={}
		if kind==9: row=table_row("placeables",int(state.get("appearance",fixed.get("appearance",-1))))
		else:
			var appearance:=int(state.get("doorType",0)); row=table_row("genericdoors" if appearance==0 else "doortypes",int(state.get("genericType",0)) if appearance==0 else appearance)
			if str(row.get("VisibleModel","1"))=="0": stats.invisible+=1; invisible_ids.append(int(object.id)); continue
		var name:=appearance_model(row)
		if name.is_empty() or name=="****": object_failed(int(object.id),"Original appearance table has no model"); continue
		# Stock takes the enable setting at named construction. Retain it on
		# the reserved row through late publication and continuous refills.
		var group := construction_group(name,object)
		placement.merge({"id":int(object.id),"object":object,"model":group}); stats.planned+=1
		# Retain the actual appearance-table classification through publication.
		# The same model or display name can also belong to ordinary scenery.
		if kind == 9 and str(row.get("BodyBag","0")) == "1":
			placement["body_bag"] = true
		if not groups.has(group): groups[group]=[]
		groups[group].append(placement)
		if _indexed_base_retirement and continuous_base_stream:
			var previous: Variant = _base_placement_groups.get(placement.id, group)
			# A duplicate ID spanning groups keeps the ordinary all-group cleanup.
			_base_placement_groups[placement.id] = group if previous == group else null
		planned.append(placement)
	priority_dirty=true
	return planned
func _resident_rule_scope_current(source) -> bool:
	if _live_refill_alias_revision < 0 or source == null or int(source.resource_alias_revision) != _live_refill_alias_revision:
		return false
	if not is_instance_valid(assets) or assets.closed or assets.catalog != source or assets.epoch != reusable_asset_epoch:
		return false
	var current := _table_scope(source)
	return not current.is_empty() and current == reusable_table_scope

func live_entry_refill_current(id: int) -> bool:
	return not _live_entry_refill_ids.has(id) or (not closed and is_instance_valid(assets) and _resident_rule_scope_current(assets.catalog))

func live_entry_refill_available(source, shared_pool, target_area: int, cache_path: String) -> bool:
	return (not closed and not done and not wave_parked and not continuous_base_stream and not initial_static_tables_only
			and not stock_keyhole_base and area_id == target_area and pool == shared_pool and not _planning_active
			and table_requests.is_empty() and stats.scope_errors.is_empty() and tables.has("placeables")
			and _resident_rule_scope_current(source) and str(assets.cache_directory) == cache_path
			and is_instance_valid(admission_parent))

func refill_live_entry_prop(source, shared_pool, object: Dictionary, key: String, receipt: Dictionary,
		target_area: int, cache_path: String) -> bool:
	if not live_entry_refill_available(source,shared_pool,target_area,cache_path):
		return false
	var id := int(object.get("id",-1))
	if (key.is_empty() or publication_keys.has(id) or int(object.get("objectType",0)) != 9
			or int(object.get("areaId",-1)) != target_area or object.has("staticState")
			or object.get("replicationRemoved",false) or object.get("destroyed",false)):
		return false
	var wanted: Dictionary = admission_parent.desired.get(id,{})
	if (wanted.get("key","") != key or not is_same(wanted.get("object"),object)
			or not is_same(wanted.get("entry_prop_upgrade"),receipt)):
		return false
	var state: Dictionary = object.get("replicated",{})
	var rule := table_row("placeables",int(state.get("appearance",-1)))
	var model := appearance_model(rule)
	var placement := pose(object)
	if model in ["","****"] or placement.is_empty():
		return false
	var group := construction_group(model,object)
	var existing: Array = groups.get(group,[])
	var bundle: Dictionary = {}
	var operation := "new-model"
	if not existing.is_empty():
		# The original group chooses its decoder from all rows together.
		# Coalesce only a uniform exact route so a late request cannot alter it.
		var animated := Placeable.requires_animation(state)
		for row: Dictionary in existing:
			if int(row.object.objectType) != 9 or Placeable.requires_animation(row.object.get("replicated",{})) != animated:
				return false
		var awaiting_dispatch := waiting.has(group)
		if not awaiting_dispatch and _live_refill_model_options.get(group) != _model_options(animated):
			return false
		var requested: bool = (awaiting_dispatch or model_requests.values().has(group)
			or (_stock_lod_requests != null and _stock_lod_requests.pending_group(group)))
		if requested:
			operation = "existing-request"
		else:
			for row: Dictionary in queue:
				if row.model == group and row.bundle.has("value") and not row.get("base_template_retry",false):
					bundle = row.bundle
					break
			if bundle.is_empty(): return false
			operation = "queued-bundle"
	placement.merge({"id":id,"object":object,"model":group})
	publication_keys[id] = key
	_live_entry_refill_ids[id] = true
	receipt.active_refill = operation
	receipt.active_refill_usec = Time.get_ticks_usec()
	receipt.model = requested_model(group)
	note_entry_prop_upgrade(id,receipt)
	if existing.is_empty():
		groups[group] = [placement]
		waiting.append(group)
	else:
		existing.append(placement)
		if not bundle.is_empty():
			receipt.bundle_consumed_usec = Time.get_ticks_usec()
			queue.append({"model":group,"bundle":bundle,"placement":placement})
	stats.planned += 1
	stats["entry_live_refills"] = int(stats.get("entry_live_refills",0)) + 1
	priority_dirty = true
	return true

func continuous_scope_current(source,shared_pool,target_area: int,cache_path: String) -> bool:
	if not continuous_base_stream or closed or wave_parked or not initial_static_tables_only or not table_requests.is_empty() or not is_instance_valid(assets) or assets.closed or assets.epoch!=reusable_asset_epoch or pool!=shared_pool or area_id!=target_area or str(assets.cache_directory)!=cache_path or not stats.scope_errors.is_empty():return false
	var next:=_table_scope(source)
	return not next.is_empty() and not reusable_table_scope.is_empty() and next.catalog==reusable_table_scope.catalog and next.store==reusable_table_scope.store and next.generation==reusable_table_scope.generation
func extend_base_wave(source,shared_pool,objects: Array,target_area: int,cache_path: String) -> bool:
	if not continuous_scope_current(source,shared_pool,target_area,cache_path) or objects.is_empty() or continuous_rows.size()+objects.size()>maximum_continuous_rows:return false
	var additions: Dictionary={}
	for object in objects:
		if not object is Dictionary or int(object.get("objectType",-1))!=9 or not object.has("staticState") or int(object.get("areaId",-1))!=area_id or continuous_rows.has(int(object.get("id",-1))) or additions.has(int(object.get("id",-1))):return false
		if stock_keyhole_base and not BaseScenery.classify(object,area_id).base:return false
		# A newly animated row may require a different group decoder. Let the
		# existing reservation finish and start its ordinary correctly typed wave.
		if Placeable.requires_animation(object.get("replicated",{})):return false
		additions[int(object.id)]=true
	continuous_rows.merge(additions)
	for placement in plan_object_rows(objects):
		var name: String=placement.model
		if group_bundles.has(name):queue.append({"model":name,"bundle":group_bundles[name],"placement":placement})
		elif templates.has(name) and base_templates!=null and base_templates.still_bound(name,templates[name]):queue.append({"model":name,"bundle":{},"placement":placement,"base_template_hit":true})
		elif not waiting.has(name) and not model_requests.values().has(name) and (_stock_lod_requests==null or not _stock_lod_requests.pending_group(name)):
			waiting.append(name);base_template_probes.erase(name)
	done=false;set_process(true);assets.set_process(true);priority_dirty=true
	stats["continuous_refills"]=int(stats.get("continuous_refills",0))+1
	stats["continuous_refilled_rows"]=int(stats.get("continuous_refilled_rows",0))+objects.size()
	stats["continuous_max_rows"]=maxi(int(stats.get("continuous_max_rows",0)),continuous_rows.size())
	return true
func retire_base_row(id: int) -> void:
	if not continuous_base_stream or not continuous_rows.erase(id):return
	# A refill may reuse this ID before the initial cursor reaches its old row.
	if not snapshot_objects.is_empty():_retired_snapshot_rows[id]=true
	var group: Variant = null
	if _indexed_base_retirement:
		group = _base_placement_groups.get(id, "")
		_base_placement_groups.erase(id)
	var names: Array = groups.keys() if group == null else ([group] if groups.has(group) else [])
	stats["base_retirement_rows"] = int(stats.get("base_retirement_rows", 0)) + 1
	stats["base_retirement_group_filters"] = int(stats.get("base_retirement_group_filters", 0)) + names.size()
	for name in names:
		groups[name]=groups[name].filter(func(row):return int(row.id)!=id)
		if groups[name].is_empty():
			groups.erase(name);templates.erase(name);group_bundles.erase(name);base_template_probes.erase(name)
func discard_publication(id: int) -> void:
	stats.stale_publications=int(stats.get("stale_publications",0))+1
	if continuous_rows.has(id):discarded_base_rows.append(id)
func prepared(id: int, result: Dictionary) -> void:
	if closed: return
	if base_retry_requests.has(id):prepared_base_retry(id,result);return
	if _stock_lod_requests!=null and _stock_lod_requests.owns(id):
		var completion:=_stock_lod_requests.completed(assets,id,result)
		if not completion.is_empty():_queue_prepared_model(completion.name,completion.result)
		return
	if table_requests.has(id):
		var table_name: String=table_requests[id]; table_requests.erase(id)
		if not str(result.error).is_empty():
			var diagnostic:={"table":table_name,"reason":result.error}; stats.errors.append(diagnostic); stats.scope_errors.append(diagnostic)
		else: tables[table_name]=result.value
		if table_requests.is_empty():
			# The caller owns mutable rows. Escalate before planning if the batch changed.
			if initial_static_tables_only and not base_static_snapshot():
				initial_static_tables_only=false
				refresh_keyhole_base()
				for name in ["genericdoors","doortypes"]:table_requests[assets.request(name,2017,"2da")]=name
			elif Template.cooperative(pool):begin_planning()
			else:plan_objects()
		return
	if not model_requests.has(id): return
	var name: String=model_requests[id]; model_requests.erase(id)
	_queue_prepared_model(name,result)
func _queue_prepared_model(name: String,result: Dictionary) -> void:
	if not groups.has(name):return
	if not _entry_prop_upgrade_rows.is_empty():_entry_prop_upgrade_group_phase(name, "bundle_consumed_usec")
	if not str(result.error).is_empty(): model_failed(name,str(result.error)); return
	if not result.get("cache_hit",false):
		var timings: Dictionary=result.get("timings",{}).get("mesh_preparation",{})
		if not timings.is_empty():
			stats.mesh_preparation_ms=float(stats.get("mesh_preparation_ms",0.0))+float(timings.mesh_ms)
			stats.meshes_prepared=int(stats.get("meshes_prepared",0))+int(timings.meshes)
			stats.compiled_vertex_meshes=int(stats.get("compiled_vertex_meshes",0))+int(timings.get("compiled_vertex_meshes",0))
	stats.warnings.append_array(prepared_warnings(requested_model(name),result))
	result = _base_placement_bundle(result)
	if continuous_base_stream:group_bundles[name]=result
	# Model de-duplication must not turn into model-group publication order.
	for placement in groups[name]: queue.append({"model":name,"bundle":result,"placement":placement})
	priority_dirty=true
func prepared_warnings(name: String,result: Dictionary) -> Array:
	var warnings: Array=[]
	for warning: Dictionary in result.get("rejected_decorative_textures", []):
		warnings.append({"model":name, "texture":warning.texture, "reason":warning.reason,
			"recovery":"Damaged opaque diffuse bitmap omitted; original mesh and material color retained"})
	for texture_name in result.get("missing_textures",[]): warnings.append({"model":name,"texture":texture_name,"reason":"Original texture lookup was recorded as missing; material retained without a bitmap"})
	for dependency in result.get("dependencies",[]):
		if dependency.get("role")=="emitter" and dependency.get("missing",false): warnings.append({"model":name,"texture":dependency.name,"reason":"Original emitter bitmap is unavailable; geometry retained, no replacement bitmap supplied"})
	return warnings
func reusable_static_group(name: String) -> bool:
	return base_templates!=null and initial_static_tables_only and groups.get(name,[]).all(func(row):return int(row.object.objectType)==9 and row.object.has("staticState") and not Placeable.requires_animation(row.object.get("replicated",{})))
func queue_base_template(name: String) -> bool:
	if not reusable_static_group(name):return false
	var cached: Dictionary=base_templates.lookup(name)
	if cached.is_empty():return false
	templates[name]=cached.template;stats.warnings.append_array(cached.warnings)
	for feature in cached.template.limitations:
		if not stats.limitations.has(feature):stats.limitations.append(feature)
	for placement in groups[name]:queue.append({"model":name,"bundle":{},"placement":placement,"base_template_hit":true})
	stats["base_template_request_hits"]=int(stats.get("base_template_request_hits",0))+1;priority_dirty=true
	return true
func probe_ready_base_templates() -> void:
	if not probe_base_templates or base_templates==null or not initial_static_tables_only:return
	var remaining: Array=[]
	for value in waiting:
		var name:=str(value)
		if base_template_probes.has(name) or base_template_probes.size()>=64:
			remaining.append(value);continue
		base_template_probes[name]=true
		if not reusable_static_group(name):
			stats["base_template_probe_skipped"]=int(stats.get("base_template_probe_skipped",0))+1
			remaining.append(value);continue
		stats["base_template_probe_attempts"]=int(stats.get("base_template_probe_attempts",0))+1
		var saturated: bool=assets.pending.size()+assets.running.size()>=mini(assets.maximum_pending,assets.maximum_workers*2)
		if queue_base_template(name):
			stats["base_template_probe_hits"]=int(stats.get("base_template_probe_hits",0))+1
			if saturated:stats["base_template_probe_saturated_hits"]=int(stats.get("base_template_probe_saturated_hits",0))+1
		else:
			stats["base_template_probe_misses"]=int(stats.get("base_template_probe_misses",0))+1
			remaining.append(value)
	waiting=remaining
func _model_options(animated: bool, allow_diffuse_recovery: bool = true) -> Dictionary:
	if not animated:
		# Use the same CPU-only geometry as nested static references. No
		# renderer quality options, raster jobs or shadow topology on this path.
		if _alloy_world(): return {Assets.ALLOY_STATIC_GEOMETRY:true}
		var options := {"stock_static_gob_shadow":true} if StockGobShadow.prepares(pool) else {}
		if recover_invalid_visuals and allow_diffuse_recovery: options[Assets.OPAQUE_DIFFUSE_RECOVERY] = true
		return options
	var options: Dictionary={"relevant_tracks":true}
	if _alloy_world(): options[Assets.ALLOY_ACTOR_MATERIALS] = true
	elif StockGobShadow.prepares(pool):options.stock_dynamic_shadow_topology=true
	return options

func _request_model(name: String, animated: bool) -> int:
	# Group, placement and CX admission keep the appearance-table name.
	# Only the gameplay MDL job follows the authored primary resref.
	var primary: String = assets.alloy_primary_model(name) if _alloy_world() else name
	if primary.is_empty(): return -1
	return assets.request(primary,2002,"actor-model" if animated else "static-model",_model_options(animated))

func request_base_retry(name: String,placement: Dictionary,animated: bool) -> void:
	# A queued hit can outlive its classification/scope. Acquire an ordinary
	# fresh packet for this one current-wave placement instead of using {}.
	var request_id: int=_request_model(requested_model(name),animated)
	if request_id<0:object_failed(int(placement.id),str(assets.failure),name)
	else:base_retry_requests[request_id]={"model":name,"placement":placement};stats.model_jobs+=1
func _base_placement_bundle(bundle: Dictionary) -> Dictionary:
	if _alloy_world() or bundle.has(Assets.ALLOY_ACTOR_MATERIALS): return bundle
	if initial_static_tables_only and pool.get("weather_surface_supported") == true:
		bundle = bundle.merged({"weather_surface": true})
	return KeyholePolicy.ownerless_placement_bundle(bundle) if stock_keyhole_base else bundle

func prepared_base_retry(id: int,result: Dictionary) -> void:
	var entry: Dictionary=base_retry_requests[id];base_retry_requests.erase(id)
	if not str(result.get("error","")).is_empty():object_failed(int(entry.placement.id),str(result.error),str(entry.model));return
	stats.warnings.append_array(prepared_warnings(str(entry.model),result))
	result = _base_placement_bundle(result)
	queue.append({"model":entry.model,"bundle":result,"placement":entry.placement,"base_template_retry":true});priority_dirty=true
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_objects",began)
func _profile_process(_delta: float) -> void:
	if closed or done or not is_instance_valid(assets) or not table_requests.is_empty(): return
	if not planning_step():return
	var phase_began:=Timing.begin()
	refresh_priority()
	Timing.finish("object_stream_priority_ms",phase_began); phase_began=Timing.begin()
	if probe_base_templates:
		var probe_began:=Timing.begin();probe_ready_base_templates();Timing.finish("object_stream_ready_probe_ms",probe_began)
	while not waiting.is_empty() and assets.pending.size()+assets.running.size()<mini(assets.maximum_pending,assets.maximum_workers*2):
		var name:=str(waiting.pop_front()); var door: bool=groups[name].any(func(row):return int(row.object.objectType)==10)
		var animated: bool=door or groups[name].any(func(row):return int(row.object.objectType)==9 and Placeable.requires_animation(row.object.get("replicated",{})))
		if not _entry_prop_upgrade_rows.is_empty():_entry_prop_upgrade_group_phase(name, "requesting_usec")
		if _live_refill_alias_revision >= 0: _live_refill_model_options[name] = _model_options(animated)
		var source_name := requested_model(name)
		if _stock_lod_requests!=null and name!=source_name and _stock_lod_requests.request(assets,source_name,name.begins_with(LOD_ANIMATED_GROUP),name,_model_options(animated,false)):
			stats.model_jobs+=1
			continue
		if not animated:
			# A speculative miss never suppresses this later ordinary lookup.
			if probe_base_templates and base_template_probes.has(name):stats["base_template_probe_rechecks"]=int(stats.get("base_template_probe_rechecks",0))+1
			if queue_base_template(name):continue
		var id: int=_request_model(source_name,animated)
		if id<0: model_failed(name,str(assets.failure))
		else: model_requests[id]=name; stats.model_jobs+=1
	Timing.finish("object_stream_requests_ms",phase_began)
	if not queue.is_empty() and entry_publication_allowed.is_valid() and not entry_publication_allowed.call():return
	if probe_base_templates:
		var ready_priority_began:=Timing.begin();refresh_priority();Timing.finish("object_stream_ready_priority_ms",ready_priority_began)
	_resume_clone_head()
	var began:=Time.get_ticks_usec(); var published:=0; var attempted:=0;var callback_budget:=Template.callback_budget(pool)
	var shared_budget: bool=pool.has_method("can_publish") and pool.has_method("publication_finished")
	while not queue.is_empty() and (maximum_objects_per_frame==0 or published<maximum_objects_per_frame):
		if attempted>=16 and not shared_budget:break
		if attempted>0 and Time.get_ticks_usec()-began>=callback_budget: break
		if pool.has_method("can_publish") and not pool.can_publish(): break
		var unit_began:=Time.get_ticks_usec()
		var entry: Dictionary=queue.pop_front(); var name: String=entry.model
		attempted+=1
		var placement: Dictionary=entry.placement; var door: bool=int(placement.object.objectType)==10
		var placeable: bool=int(placement.object.objectType)==9 and Placeable.requires_animation(placement.object.get("replicated",{}))
		if not publication_current(int(placement.id)):
			_cancel_publication_row(entry);discard_publication(int(placement.id))
			if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
			continue
		var native := _alloy_world()
		var native_rig := (door or placeable) and native
		if (entry.bundle.has("stock_model_lod") or name.begins_with(LOD_STATIC_GROUP) or name.begins_with(LOD_ANIMATED_GROUP)) and native:
			_cancel_publication_row(entry)
			object_failed(int(placement.id), "Unexpected Godot object LOD in Alloy", name)
			if pool.has_method("construction_finished"): pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"): pool.publication_finished(unit_began)
			continue
		if entry.bundle.has(Assets.ALLOY_ACTOR_MATERIALS) != native_rig \
				or (native and not native_rig and not entry.get("base_template_hit", false) and not Assets.tile_reference_geometry(entry.bundle)) \
				or (not native and entry.bundle.has(Assets.ALLOY_STATIC_GEOMETRY)):
			_cancel_publication_row(entry)
			object_failed(int(placement.id), "Unexpected material owner for placed model", name)
			if pool.has_method("construction_finished"): pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"): pool.publication_finished(unit_began)
			continue
		var upgrade := _entry_prop_upgrade_current(int(placement.id)) if not _entry_prop_upgrade_rows.is_empty() else {}
		if not upgrade.is_empty() and not upgrade.has("constructing_usec"):
			upgrade.constructing_usec = Time.get_ticks_usec()
		if entry.get("base_template_hit",false) and (door or placeable or base_templates==null or not base_templates.still_bound(name,templates.get(name))):
			_cancel_publication_row(entry)
			if not door and not placeable:templates.erase(name)
			phase_began=Timing.begin();request_base_retry(name,placement,door or placeable)
			Timing.finish("object_stream_retry_requests_ms",phase_began)
			if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
			continue
		if not door and not placeable and (not templates.has(name) or entry.get("base_template_retry",false)):
			phase_began=Timing.begin()
			var template
			if Template.cooperative(pool) and pool.has_method("model_template_step"):
				var preparation: Dictionary=pool.model_template_step(entry.bundle,_template_pending,32,Template.step_budget(pool)) if pool.has_method("remaining_publication_us") else pool.model_template_step(entry.bundle,_template_pending)
				if preparation.status=="pending":
					_template_entry=entry;queue.push_front(entry);stats.staged_template_steps=int(stats.get("staged_template_steps",0))+1
					Timing.finish("object_stream_template_ms",phase_began)
					if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
					elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
					continue
				_template_entry={};template=preparation.get("template")
			else:template=pool.model_template(entry.bundle)
			Timing.finish("object_stream_template_ms",phase_began)
			if template==null:
				if entry.get("base_template_retry",false):
					object_failed(int(placement.id),str(pool.failure),name)
					if pool.has_method("publication_finished"):pool.publication_finished(unit_began)
				else:model_failed(name,str(pool.failure));queue=queue.filter(func(row):return row.model!=name)
				continue
			templates[name]=template
			if reusable_static_group(name) and not entry.bundle.has("rejected_decorative_textures"):
				base_templates.remember(name,Template.identity(entry.bundle,pool),prepared_warnings(name,entry.bundle))
			for feature in template.limitations:
				if not stats.limitations.has(feature): stats.limitations.append(feature)
		# Retained base scenery can arrive with no bundle. Check the template
		# itself before either packed or staged placement can clone it.
		if native and not native_rig and (not templates[name] is Template or not templates[name].gameplay_geometry):
			_cancel_publication_row(entry)
			object_failed(int(placement.id), "Unexpected drawable template for Alloy placement", name)
			if pool.has_method("construction_finished"): pool.construction_finished(unit_began)
			elif pool.has_method("publication_finished"): pool.publication_finished(unit_began)
			continue
		if not door and not placeable and entry.bundle.has("stock_model_lod"):
			if _stock_lod_publication==null:
				_stock_lod_entry=entry
				_stock_lod_publication=ModelLodPublication.new()
				_stock_lod_publication.configure(entry.bundle.stock_model_lod,stock_keyhole_base)
			if not _stock_lod_publication.step(pool):
				queue.push_front(entry)
				if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
				elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
				continue
		if placeable and entry.bundle.has("stock_model_lod") and entry.bundle.stock_model_lod.animated:
			if _stock_animated_lod_publication==null:
				_stock_lod_entry=entry
				_stock_animated_lod_publication=AnimatedModelLodPublication.new()
				_stock_animated_lod_publication.configure(entry.bundle.stock_model_lod)
			if not _stock_animated_lod_publication.step(pool,int(placement.id),publication_state(placement)):
				queue.push_front(entry)
				if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
				elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
				continue
		var instance
		phase_began=Timing.begin()
		if (door or placeable) and Template.cooperative(pool):
			var creation: Dictionary=_animated_publication(entry,door)
			if creation.status=="pending":
				queue.push_front(entry);stats.staged_animated_steps=int(stats.get("staged_animated_steps",0))+1
				Timing.finish("object_stream_animated_step_ms",phase_began)
				if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
				elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
				continue
			if creation.status=="failed":object_failed(int(placement.id),str(creation.reason),name)
			instance=creation.get("instance")
		elif door:
			instance = _animated_instance_for(entry, true)
			if not instance.install_door(entry.bundle,pool,int(placement.id),placement.object.get("replicated",{})):
				object_failed(int(placement.id),instance.failure,name); instance.retire(); instance=null
		elif placeable:
			instance = _animated_instance_for(entry, false)
			if not instance.install_placeable(entry.bundle,pool,int(placement.id),placement.object.get("replicated",{})):
				object_failed(int(placement.id),instance.failure,name);instance.retire();instance=null
		elif Template.cooperative(pool) and templates[name].has_method("create_step"):
			var creation: Dictionary=templates[name].create_step(_clone_pending,32,Template.step_budget(pool))
			if creation.status=="pending":
				_clone_entry=entry;queue.push_front(entry);stats.staged_clone_steps=int(stats.get("staged_clone_steps",0))+1
				Timing.finish("object_stream_clone_ms",phase_began)
				if pool.has_method("construction_finished"):pool.construction_finished(unit_began)
				elif pool.has_method("publication_finished"):pool.publication_finished(unit_began)
				continue
			_clone_entry={};instance=creation.get("instance")
		else: instance=templates[name].create()
		Timing.finish("object_stream_door_ms" if door else "object_stream_clone_ms",phase_began)
		if instance==null: object_failed(int(placement.id),"Native model instance failed",name)
		else:
			if not upgrade.is_empty() and not upgrade.has("constructed_usec"):
				upgrade.constructed_usec = Time.get_ticks_usec()
			instance.position=placement.position; instance.rotation.y=float(placement.rotation); instance.set_meta("world_object_id",placement.id)
			# Preserve the appearance-table MDL resref even for cached and LOD templates.
			instance.set_meta(MODEL_RESREF_META, requested_model(name))
			if int(placement.object.objectType) == 9:
				# Template clones keep private CPU Parts for gameplay queries.
				# Mark this placement only, before reference helpers enter the tree.
				if not placeable and native:
					instance.set_meta(ALLOY_STATIC_REFERENCES, true)
				if placement.get("body_bag",false): instance.set_meta("native_body_bag",true)
				var visual := placeable_visual_pose(publication_state(placement).get("visualTransform"))
				if visual != Transform3D.IDENTITY:
					instance.transform = instance.transform * visual
					instance.set_meta("native_placeable_visual_pose", true)
			if not native and stock_keyhole_base:Keyhole.bind_placement(instance, [] if placeable else instance.meshes)
			if _stock_lod_publication!=null and is_same(entry,_stock_lod_entry):
				_stock_lod_publication.commit(instance,stock_model_lod_preferences)
			if _stock_animated_lod_publication!=null and is_same(entry,_stock_lod_entry):
				_stock_animated_lod_publication.commit(instance,stock_model_lod_preferences)
			phase_began=Timing.begin()
			if is_instance_valid(admission_parent): instance.hide(); admission_parent.add_child(instance)
			else: add_child(instance)
			Timing.finish("object_stream_attach_ms",phase_began)
			if closed or not publication_current(int(placement.id)):
				instance.retire()
				discard_publication(int(placement.id))
			else:
				if not native and environment_shadow_casters != null and entry.bundle.has("value"):
					var source: Dictionary = admission_parent.desired[int(placement.id)].object if not publication_keys.is_empty() else placement.object
					if BaseScenery.classify(source, area_id).base:
						environment_shadow_casters.track_stamped_model(instance, entry.bundle.value)
				if not native and is_instance_valid(admission_parent) and admission_parent.has_meta(StaticRelightSources.SCOPE):
					StaticRelightSources.stage_object(instance,entry.bundle)
				if not native and is_instance_valid(admission_parent) and admission_parent.has_meta(preload("res://systems/native_render/stock_ambient_occlusion_placeable_order.gd").SCOPE):
					preload("res://systems/native_render/stock_ambient_occlusion_placeable_order.gd").stage(admission_parent,instance,entry.bundle)
				if not native and not door and not placeable and (not templates[name].stock_static_gob.is_empty() or instance.has_meta(ModelLodPublication.Owner.META_OWNER)):
					StockGobShadow.capture_static(instance,templates[name].stock_static_gob,pool)
				instances[placement.id]=instance; stats.rendered+=1
		if not _stock_lod_entry.is_empty() and is_same(entry,_stock_lod_entry):_cancel_stock_lod_publication()
		published+=1
		phase_began=Timing.begin()
		if pool.has_method("publication_finished"): pool.publication_finished(unit_began)
		Timing.finish("object_stream_bookkeeping_ms",phase_began)
	if waiting.is_empty() and model_requests.is_empty() and base_retry_requests.is_empty() and queue.is_empty() and (_stock_lod_requests==null or not _stock_lod_requests.pending()):
		done=true
		# Counters accumulate across this retained owner's waves; byte/entry gauges
		# describe this completion only. The envelope contains no live object refs.
		stats["base_template_directory"]={"owner_instance_id":get_instance_id(),
			"counter_scope":"owner-lifetime-cumulative","gauge_scope":"current-at-wave-finished",
			"present":base_templates!=null,"snapshot":base_templates.snapshot() if base_templates!=null else {}}
		finished.emit(stats.duplicate(true))
func detach_prepared_data() -> Dictionary:
	_planning_active=false;_planning_cursor=0
	_retired_snapshot_rows.clear()
	_cancel_staged_publication()
	if _stock_lod_requests!=null:_stock_lod_requests.clear()
	var payload:={"queue":queue,"groups":groups,"objects":snapshot_objects,"tables":tables,"base_retry_requests":base_retry_requests,"base_template_probes":base_template_probes,"group_bundles":group_bundles}
	queue=[]; groups={}; snapshot_objects=[]; tables={};base_retry_requests={};base_template_probes={}
	group_bundles={};continuous_rows.clear();_base_placement_groups.clear()
	return payload
func close() -> void:
	if closed: return
	_planning_active=false;_planning_cursor=0
	_retired_snapshot_rows.clear()
	_cancel_staged_publication()
	if _stock_lod_requests!=null:_stock_lod_requests.clear()
	publication_keys={}
	_live_entry_refill_ids.clear()
	_live_refill_model_options.clear()
	closed=true;wave_parked=false;reusable_table_scope={};reusable_asset_epoch=-1
	if base_templates!=null:base_templates.clear();base_templates=null
	if is_instance_valid(assets): assets.close()
	for instance in instances.values():
		if is_instance_valid(instance): instance.retire()
	instances.clear(); templates.clear(); queue.clear(); model_requests.clear(); base_retry_requests.clear(); base_template_probes.clear(); waiting.clear(); groups.clear(); snapshot_objects.clear(); tables.clear()
	group_bundles.clear();continuous_rows.clear();_base_placement_groups.clear()
func _exit_tree() -> void: close()
