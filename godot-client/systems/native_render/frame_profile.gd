extends Node
signal control(command: Dictionary)
const RenderThreadInfo=preload("res://systems/native_render/render_thread_info.gd")
const FrameGap=preload("res://systems/native_render/frame_gap.gd")
const SummaryJob=preload("res://systems/native_render/frame_summary_job.gd")
const ProtocolLabels=preload("res://systems/native_render/protocol_profile_labels.gd")

class ViewportTiming extends RefCounted:
	# These are renderer list statistics. A depth prepass may reuse a list,
	# and GPU timing may refer to an older frame. Never infer commands or
	# subtract this sample from the all-viewport Performance monitors.
	const LIST_SCOPE := "Profiled viewport, sampled asynchronously on the render thread. Visible, shadow and canvas are renderer list counters. Depth reuse and instancing can differ from executed commands. Counts and GPU timings may refer to different frames. Missing samples are omitted from viewport_* statistics."
	var pending := false
	var requested_at := 0
	var generation := 0
	var latest: Dictionary = {}

	func request(viewport_rid: RID) -> void:
		if pending:
			return
		pending = true
		requested_at = Time.get_ticks_usec()
		# Retain the sampler through the render command without holding a
		# viewport Node or accessing the scene tree on the render thread.
		RenderingServer.call_on_render_thread(_read.bind(viewport_rid, generation, requested_at, self))

	func _read(viewport_rid: RID, request_generation: int, request_usec: int, _keep_alive: RefCounted) -> void:
		var sampled_at := Time.get_ticks_usec()
		var cpu := RenderingServer.viewport_get_measured_render_time_cpu(viewport_rid)
		var gpu := RenderingServer.viewport_get_measured_render_time_gpu(viewport_rid)
		var counts := {
			"viewport_visible_draws": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"viewport_shadow_draws": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"viewport_canvas_draws": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"viewport_visible_primitives": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
			"viewport_shadow_primitives": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
			"viewport_canvas_primitives": RenderingServer.viewport_get_render_info(viewport_rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
		}
		_publish.call_deferred(request_generation, cpu, gpu, request_usec, sampled_at, counts)

	func _publish(request_generation: int, cpu: float, gpu: float, request_usec: int, sampled_at: int, counts: Dictionary = {}) -> void:
		pending = false
		if request_generation == generation:
			latest = {"render_cpu_ms": cpu, "render_gpu_ms": gpu,
				"render_sampler_queue_ms": (sampled_at - request_usec) / 1000.0,
				"render_sampler_delivery_ms": (Time.get_ticks_usec() - sampled_at) / 1000.0}
			latest.merge(counts)

	func take() -> Dictionary:
		var value := latest
		latest = {}
		return value

	func reset() -> void:
		generation += 1
		latest = {}

# Callback totals are disjoint owners. Detailed child spans, render CPU/GPU,
# physics and profiler self-time overlap and must not be added to that total.
const CALLBACKS=["callback_root","callback_world","callback_rigs","callback_particles","callback_effects","callback_dummies","callback_projectiles","callback_audio","callback_terrain","callback_area_border","callback_objects","callback_creatures","callback_references","callback_reference_poses","callback_wind","callback_lights","callback_light_history","callback_focus_lighting","callback_native_lighting","callback_walkmesh","callback_drive_geometry","callback_retirement","callback_data_retirement","callback_assets","callback_catalog","callback_ui","callback_overhead_text","callback_overhead_layout","callback_script_floating","callback_inventory","callback_icons","callback_fonts","callback_keyboard","callback_selection","callback_mouse_cursor","callback_camera","callback_environment","callback_material_prewarm"]
const HITCH_MIN_MS := 25.0
const HITCH_RATIO := 1.75
const HITCH_HISTORY := 8
const HITCH_DETAIL_LIMIT := 10
const SHADER_ASSIGNMENT_MIN_MS := 2.0
const SHADER_ASSIGNMENT_SAMPLE_LIMIT := 8
static var enabled:=false
static var phase_frame:=-1
static var phases: Dictionary={}
static var record_usec:=0
static var collected_frame:=-1
static var postdraw_phases: Dictionary={}
static var postdraw_record_usec:=0
static var slow_shader_assignments: Array[Dictionary] = []
var viewport: Viewport
var rows: Array=[]
var maximum_rows:=240
var previous:=0
var last_summary: Dictionary={}
var summary_at:=0
var frame_started:=0
var started_frame:=-1
var control_file:=""
var control_at:=0
var control_serial:=-1
var mode:="baseline"
var pipeline_monitors: Dictionary={}
var previous_pipeline_counts: Dictionary={}
var render_thread_info:=RenderThreadInfo.new()
var viewport_timing := ViewportTiming.new()
var render_started:=0
var render_boundary_count:=0
var scene_deferred_at := 0
var render_submit_at := 0
var render_post_draw_at := 0
var physics_first_at := 0
var physics_started := 0
var physics_end_at := 0
var physics_callback_usec := 0
var physics_steps := 0
var typical_frame_ms := HITCH_MIN_MS / HITCH_RATIO
var hitch_context: Callable
var hitch_count := 0
var recent_hitches: Array[Dictionary] = []
var worst_hitch: Dictionary = {}
var worker_statistics:=not OS.get_cmdline_user_args().has("--profile-summary=main")
var summary_generation:=0
var summary_task: int=-1
var summary_job
var summary_capture_ms:=0
var summary_stats:={"submitted":0,"completed":0,"stale":0,"pending":0,"peak_pending":0,"worker_ms":0.0,"max_worker_ms":0.0,"last_thread":0,"closed":false}
static func begin() -> int: return Time.get_ticks_usec() if enabled else 0
static func ensure_frame() -> void:
	var frame:=Engine.get_process_frames()
	if phase_frame!=frame: phase_frame=frame; phases={}; record_usec=0
static func finish(name: String,began: int) -> void:
	if not enabled or began<=0: return
	record(name,(Time.get_ticks_usec()-began)/1000.0)
static func finish_material_shader_assignment(variant: String, cache_hit: bool, began: int) -> void:
	if not enabled or began <= 0: return
	var milliseconds := (Time.get_ticks_usec() - began) / 1000.0
	record("publication_material_shader_assignment_ms", milliseconds)
	count("count_material_shader_assignments_cached" if cache_hit else "count_material_shader_assignments_new", 1)
	if milliseconds < SHADER_ASSIGNMENT_MIN_MS: return
	if slow_shader_assignments.size() >= SHADER_ASSIGNMENT_SAMPLE_LIMIT and milliseconds <= float(slow_shader_assignments.back().ms): return
	slow_shader_assignments.append({"variant":variant,"cache_hit":cache_hit,"ms":milliseconds,"process_frame":Engine.get_process_frames()})
	slow_shader_assignments.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.ms) > float(b.ms))
	if slow_shader_assignments.size() > SHADER_ASSIGNMENT_SAMPLE_LIMIT: slow_shader_assignments.pop_back()

static func finish_protocol_encode(kind: String, began: int, encoded_bytes: int) -> void:
	if not enabled or began <= 0: return
	var finished := Time.get_ticks_usec()
	var elapsed_ms := (finished - began) / 1000.0
	var labels := ProtocolLabels.outgoing_encode_labels(kind)
	ensure_frame()
	var after_collection := collected_frame == Engine.get_process_frames()
	var target := postdraw_phases if after_collection else phases
	target.protocol_encode = float(target.get("protocol_encode", 0.0)) + elapsed_ms
	target[labels[0]] = float(target.get(labels[0], 0.0)) + elapsed_ms
	target[labels[1]] = int(target.get(labels[1], 0)) + 1
	target[labels[2]] = int(target.get(labels[2], 0)) + encoded_bytes
	if after_collection: postdraw_record_usec += Time.get_ticks_usec() - finished
	else: record_usec += Time.get_ticks_usec() - finished

static func record(name: String,milliseconds: float) -> void:
	if not enabled: return
	var began:=Time.get_ticks_usec(); ensure_frame()
	# frame_post_draw continuations run after this owner's collector. Preserve
	# their spans for the next wall interval instead of clearing them unseen.
	if collected_frame==Engine.get_process_frames():
		postdraw_phases[name]=float(postdraw_phases.get(name,0.0))+milliseconds
		postdraw_record_usec+=Time.get_ticks_usec()-began
	else:
		phases[name]=float(phases.get(name,0.0))+milliseconds
		record_usec+=Time.get_ticks_usec()-began
static func count(name: String,value: int) -> void:
	if not enabled: return
	ensure_frame()
	if collected_frame==Engine.get_process_frames(): postdraw_phases[name]=int(postdraw_phases.get(name,0))+value
	else: phases[name]=int(phases.get(name,0))+value
static func record_batch(batch: Dictionary) -> void:
	if not enabled or batch.is_empty(): return
	var began:=Time.get_ticks_usec(); ensure_frame()
	var after_collection:=collected_frame==Engine.get_process_frames()
	var target: Dictionary=postdraw_phases if after_collection else phases
	for name in batch: target[str(name)]=float(target.get(str(name),0.0))+float(batch[name])
	if after_collection: postdraw_record_usec+=Time.get_ticks_usec()-began
	else: record_usec+=Time.get_ticks_usec()-began
func configure(value: Viewport, context: Callable = Callable()) -> void:
	viewport=value; process_priority=1000000
	hitch_context = context
	process_physics_priority = process_priority
	render_thread_info.request()
	var available:=ClassDB.class_get_integer_constant_list("Performance")
	for monitor in available:
		if str(monitor).begins_with("PIPELINE_COMPILATIONS_") or str(monitor).begins_with("RENDER_PIPELINE_COMPILATIONS_"): pipeline_monitors[str(monitor).to_lower()]=ClassDB.class_get_integer_constant("Performance",monitor)
	if not get_tree().process_frame.is_connected(start_frame): get_tree().process_frame.connect(start_frame)
	if not get_tree().physics_frame.is_connected(start_physics): get_tree().physics_frame.connect(start_physics)
	if not RenderingServer.frame_pre_draw.is_connected(start_render): RenderingServer.frame_pre_draw.connect(start_render)
	if not RenderingServer.frame_post_draw.is_connected(finish_render): RenderingServer.frame_post_draw.connect(finish_render)
	set_enabled(true)
func set_enabled(value: bool) -> void:
	summary_generation+=1
	enabled=value; rows.clear(); last_summary={}; previous=0; frame_started=0; started_frame=-1; summary_at=0; phases={}; phase_frame=-1; record_usec=0
	collected_frame=-1; postdraw_phases={}; postdraw_record_usec=0
	slow_shader_assignments.clear()
	previous_pipeline_counts={}
	viewport_timing.reset()
	render_started=0
	render_boundary_count=0
	typical_frame_ms = HITCH_MIN_MS / HITCH_RATIO
	reset_interval_markers()
	set_physics_process(value)
	if is_instance_valid(viewport): RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(),value)
func start_render() -> void:
	if enabled:
		render_started=Time.get_ticks_usec()
		render_submit_at = render_started
func finish_render() -> void:
	if not enabled or render_started<=0: return
	render_post_draw_at=Time.get_ticks_usec()
	var elapsed:=(render_post_draw_at-render_started)/1000.0
	render_started=0
	render_boundary_count+=1
	# Engine pre/post draw boundaries include render setup and waits. This is
	# wall time, not another additive CPU owner or a forced GPU synchronization.
	record("render_frame_wall_ms",elapsed)
	record("render_boundary_setup_cpu_ms",RenderingServer.get_frame_setup_time_cpu())
	count("count_render_boundaries",1)
func start_frame() -> void:
	if enabled and started_frame!=Engine.get_process_frames():
		ensure_frame(); started_frame=Engine.get_process_frames(); frame_started=Time.get_ticks_usec()
func start_physics() -> void:
	if not enabled or previous <= 0: return
	physics_started = Time.get_ticks_usec()
	if physics_first_at == 0: physics_first_at = physics_started
func _physics_process(_delta: float) -> void:
	if physics_started == 0: return
	physics_end_at = Time.get_ticks_usec()
	physics_callback_usec += physics_end_at - physics_started
	physics_started = 0
	physics_steps += 1
func mark_scene_deferred(interval_start: int) -> void:
	if enabled and previous == interval_start:
		scene_deferred_at = Time.get_ticks_usec()
func reset_interval_markers() -> void:
	scene_deferred_at = 0
	render_submit_at = 0
	render_post_draw_at = 0
	physics_first_at = 0
	physics_started = 0
	physics_end_at = 0
	physics_callback_usec = 0
	physics_steps = 0
func outside_segments(interval_start: int, callback_start: int) -> Dictionary:
	# Main-thread wall boundaries only. The render-submit signal follows
	# engine rendering sync. The deferred fence can include earlier deferred work.
	var segments: Dictionary = {}
	var cursor := interval_start
	if scene_deferred_at > cursor and scene_deferred_at <= callback_start:
		segments.collect_to_deferred_fence_ms = (scene_deferred_at - cursor) / 1000.0
		cursor = scene_deferred_at
	if render_submit_at > cursor and render_submit_at <= callback_start:
		var key := "deferred_fence_to_render_submit_ms" if cursor != interval_start else "collect_to_render_submit_ms"
		segments[key] = (render_submit_at - cursor) / 1000.0
		cursor = render_submit_at
		if render_post_draw_at > cursor and render_post_draw_at <= callback_start and (physics_first_at == 0 or render_post_draw_at <= physics_first_at):
			segments.render_submit_to_post_draw_signal_ms = (render_post_draw_at - cursor) / 1000.0
			cursor = render_post_draw_at
	if physics_first_at >= cursor and physics_end_at >= physics_first_at and physics_end_at <= callback_start:
		segments.before_physics_ms = (physics_first_at - cursor) / 1000.0
		var physics_span := physics_end_at - physics_first_at
		var callbacks := mini(physics_callback_usec, physics_span)
		segments.physics_callbacks_ms = callbacks / 1000.0
		segments.between_physics_steps_ms = (physics_span - callbacks) / 1000.0
		cursor = physics_end_at
	segments.remaining_before_process_ms = (callback_start - cursor) / 1000.0
	return segments
func retain_hitch(row: Dictionary, interval_start: int, now: int, threshold_ms: float) -> void:
	hitch_count += 1
	var phases_by_cost: Array[Dictionary] = []
	var registration := {}
	var emitted_ready := row.has("instance_ready_signal_ms") or row.has("postdraw_instance_ready_signal_ms")
	for name: String in row:
		if emitted_ready and (name.begins_with("instance_ready_") or name.begins_with("postdraw_instance_ready_") \
				or name.begins_with("count_instance_ready_") or name.begins_with("postdraw_count_instance_ready_")):
			registration[name] = row[name]
		if not row[name] is float: continue
		if name in ["wall_ms", "callback_envelope_ms", "accounted_callback_ms", "outside_callback_ms", "process_ms", "physics_ms"]: continue
		if name.begins_with("pipeline_") or name.begins_with("render_pipeline_"): continue
		if name.begins_with("protocol_encode_") or name.begins_with("postdraw_protocol_encode_"): continue
		if name in ["draws", "triangles", "nodes", "objects", "resources", "orphan_nodes"] or name.ends_with("_bytes"): continue
		var elapsed := float(row[name])
		if elapsed >= 0.5: phases_by_cost.append({"phase": name, "ms": elapsed})
	phases_by_cost.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.ms) > float(b.ms))
	if phases_by_cost.size() > HITCH_DETAIL_LIMIT: phases_by_cost.resize(HITCH_DETAIL_LIMIT)
	var pipeline_delta: Dictionary = {}
	for monitor: String in pipeline_monitors:
		var delta := int(row[monitor + "_delta"])
		if delta > 0: pipeline_delta[monitor] = delta
	var backlog_ms := (now - viewport_timing.requested_at) / 1000.0 if viewport_timing.pending else 0.0
	var hitch := {
		"id": hitch_count, "native_ticks_ms": now / 1000.0, "process_frame": collected_frame,
		"threshold_ms": threshold_ms, "wall_ms": row.wall_ms,
		"callback_envelope_ms": row.callback_envelope_ms, "outside_callback_ms": row.outside_callback_ms,
		"outside_segments": outside_segments(interval_start, clampi(frame_started if frame_started > 0 else now, interval_start, now)),
		"physics_steps": physics_steps, "render_sampler_pending_ms": backlog_ms,
		"render_cpu_ms": row.get("render_cpu_ms"), "render_gpu_ms": row.get("render_gpu_ms"),
		"render_sampler_queue_ms": row.get("render_sampler_queue_ms"), "render_sampler_delivery_ms": row.get("render_sampler_delivery_ms"),
		"pipeline_compilation_deltas": pipeline_delta, "draws": row.draws, "triangles": row.triangles,
		"area_transitions": int(row.get("count_area_transitions", 0)) + int(row.get("postdraw_count_area_transitions", 0)),
		"phases": phases_by_cost, "mode": mode, "control_serial": control_serial,
		"context": hitch_context.call() if hitch_context.is_valid() else {},
	}
	if row.has("viewport_visible_draws"):
		var viewport_lists := {}
		for key: String in row:
			if key.begins_with("viewport_"): viewport_lists[key] = row[key]
		hitch.viewport_lists = viewport_lists
	if render_submit_at > interval_start and physics_first_at > render_submit_at:
		hitch.submit_to_physics = FrameGap.capture(render_submit_at,physics_first_at)
		hitch.fps_limit = Engine.max_fps
		hitch.post_draw_before_physics = render_post_draw_at >= render_submit_at and render_post_draw_at <= physics_first_at
	# These spans include nested listener work. Keep the original names and frame phase.
	if not registration.is_empty(): hitch.instance_registration = registration
	var outgoing: Dictionary = {}
	for kind in ProtocolLabels.OUTGOING_ENCODE_LABELS:
		var labels: Array = ProtocolLabels.OUTGOING_ENCODE_LABELS[kind]
		if row.has(labels[0]):
			outgoing[kind] = {"ms": row[labels[0]], "count": row[labels[1]], "bytes": row[labels[2]]}
	if not outgoing.is_empty(): hitch.protocol_outgoing = outgoing
	recent_hitches.append(hitch)
	if recent_hitches.size() > HITCH_HISTORY: recent_hitches.pop_front()
	if worst_hitch.is_empty() or float(hitch.wall_ms) > float(worst_hitch.wall_ms): worst_hitch = hitch
func hitch_snapshot(include_history := false) -> Dictionary:
	var result := {
		"count": hitch_count,
		"latest": recent_hitches.back() if not recent_hitches.is_empty() else {},
		"worst": worst_hitch,
		"scope": "Outside segments partition time before process_frame. Time up to the deferred fence includes earlier deferred work. Time up to render submit can include engine cleanup, render sync and scheduling. Post-draw is signal delivery. Render samples are asynchronous. Named phases overlap their parents.",
	}
	if include_history: result.recent = recent_hitches.duplicate()
	if not slow_shader_assignments.is_empty(): result.slow_shader_assignments = slow_shader_assignments.duplicate()
	return result
func collect(now: int) -> Dictionary:
	var interval_start := previous
	var row: Dictionary=phases.duplicate() if phase_frame==Engine.get_process_frames() else {}
	for name in postdraw_phases: row["postdraw_"+str(name)]=postdraw_phases[name]
	row.postdraw_profiler_record_ms=postdraw_record_usec/1000.0
	postdraw_phases={}; postdraw_record_usec=0; collected_frame=Engine.get_process_frames()
	row.wall_ms=(now-previous)/1000.0 if previous>0 else 0.0; previous=now
	row.callback_envelope_ms=(now-maxi(frame_started,interval_start))/1000.0 if frame_started>0 else 0.0
	var accounted:=0.0
	for name in CALLBACKS: accounted+=float(row.get(name,0.0))
	row.accounted_callback_ms=accounted
	row.unattributed_callback_ms=maxf(0.0,float(row.callback_envelope_ms)-accounted)
	row.callback_overlap_ms=maxf(0.0,accounted-float(row.callback_envelope_ms))
	row.outside_callback_ms=maxf(0.0,float(row.wall_ms)-float(row.callback_envelope_ms))
	if render_submit_at > interval_start and physics_first_at > render_submit_at:
		row.submit_to_physics_ms = (physics_first_at - render_submit_at) / 1000.0
	row.profiler_record_ms=record_usec/1000.0
	row.process_ms=Performance.get_monitor(Performance.TIME_PROCESS)*1000.0
	row.physics_ms=Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.0
	# Viewport timing describes completed render work, which can arrive
	# later than the game frame. Include each completed sample once.
	row.merge(viewport_timing.take())
	row.render_setup_cpu_ms=RenderingServer.get_frame_setup_time_cpu()
	row.draws=Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	row.triangles=Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	row.nodes=Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	row.objects=Performance.get_monitor(Performance.OBJECT_COUNT)
	row.resources=Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	row.orphan_nodes=Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	row.memory_static_bytes=Performance.get_monitor(Performance.MEMORY_STATIC)
	row.video_memory_bytes=Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	row.texture_memory_bytes=Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
	row.buffer_memory_bytes=Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)
	for monitor in pipeline_monitors:
		var value:=Performance.get_monitor(int(pipeline_monitors[monitor])); row[monitor]=value
		row[monitor+"_delta"]=maxf(0.0,value-float(previous_pipeline_counts.get(monitor,value)))
		previous_pipeline_counts[monitor]=value
	if interval_start > 0:
		var threshold_ms := maxf(HITCH_MIN_MS, typical_frame_ms * HITCH_RATIO)
		if float(row.wall_ms) >= threshold_ms: retain_hitch(row, interval_start, now, threshold_ms)
		typical_frame_ms = lerpf(typical_frame_ms, minf(float(row.wall_ms), typical_frame_ms * 2.0), 0.05)
	reset_interval_markers()
	viewport_timing.request(viewport.get_viewport_rid())
	return row
func _process(_delta: float) -> void:
	poll_summary()
	if not is_instance_valid(viewport): return
	var began:=begin()
	if not control_file.is_empty() and Time.get_ticks_msec()-control_at>=200:
		control_at=Time.get_ticks_msec()
		if FileAccess.file_exists(control_file):
			var command: Variant=JSON.parse_string(FileAccess.get_file_as_string(control_file))
			if command is Dictionary and int(command.get("serial",-1))>control_serial:
				control_serial=int(command.serial); mode=str(command.get("mode","baseline")); summary_generation+=1; rows.clear(); last_summary={}; summary_at=0; viewport_timing.reset(); control.emit(command)
	if not enabled: return
	var now:=Time.get_ticks_usec(); var row:=collect(now)
	row.profiler_collect_ms=(Time.get_ticks_usec()-began)/1000.0
	rows.append(row)
	if rows.size()>maximum_rows: rows.pop_front()
	mark_scene_deferred.call_deferred(now)
func refresh_summary() -> void:
	poll_summary()
	if not enabled: return
	if worker_statistics:
		if summary_task<0 and (Time.get_ticks_msec()-summary_at>=500 or last_summary.is_empty()):
			var began:=begin(); summary_at=Time.get_ticks_msec(); summary_capture_ms=summary_at
			summary_job=SummaryJob.new()
			# Completed rows contain only numbers and are immutable after append.
			# The Array itself is a private copy, with one job maximum per owner.
			summary_task=WorkerThreadPool.add_task(summary_job.run.bind(rows.duplicate(),summary_generation),false,"Frame statistics")
			summary_stats.submitted+=1; summary_stats.pending=1; summary_stats.peak_pending=1; summary_stats.closed=false
			finish("profiler_summary_ms",began)
		return
	if Time.get_ticks_msec()-summary_at<500 and not last_summary.is_empty(): return
	var began:=begin(); summary_at=Time.get_ticks_msec()
	var computed: Dictionary=SummaryJob.calculate(rows)
	last_summary=describe_summary(computed,"main",summary_at)
	finish("profiler_summary_ms",began)

func snapshot() -> Dictionary:
	refresh_summary()
	if not enabled: return {"enabled":false}
	if worker_statistics and last_summary.is_empty(): return {"enabled":true,"frames":0,"metrics":{},"worst_frame":{},"pending":true,"summary_policy":"worker","mode":mode,"control_serial":control_serial,"hitches":hitch_snapshot()}
	return last_summary.merged({"hitches":hitch_snapshot(), "viewport_list_scope":ViewportTiming.LIST_SCOPE})
func describe_summary(computed: Dictionary,policy: String,captured_at: int) -> Dictionary:
	return {"enabled":true,"frames":computed.frames,"mode":mode,"control_serial":control_serial,"metrics":computed.metrics,"worst_frame":computed.worst_frame,"pending":false,"summary_policy":policy,"captured_at_ms":captured_at,"callback_owners":CALLBACKS,"pipeline_monitors":pipeline_monitors.keys(),"render_thread":render_thread_info.snapshot(),"scope":"Callback accounting covers instrumented main-thread owners, not complete engine internals. Child spans/self-time overlap. postdraw_ spans were recorded after the prior collection, belong to the next wall interval and may include asynchronous wall waits; never add them to callback CPU totals. Outside-callback time includes engine, rendering, physics, waits and scheduling; not an attribution to one of them. Pipeline counters are cumulative plus nonnegative per-frame deltas (first sample baseline zero); render counters are asynchronous. Worker summaries describe a completed captured window, not the current frame. Profiling has overhead; not clean FPS acceptance."}
func poll_summary() -> void:
	if summary_task<0 or not WorkerThreadPool.is_task_completed(summary_task): return
	WorkerThreadPool.wait_for_task_completion(summary_task)
	consume_summary()
func consume_summary() -> void:
	var began:=begin()
	var computed: Dictionary=summary_job.result; summary_job=null; summary_task=-1
	summary_stats.completed+=1; summary_stats.pending=0
	summary_stats.worker_ms+=float(computed.worker_ms); summary_stats.max_worker_ms=maxf(float(summary_stats.max_worker_ms),float(computed.worker_ms)); summary_stats.last_thread=int(computed.thread)
	if int(computed.generation)==summary_generation and enabled: last_summary=describe_summary(computed,"worker",summary_capture_ms)
	else: summary_stats.stale+=1
	finish("profiler_summary_poll_ms",began)
func close_summary() -> void:
	if summary_task>=0:
		WorkerThreadPool.wait_for_task_completion(summary_task)
		summary_generation+=1; consume_summary()
	summary_stats.closed=true
func _notification(what: int) -> void:
	if what==NOTIFICATION_PREDELETE: close_summary()
func _exit_tree() -> void:
	close_summary()
	if get_tree().process_frame.is_connected(start_frame): get_tree().process_frame.disconnect(start_frame)
	if get_tree().physics_frame.is_connected(start_physics): get_tree().physics_frame.disconnect(start_physics)
	if RenderingServer.frame_pre_draw.is_connected(start_render): RenderingServer.frame_pre_draw.disconnect(start_render)
	if RenderingServer.frame_post_draw.is_connected(finish_render): RenderingServer.frame_post_draw.disconnect(finish_render)
	render_started=0
	viewport_timing.reset()
	if is_instance_valid(viewport): RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(),false)
	enabled=false; phases={}; phase_frame=-1
	collected_frame=-1; postdraw_phases={}; postdraw_record_usec=0
	slow_shader_assignments.clear()
