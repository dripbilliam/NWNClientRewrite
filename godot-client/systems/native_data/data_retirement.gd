extends Node
# Only detached parser/decoded Variant graphs belong here. Scene nodes, GPU
# resources and live mutable state remain on the presentation thread.
const Timing=preload("res://systems/native_render/frame_profile.gd")
var tasks: Array=[]
var deferred: Array=[]
var results: Array=[]
var mutex:=Mutex.new()
var maximum_pending:=12
var closed:=false
var stats:={"submitted":0,"completed":0,"peak_pending":0,"forced_drains":0,"deferred":0,"peak_deferred":0,"peak_batch":0,
	"deferred_batches":0,"worker_payloads":0,"shutdown_payloads":0,"min_release_frames":-1,"worker_ms":0.0,"max_worker_ms":0.0,"threads":[]}
func _enter_tree() -> void: get_parent().set_meta("native_data_retirement",self)
func defer_release(payload: Dictionary) -> void:
	if payload.is_empty(): return
	if closed: payload.clear(); return
	poll()
	# queue_free releases physical owners at frame end. One entry per frame
	# keeps every payload alive for two boundaries even during a full area clear.
	var frame:=Engine.get_process_frames()
	if deferred.is_empty() or deferred.back().frame!=frame:
		deferred.append({"frame":frame,"payloads":[]})
		stats.peak_deferred=maxi(int(stats.peak_deferred),deferred.size())
	var batch: Array=deferred.back().payloads
	batch.append(payload)
	stats.deferred+=1
	stats.peak_batch=maxi(int(stats.peak_batch),batch.size())
func retire(payload: Dictionary) -> void:
	if payload.is_empty(): return
	if closed: payload.clear(); return
	poll()
	_submit([payload])

func _submit(batch: Array) -> void:
	while tasks.size()>=maximum_pending:
		stats.forced_drains+=1
		WorkerThreadPool.wait_for_task_completion(int(tasks.pop_front()))
	tasks.append(WorkerThreadPool.add_task(_release.bind(batch),false,"Release native decoded data"))
	stats.submitted+=1
	stats.peak_pending=maxi(stats.peak_pending,tasks.size())

func _release(batch: Array) -> void:
	var began:=Time.get_ticks_usec()
	for payload: Dictionary in batch: payload.clear()
	var result:={"ms":(Time.get_ticks_usec()-began)/1000.0,"thread":OS.get_thread_caller_id()}
	mutex.lock(); results.append(result); mutex.unlock()
func poll() -> void:
	for task in tasks.duplicate():
		if WorkerThreadPool.is_task_completed(int(task)): WorkerThreadPool.wait_for_task_completion(int(task)); tasks.erase(task)
	mutex.lock(); var finished:=results; results=[]; mutex.unlock()
	for result in finished:
		stats.completed+=1; stats.worker_ms+=float(result.ms); stats.max_worker_ms=maxf(stats.max_worker_ms,float(result.ms))
		if not stats.threads.has(result.thread): stats.threads.append(result.thread)
	var frame:=Engine.get_process_frames()
	while not deferred.is_empty() and frame-int(deferred[0].frame)>=2:
		var entry: Dictionary=deferred.pop_front()
		var age:=frame-int(entry.frame)
		if stats.min_release_frames<0 or age<stats.min_release_frames: stats.min_release_frames=age
		stats.deferred_batches+=1
		stats.worker_payloads+=entry.payloads.size()
		_submit(entry.payloads)

func _process(_delta: float) -> void:
	var began:=Timing.begin(); poll(); Timing.finish("callback_data_retirement",began)
func snapshot() -> Dictionary:
	var result:=stats.duplicate(true); result.pending=tasks.size()+deferred.size(); result.waiting_frames=deferred.size(); return result
func close() -> void:
	if closed: return
	closed=true
	for task in tasks: WorkerThreadPool.wait_for_task_completion(int(task))
	tasks.clear()
	# No future frame is guaranteed at shutdown. Release unexpired batches on
	# the scene thread after all existing workers have joined.
	for entry in deferred:
		for payload: Dictionary in entry.payloads: payload.clear()
		stats.shutdown_payloads+=entry.payloads.size()
	deferred.clear()
	poll()
func _exit_tree() -> void:
	close()
	if is_instance_valid(get_parent()) and get_parent().get_meta("native_data_retirement",null)==self: get_parent().remove_meta("native_data_retirement")
