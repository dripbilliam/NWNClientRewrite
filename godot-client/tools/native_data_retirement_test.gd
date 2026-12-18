extends SceneTree

const Retirement = preload("res://systems/native_data/data_retirement.gd")
const BURST := 96
var service = Retirement.new()
var start := -1
var batches: Array[Array] = []
var failures := 0

func _initialize() -> void:
	# Manually poll on the main thread to check each frame before and after
	# the two-boundary hold. Restrict concurrency to stress the task limit.
	service.maximum_pending = 1

func _require(ok: bool, reason: String) -> void:
	if not ok:
		push_error(reason)
		failures += 1

func _burst() -> void:
	var batch := []
	for n in BURST:
		var payload := {"owner": n, "decoded": ["inherited-controller-storage-v1", n]}
		service.defer_release(payload)
		batch.append(payload)
	batches.append(batch)

func _process(_delta: float) -> bool:
	var now := Engine.get_process_frames()
	if start == -1: start = now
	var age := now - start
	service.poll()
	if age <= 2: _burst()
	var status: Dictionary = service.snapshot()
	_require(status.deferred_batches == clampi(age - 1, 0, 2), "Wrong number of expired batches")
	_require(status.waiting_frames <= 2 and status.peak_pending <= 1, "Queue bounds exceeded")
	# Inspect only payloads still owned by the main thread.
	for i in range(maxi(0, age - 1), batches.size()):
		for n in BURST:
			_require(batches[i][n].get("owner") == n, "Released before two frame boundaries")
	if age < 3: return false
	var immediate := {"some": "unfenced, detached data"}
	service.retire(immediate)
	service.close()
	service.close()
	var final: Dictionary = service.snapshot()
	_require(final.pending == 0 and final.completed == 3 and final.submitted == 3, "Worker drain failed")
	_require(final.peak_batch == BURST and final.min_release_frames == 2, "Wrong batch size or release age")
	_require(final.worker_payloads == 2 * BURST and final.shutdown_payloads == BURST, "Missing shutdown data")
	_require(immediate.is_empty(), "Immediate retirement did not release data")
	for batch in batches:
		for payload in batch: _require(payload.is_empty(), "Data remained after shutdown")
	var late := {"late": 1}
	service.defer_release(late)
	_require(late.is_empty(), "Post-shutdown submission retained data")
	service.free()
	print("Retirement stress ", JSON.stringify(final), " failures=", failures)
	quit(1 if failures else 0)
	return false
