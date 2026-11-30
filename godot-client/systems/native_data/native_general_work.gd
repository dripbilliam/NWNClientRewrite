extends RefCounted

# A single process-wide group for stock GeneralWork callers. WorkerThreadPool
# remains the owner of the engine and other client background work.
const BACKEND := &"NwnResourceIndex"
const GATE := &"general_work_idle"
enum Gate { WORKER_COUNT, OPEN, EPOCH, WAKE_ONE, WAKE_ALL, WAIT, SET_WAIT, CLOSE }

class Task:
	var id: int
	var callback: Callable
	var finished := false
	var complete: Semaphore

	func _init(identity: int, work: Callable, track_completion: bool) -> void:
		id = identity
		callback = work
		if track_completion: complete = Semaphore.new()

var _owner := 0
var _next_id := 1
var _closing := false
var _workers: Array[Thread] = []
var _pending: Array[Task] = []
var _tasks := {}
var _guard := Mutex.new()


static func available() -> bool:
	return OS.get_name() == "Windows" and ClassDB.class_exists(BACKEND) and ClassDB.class_has_method(BACKEND,GATE)


func _idle_gate(operation: Gate, value: int = 0) -> int:
	return int(ClassDB.class_call_static(BACKEND,GATE,int(operation),_owner,value))


func start(maximum: int, idle_usec: int) -> bool:
	if _owner != 0 or _closing or not available(): return false
	var count := _idle_gate(Gate.WORKER_COUNT,maximum)
	if count < 1: return false
	_owner = get_instance_id()
	if _idle_gate(Gate.OPEN,idle_usec) < 0:
		_owner = 0
		return false
	for index in count:
		var worker := Thread.new()
		if worker.start(_run_worker) != OK:
			close()
			return false
		_workers.append(worker)
	return true


func worker_count() -> int:
	return _workers.size()


func set_idle_wait(usec: int) -> bool:
	return _owner != 0 and _idle_gate(Gate.SET_WAIT,usec) > 0


func add_task(callback: Callable, track_completion: bool = true) -> int:
	if not callback.is_valid(): return -1
	_guard.lock()
	if _owner == 0 or _closing:
		_guard.unlock()
		return -1
	var task := Task.new(_next_id,callback,track_completion)
	_next_id += 1
	if track_completion: _tasks[task.id] = task
	_pending.append(task)
	_guard.unlock()
	_idle_gate(Gate.WAKE_ONE)
	return task.id


func _run_worker() -> void:
	while true:
		_guard.lock()
		if _pending.is_empty():
			var observed := _idle_gate(Gate.EPOCH)
			var should_stop := _closing
			_guard.unlock()
			if should_stop: return
			_idle_gate(Gate.WAIT,observed)
			continue
		var task: Task = _pending.pop_front()
		_guard.unlock()
		task.callback.call()
		if task.complete != null:
			_guard.lock()
			task.finished = true
			_guard.unlock()
			task.complete.post()


func is_task_completed(id: int) -> bool:
	_guard.lock()
	var task: Task = _tasks.get(id)
	var finished := task != null and task.finished
	_guard.unlock()
	return finished


func wait_for_task_completion(id: int) -> void:
	_guard.lock()
	var task: Task = _tasks.get(id)
	_guard.unlock()
	if task == null: return
	task.complete.wait()
	_guard.lock()
	_tasks.erase(id)
	_guard.unlock()


func close() -> void:
	if _owner == 0: return
	_guard.lock()
	_closing = true
	_guard.unlock()
	_idle_gate(Gate.WAKE_ALL)
	for worker in _workers: worker.wait_to_finish()
	_workers.clear()
	_idle_gate(Gate.CLOSE)
	_guard.lock()
	_owner = 0
	_tasks.clear()
	_guard.unlock()
