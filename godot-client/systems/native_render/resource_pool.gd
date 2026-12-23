extends RefCounted
# Bounded gameplay geometry and placement templates. CX owns all GPU resources.
const Cache = preload("res://systems/native_data/prepared_cache.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const PickGeometry=preload("res://systems/native_render/pick_geometry.gd")
const SceneGeometry=preload("res://systems/native_render/scene_geometry.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const DEFAULT_PUBLICATION_BUDGET_US:=3000
const MAX_LOADING_PUBLICATION_BUDGET_US:=15000
# Keep full publication throughput until the last batch of known props.
const SCENERY_PUBLICATION_RAMP_OBJECTS:=32
const ORDINARY_PUBLICATIONS_PER_FRAME:=16
const ORDINARY_COMPLETIONS_PER_FRAME:=64
var publication_budget_us:=DEFAULT_PUBLICATION_BUDGET_US
static func configured_scenery_publication_budget() -> int:
	# Known scenery can still be loading after the player gains control.
	var value: Variant=ProjectSettings.get_setting("nwn/private/publication_scenery_budget_us",MAX_LOADING_PUBLICATION_BUDGET_US)
	return clampi(int(value),DEFAULT_PUBLICATION_BUDGET_US,MAX_LOADING_PUBLICATION_BUDGET_US) if value is int and int(value)>DEFAULT_PUBLICATION_BUDGET_US else 0
var scenery_publication_budget_us:=configured_scenery_publication_budget()
static func configured_entry_publication_budget() -> int:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--publication-entry-budget-us="):
			var value:=argument.trim_prefix("--publication-entry-budget-us=")
			return clampi(int(value),DEFAULT_PUBLICATION_BUDGET_US,MAX_LOADING_PUBLICATION_BUDGET_US) if value.is_valid_int() else 0
	return MAX_LOADING_PUBLICATION_BUDGET_US
var entry_publication_budget_us:=configured_entry_publication_budget()
var publication_world: WeakRef
var _scenery_budget_active:=false
var _scenery_budget_activations:=0
var _scenery_budget_clears:=0
func _observe_scenery_budget(active: bool) -> void:
	if active==_scenery_budget_active:return
	_scenery_budget_active=active
	if active:_scenery_budget_activations+=1
	else:_scenery_budget_clears+=1
func bind_publication_world(world: Node) -> void:
	publication_world=weakref(world) if is_instance_valid(world) else null
	_publication_capacity_fraction=_current_publication_capacity_fraction()
func _scenery_loading_fraction(pending: int) -> float:
	return float(clampi(pending,0,SCENERY_PUBLICATION_RAMP_OBJECTS))/SCENERY_PUBLICATION_RAMP_OBJECTS
func scenery_budget_for_pending(pending: int) -> int:
	return roundi(lerpf(publication_budget_us,maxi(publication_budget_us,scenery_publication_budget_us),_scenery_loading_fraction(pending)))
func _entry_publication_active(world: Node) -> bool:
	return world.get_meta("native_entry_loading",false) or world.get_meta("native_entry_publication_hold",false)
func publication_budget_limit_us() -> int:
	# The ordinary policy has no world-dependent allowance to resolve.
	if entry_publication_budget_us<=publication_budget_us and scenery_publication_budget_us<=publication_budget_us:return publication_budget_us
	if publication_world==null:
		if scenery_publication_budget_us>publication_budget_us:_observe_scenery_budget(false)
		return publication_budget_us
	var world: Node=publication_world.get_ref()
	if not is_instance_valid(world) or world.is_queued_for_deletion() or world.get("closed")==true or world.get("retiring")==true:
		if scenery_publication_budget_us>publication_budget_us:_observe_scenery_budget(false)
		return publication_budget_us
	var effective:=publication_budget_us
	if entry_publication_budget_us>effective and _entry_publication_active(world):effective=entry_publication_budget_us
	if scenery_publication_budget_us>publication_budget_us:
		var scenery_active: bool=world.get_meta("native_publication_loading",false)
		_observe_scenery_budget(scenery_active)
		if scenery_active:effective=maxi(effective,int(world.get_meta("native_publication_scenery_budget_us",publication_budget_us)))
	return effective
func publication_callback_budget_us(ordinary_limit: int=3000) -> int:
	return maxi(ordinary_limit,publication_budget_limit_us())
var maximum_publications_per_frame:=64
var publication_frame:=-1
var _publication_capacity_fraction:=0.0
var publication_us:=0
var publications:=0
var construction_steps:=0
var priority_publications:=0
var completion_units:=0
var maximum_completion_units_per_frame:=128
var completion_us:=0
var _completion_depth:=0
var _completion_began:=0
var _completion_priority:=false
var cooperative_templates:=false
func _current_publication_capacity_fraction() -> float:
	var world: Node=publication_world.get_ref() if publication_world!=null else null
	if not is_instance_valid(world) or world.is_queued_for_deletion() or world.get("closed")==true or world.get("retiring")==true:return 0.0
	if _entry_publication_active(world):return 1.0
	if not world.get_meta("native_publication_loading",false):return 0.0
	return _scenery_loading_fraction(int(world.get_meta("native_publication_pending",0)))
func _taper_publication_capacity(ordinary: int,expanded: int) -> int:
	return roundi(lerpf(mini(ordinary,expanded),expanded,_publication_capacity_fraction))
func publication_capacity_limit(ordinary: int,expanded: int) -> int:
	_publication_frame()
	return _taper_publication_capacity(ordinary,expanded)
func _publication_frame() -> void:
	var frame:=int(Engine.get_process_frames())
	if publication_frame!=frame:
		publication_frame=frame;publication_us=0;publications=0;construction_steps=0;priority_publications=0;completion_units=0;completion_us=0
		_publication_capacity_fraction=_current_publication_capacity_fraction()
func cooperative_publication() -> bool:return cooperative_templates
func remaining_publication_us() -> int:
	_publication_frame()
	return maxi(1,publication_budget_limit_us()-publication_us-(Time.get_ticks_usec()-_completion_began if _completion_depth>0 else 0))
func can_consume_completion(priority: bool=false) -> bool:
	_publication_frame()
	var elapsed:=publication_us+(Time.get_ticks_usec()-_completion_began if _completion_depth>0 else 0)
	return completion_units+_completion_depth<_taper_publication_capacity(ORDINARY_COMPLETIONS_PER_FRAME,maximum_completion_units_per_frame) and ((priority and priority_publications==0 and not _completion_priority) or _completion_depth==0 and completion_units==0 and publications==0 and construction_steps==0 or elapsed<publication_budget_limit_us())
func begin_completion_scope() -> void:
	_publication_frame()
	if _completion_depth==0:_completion_began=Time.get_ticks_usec();_completion_priority=false
	_completion_depth+=1
func begin_prioritized_completion_scope(priority: bool) -> void:
	begin_completion_scope();_completion_priority=_completion_priority or priority
func end_completion_scope() -> void:
	if _completion_depth<1:return
	_completion_depth-=1
	if _completion_depth==0:
		var elapsed:=Time.get_ticks_usec()-_completion_began;publication_us+=elapsed;completion_us+=elapsed;_completion_began=0
		if _completion_priority:priority_publications+=1
		_completion_priority=false
	completion_units+=1
func can_publish(priority: bool=false) -> bool:
	_publication_frame()
	var elapsed:=publication_us+(Time.get_ticks_usec()-_completion_began if _completion_depth>0 else 0)
	return (priority and priority_publications==0) or publications==0 and construction_steps==0 and completion_units==0 or elapsed<publication_budget_limit_us() and publications<_taper_publication_capacity(ORDINARY_PUBLICATIONS_PER_FRAME,maximum_publications_per_frame)
func construction_finished(began: int) -> void:
	_publication_frame()
	if _completion_depth==0:publication_us+=Time.get_ticks_usec()-began
	construction_steps+=1
func publication_finished(began: int,priority: bool=false) -> void:
	_publication_frame()
	# A nested scene operation is included in its completion callback's outer
	# wall-clock scope. Count the unit once without charging that CPU time twice.
	if _completion_depth==0:publication_us+=Time.get_ticks_usec()-began
	publications+=1
	if priority: priority_publications+=1
var failure := ""
var hidden_hit_geometry: Dictionary={}
var hidden_hit_order: Array=[]
var templates: Dictionary = {}
var template_preparation_peaks: Array=[]
var template_diagnostic_peaks: Variant=null
var completion_diagnose:=OS.get_cmdline_user_args().has("--publication-completion-diagnose")
var completion_template_peaks: Array=[]
var completion_template_max_us:=0
var completion_template_logged:=0
var template_order: Array=[]
var maximum_templates:=512
var maximum_meshes:=4096
var stats := {"meshes_created":0,"textures_created":0,"materials_created":0,"mesh_hits":0,"texture_hits":0,"material_hits":0,"native_decompressions":0,"templates_created":0,"template_hits":0,"template_evictions":0,"mesh_evictions":0,"texture_evictions":0,"material_evictions":0,"prepared_mesh_uses":0,"main_mesh_preparations":0,"prepared_hidden_uses":0}
func main_thread() -> bool:
	if OS.get_thread_caller_id() != OS.get_main_thread_id(): failure = "Native render resources must be published on the main thread"; return false
	return true
func model_template(bundle: Dictionary):
	var began:=Time.get_ticks_usec() if completion_diagnose else Timing.begin()
	var prior_hits:=int(stats.template_hits) if completion_diagnose else 0
	var result=prepare_model_template(bundle)
	if completion_diagnose:_record_completion_template(bundle,result,Time.get_ticks_usec()-began,int(stats.template_hits)>prior_hits)
	Timing.finish("publication_template_cpu_ms",began); return result
func _record_completion_template(bundle: Dictionary,template,elapsed_us: int,cache_hit: bool) -> void:
	if elapsed_us<5000:return
	var row: Dictionary={"model":str(bundle.get("resource_name",bundle.value.name)).get_file().substr(0,96),"sha256":str(bundle.get("sha256","")),"callback_us":elapsed_us,"cache_hit":cache_hit,"phase_ms":template.preparation_timings.duplicate(true) if template!=null and not cache_hit else {},"failure":template==null}
	completion_template_peaks.append(row)
	completion_template_peaks.sort_custom(func(a,b):return int(a.callback_us)>int(b.callback_us))
	if completion_template_peaks.size()>8:completion_template_peaks.resize(8)
	if elapsed_us>completion_template_max_us and completion_template_logged<16:
		completion_template_max_us=elapsed_us;completion_template_logged+=1
		print("NWN62_TEMPLATE_TAIL ",JSON.stringify(row))
func prepare_model_template(bundle: Dictionary):
	if not main_thread(): return null
	failure=""
	var key:=Template.identity(bundle,self)
	if key.is_empty(): failure = "Expected gameplay-only Alloy static geometry"; return null
	if templates.has(key):
		stats.template_hits+=1; template_order.erase(key); template_order.append(key)
		return templates[key]
	var template:=Template.new()
	if not template.build(bundle,self): failure=template.failure; return null
	return _remember_template(key,bundle,template)
func _remember_template(key: String,bundle: Dictionary,template):
	# A cooperative peer may have published this identity while we yielded.
	# Preserve its binding/first-root ownership and keep exactly one LRU entry.
	if templates.has(key):
		stats.template_hits+=1;template_order.erase(key);template_order.append(key);return templates[key]
	if int(template.get("recipe_capture_successes"))>0:stats.recipe_templates_created=int(stats.get("recipe_templates_created",0))+1
	if template.diagnose_staged:
		# Private opt-in receipt, retained only for the eight largest completed
		# staged invocations. No extra clocks, scans or containers in normal play.
		if template_diagnostic_peaks==null:template_diagnostic_peaks=[]
		template_diagnostic_peaks.append({"model":str(bundle.get("resource_name",bundle.value.name)),"sha256":str(bundle.sha256),"step":template.staged_diagnostic_peak_step.duplicate(true),"phase_max_us":template.staged_diagnostic_phase_max_us.duplicate(),"staged_steps":int(template.staged_steps)})
		template_diagnostic_peaks.sort_custom(func(a,b):return int(a.step.get("step_us",0))>int(b.step.get("step_us",0)))
		if template_diagnostic_peaks.size()>8:template_diagnostic_peaks.resize(8)
	if not template.preparation_timings.is_empty():
		var measured: Dictionary=template.preparation_timings.duplicate(); measured.model=str(bundle.get("resource_name",bundle.value.name)); measured.sha256=str(bundle.sha256)
		if bool(measured.get("staged",false)):
			# Total active CPU spans yields; retain the actual largest invocation
			# separately so a per-model step tail is not inferred from that total.
			measured.staged_max_step_us=int(template.staged_max_step_us);measured.staged_steps=int(template.staged_steps)
		template_preparation_peaks.append(measured); template_preparation_peaks.sort_custom(func(a,b):return float(a.total_ms)>float(b.total_ms))
		if template_preparation_peaks.size()>16: template_preparation_peaks.resize(16)
	stats.templates_created+=1
	if maximum_templates>0:
		while not template_order.is_empty() and templates.size()>=maximum_templates:
			templates.erase(template_order.pop_front()); stats.template_evictions+=1
		templates[key]=template; template_order.append(key)
	return template
static func point(values: PackedFloat32Array, index: int) -> Vector3:
	return Vector3(values[index*3], values[index*3+2], -values[index*3+1])
func model_template_step(bundle: Dictionary,pending: Dictionary,maximum_units: int=8,budget_us: int=1500) -> Dictionary:
	if not main_thread():return {"status":"failed","reason":failure}
	if not Template.cooperative(self):
		var synchronous=model_template(bundle)
		return {"status":"ready" if synchronous!=null else "failed","template":synchronous,"reason":failure}
	var key:=Template.identity(bundle,self)
	if key.is_empty():
		cancel_template_step(pending)
		failure = "Expected gameplay-only Alloy static geometry"
		return {"status":"failed","reason":failure}
	# Each stream pins the request's source row until completion. A caller asking
	# for another key must not receive this job's success or failure as its own.
	if not pending.is_empty():
		if int(pending.pool)!=get_instance_id():cancel_template_step(pending);return {"status":"failed","reason":"Staged template pool changed"}
		# The current source identity already includes any mutation to this exact
		# Dictionary and current pool policy. A distinct request still needs its
		# own pinned-source validation before it can resume or replace this job.
		var pending_key: String=key if is_same(pending.bundle,bundle) else Template.identity(pending.bundle,self)
		if pending_key!=str(pending.key):cancel_template_step(pending);return {"status":"pending","phase":"policy-invalidated","units":0}
		if str(pending.key)!=key:return {"status":"pending","phase":"resume-original-source","active_key":str(pending.key),"requested_key":key,"units":0}
		if templates.has(key):
			cancel_template_step(pending);stats.template_hits+=1;template_order.erase(key);template_order.append(key)
			return {"status":"ready","template":templates[key],"created":false}
		var progress: Dictionary=pending.template.staged_build_step(maximum_units,budget_us)
		progress.key=key
		if progress.status=="failed":failure=str(progress.reason);pending.clear();return progress
		if progress.status=="pending":return progress
		var finished_key:=str(pending.key);var finished=_remember_template(finished_key,pending.bundle,pending.template);pending.clear()
		if finished_key==key:return {"status":"ready","template":finished,"created":true}
	if templates.has(key):
		stats.template_hits+=1;template_order.erase(key);template_order.append(key)
		return {"status":"ready","template":templates[key],"created":false}
	var builder:=Template.new()
	if not builder.begin_staged_build(bundle,self):failure=builder.failure;return {"status":"failed","reason":failure}
	pending.merge({"key":key,"pool":get_instance_id(),"bundle":bundle,"template":builder})
	return {"status":"pending","phase":"begin","units":0}
func cancel_template_step(pending: Dictionary) -> void:
	if pending.has("template"):pending.template.cancel_staged_build()
	pending.clear()
func hidden_geometry(source_sha: String,index: int,data: Dictionary) -> Resource:
	if not main_thread(): return null
	var key:=Cache.key(source_sha,"hidden-hit:"+str(index))
	if hidden_hit_geometry.has(key): hidden_hit_order.erase(key); hidden_hit_order.append(key); return hidden_hit_geometry[key]
	var vertices: PackedFloat32Array=data.vertices; var indices: PackedInt32Array=data.indices
	if vertices.size()%3!=0 or indices.size()%3!=0: failure="Invalid native hidden hit geometry"; return null
	var hit:=PickGeometry.new()
	hit.vertices.resize(vertices.size()/3); hit.indices=indices.duplicate()
	for vertex in hit.vertices.size():
		hit.vertices[vertex]=point(vertices,vertex)
		hit.bounds=hit.bounds.expand(hit.vertices[vertex]) if vertex>0 else AABB(hit.vertices[vertex],Vector3.ZERO)
	for face in range(0,hit.indices.size(),3):
		for corner in 3:
			if int(hit.indices[face+corner])<0 or int(hit.indices[face+corner])>=hit.vertices.size(): failure="Native hidden triangle exceeds vertices"; return null
		var second: int=hit.indices[face+1]; hit.indices[face+1]=hit.indices[face+2]; hit.indices[face+2]=second
	var scene_faces:=SceneGeometry.new(); scene_faces.configure(data,{}); hit.set_meta("native_scene_geometry",scene_faces)
	if maximum_meshes>0:
		while hidden_hit_geometry.size()>=maximum_meshes and not hidden_hit_order.is_empty(): hidden_hit_geometry.erase(hidden_hit_order.pop_front())
		hidden_hit_geometry[key]=hit; hidden_hit_order.append(key)
	return hit
func snapshot() -> Dictionary:
	var state:=stats.duplicate()
	state.static_part_layout="separate"
	state.lighting_policy="alloy"
	state.retained={"templates":templates.size(),"hidden_hit_geometry":hidden_hit_geometry.size()}
	state.limits={"templates":maximum_templates,"hidden_hit_geometry":maximum_meshes}
	state.mesh_preparation={"enabled":false,"policy":"CPU triangles for gameplay. CX owns draw meshes."}
	var publication_owner: Node=publication_world.get_ref() if publication_world!=null else null
	state.publication_budget={"frame":publication_frame,"used_us":publication_us,"units":publications,"completion_units":completion_units,"completion_us":completion_us,"budget_us":publication_budget_us,"effective_budget_us":publication_budget_limit_us(),"entry_budget_configured_us":entry_publication_budget_us,"scenery_budget_configured_us":scenery_publication_budget_us,"scenery_loading_active":is_instance_valid(publication_owner) and publication_owner.get_meta("native_publication_loading",false),"maximum_units":maximum_publications_per_frame,"cooperative_templates":cooperative_templates,"scope":"Shared completion callback and scene/GPU submission CPU budget with nested accounting; asynchronous GPU work and indivisible API calls remain separate"}
	state.publication_budget.effective_maximum_units=_taper_publication_capacity(ORDINARY_PUBLICATIONS_PER_FRAME,maximum_publications_per_frame)
	state.publication_budget.maximum_completion_units=maximum_completion_units_per_frame
	state.publication_budget.effective_maximum_completion_units=_taper_publication_capacity(ORDINARY_COMPLETIONS_PER_FRAME,maximum_completion_units_per_frame)
	state.publication_budget.scenery_transitions={"activations":_scenery_budget_activations,"clears":_scenery_budget_clears,"active":_scenery_budget_active}
	state.scope="CPU gameplay geometry and placement templates"
	state.template_preparation_peaks=template_preparation_peaks.duplicate(true)
	if Template.configured_staged_diagnostics():state.template_diagnostic_peaks=template_diagnostic_peaks.duplicate(true) if template_diagnostic_peaks!=null else []
	if completion_diagnose:state.completion_template_peaks=completion_template_peaks.duplicate(true)
	state.template_construction=Template.construction_totals()
	return state
func clear() -> void:
	if completion_diagnose and not completion_template_peaks.is_empty():
		print("NWN62_TEMPLATE_SUMMARY ",JSON.stringify({"top":completion_template_peaks}))
		completion_template_peaks.clear();completion_template_max_us=0;completion_template_logged=0
	templates.clear(); template_order.clear()
	hidden_hit_geometry.clear(); hidden_hit_order.clear()
	if template_diagnostic_peaks!=null:template_diagnostic_peaks.clear();template_diagnostic_peaks=null
