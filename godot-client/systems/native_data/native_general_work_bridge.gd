extends RefCounted

const Queue := preload("res://systems/native_data/native_general_work.gd")
const VERSION := 1
const KINDS := ["general-work-acquire", "general-work-cancel", "general-work-complete"]
var _queue: Queue
var _send: Callable
var _leases := {}
var _last_id := 0


func bind_queue(queue: Queue, send_message: Callable) -> void:
	_queue = queue
	_send = send_message


func available() -> bool:
	return _queue != null


func receive(message: Dictionary, current_connection: int) -> void:
	if _queue == null: return
	var connection := _scope_number(message.get("connection"),0)
	var id := _scope_number(message.get("requestId"),1)
	if id < 0 or connection < 0: return
	if message.get("kind") == "general-work-acquire":
		if connection != current_connection or id <= _last_id: return
		_last_id = id
		var lease := Semaphore.new()
		_leases[id] = {"connection":connection,"release":lease}
		var submitted := _queue.add_task(func():
			_publish_started.call_deferred(id)
			lease.wait(), false)
		if submitted < 0:
			_leases.erase(id)
			_send.call({"kind":"general-work-started","requestId":id,"connection":connection,"admitted":false})
		return
	if _leases.has(id) and _leases[id].connection == connection:
		_release(id)


func _publish_started(id: int) -> void:
	if not _leases.has(id): return
	_send.call({"kind":"general-work-started","requestId":id,"connection":_leases[id].connection,"admitted":true})


func _release(id: int) -> void:
	var lease: Semaphore = _leases[id].release
	_leases.erase(id)
	lease.post()


func close() -> void:
	for id: int in _leases.keys(): _release(id)
	_queue = null
	_send = Callable()


func _scope_number(value: Variant, minimum: int) -> int:
	if not (value is int or value is float) or not is_finite(float(value)): return -1
	if value < minimum or value > 9007199254740991 or floor(float(value)) != float(value): return -1
	return int(value)
