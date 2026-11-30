extends RefCounted
const Accounting=preload("res://systems/native_data/resource_index_backend.gd")
# Bounded, data-only memory tier above the existing content-addressed disk
# cache. Catalog mounting/reset invalidates request bindings. Returned graphs
# are private copies, so callers cannot mutate another actor's cached source.
var mutex:=Mutex.new()
var epoch:=0
var maximum_bytes:=256*1024*1024
var maximum_entries:=512
var entries: Dictionary={}
var requests: Dictionary={}
var order: Array=[]
var bytes:=0
var hits:=0
var misses:=0
var evictions:=0
var flights: Dictionary={}
var coalesced:=0
var accounting:={"native":0,"serialized":0,"hinted":0,"usec":0,"shared_storage":0,"bounded":0}
var _payload_budget: PayloadBudget
var _payload_bytes:=0
var _payload_owner_id:=0

class PayloadBudget extends RefCounted:
	const DEFAULT_FRACTION:=0.125
	const MIN_BYTES:=64*1024*1024
	var mutex:=Mutex.new()
	var physical_bytes: int
	var requested_fraction:=DEFAULT_FRACTION
	var maximum_bytes:=-1
	var used_bytes:=0
	var next_sequence:=0
	var stores: Dictionary={}

	func _init(physical: int) -> void:
		physical_bytes=physical

	func apply(fraction: float) -> bool:
		if not is_finite(fraction) or fraction<0.01 or fraction>0.8: return false
		mutex.lock()
		requested_fraction=fraction
		var raw:=int(float(physical_bytes)*fraction)
		var proposed:=maxi(MIN_BYTES,raw)
		var accepted:=physical_bytes>0 and raw<=physical_bytes and proposed>=used_bytes
		if accepted: maximum_bytes=proposed
		mutex.unlock()
		return accepted

	func snapshot() -> Dictionary:
		mutex.lock()
		var state:={"physical_bytes":physical_bytes,"requested_fraction":requested_fraction,
			"effective_bytes":maximum_bytes,"used_bytes":used_bytes,"stores":stores.size()}
		mutex.unlock()
		return state

	func make_room_unlocked(size: int,detached: Array,held_stores: Array) -> void:
		if maximum_bytes<0 or used_bytes+size<=maximum_bytes: return
		# Keep strong references past unlock even when a retiring catalog is
		# otherwise held only by a worker. Its last reference can reenter cleanup.
		for holder: WeakRef in stores.values():
			var store: Variant=holder.get_ref()
			if store!=null: held_stores.append(store)
		while used_bytes+size>maximum_bytes:
			var oldest: Variant=null
			var sequence:=next_sequence
			for store in held_stores:
				var first: int=store.first_payload_sequence_unlocked()
				if first<sequence: oldest=store; sequence=first
			if oldest==null: return
			oldest.evict_first_unlocked(detached)

func attach_payload_budget(budget: PayloadBudget) -> void:
	# Called on a freshly constructed raw-byte store, before publication.
	_payload_budget=budget
	_payload_owner_id=get_instance_id()
	mutex=budget.mutex
	mutex.lock()
	budget.stores[_payload_owner_id]=weakref(self)
	mutex.unlock()

func _notification(what: int) -> void:
	if what!=NOTIFICATION_PREDELETE or _payload_budget==null: return
	mutex.lock()
	_payload_budget.used_bytes-=_payload_bytes
	_payload_budget.stores.erase(_payload_owner_id)
	mutex.unlock()

func first_payload_sequence_unlocked() -> int:
	return _payload_budget.next_sequence if order.is_empty() else int(entries[order[0]].payload_sequence)

func evict_first_unlocked(detached: Array) -> void:
	var old: String=order.pop_front()
	var entry: Dictionary=entries[old]
	detached.append(entry)
	entries.erase(old)
	bytes-=int(entry.bytes)
	evictions+=1
	if _payload_budget!=null:
		var charge:=int(entry.payload_bytes)
		_payload_bytes-=charge
		_payload_budget.used_bytes-=charge
	for key in requests.keys():
		if requests[key]==old: requests.erase(key)

func begin_data(request: String,expected: int,private_graph: bool=true) -> Dictionary:
	var flight_key:=str(expected)+":"+request
	mutex.lock()
	if expected==epoch and requests.has(request) and entries.has(requests[request]):
		var saved: Dictionary=entries[requests[request]].value; hits+=1; mutex.unlock()
		return {"owner":false,"value":saved.duplicate(true) if private_graph else saved,"wait_us":0}
	if not flights.has(flight_key):
		flights[flight_key]={"wake":Semaphore.new(),"waiters":0,"value":{}}
		misses+=1; mutex.unlock(); return {"owner":true}
	var flight: Dictionary=flights[flight_key]; flight.waiters+=1; coalesced+=1; mutex.unlock()
	var began:=Time.get_ticks_usec(); flight.wake.wait()
	return {"owner":false,"value":flight.value.duplicate(true) if private_graph else flight.value,"wait_us":Time.get_ticks_usec()-began}
func finish_data(request: String,expected: int,value: Dictionary) -> void:
	var flight_key:=str(expected)+":"+request
	mutex.lock()
	if not flights.has(flight_key): mutex.unlock(); return
	var flight: Dictionary=flights[flight_key]
	# save_data has already frozen a private graph. Reuse that immutable graph
	# for followers; successful leaders keep their own independently mutable copy.
	var frozen: Dictionary=entries[requests[request]].value if expected==epoch and requests.has(request) and entries.has(requests[request]) else {}
	mutex.unlock()
	if frozen.is_empty(): frozen=value.duplicate(true)
	mutex.lock(); flight.value=frozen; flights.erase(flight_key); var count:=int(flight.waiters); mutex.unlock()
	for index in count: flight.wake.post()
var last_snapshot: Dictionary={"generation":0,"entries":0,"estimated_bytes":0,"maximum_bytes":256*1024*1024,"hits":0,"misses":0,"evictions":0,"inflight":0,"coalesced":0,"metadata_busy":false}
func generation() -> int:
	mutex.lock(); var value:=epoch; mutex.unlock(); return value
func clear() -> void:
	mutex.lock(); epoch+=1
	var detached:={"entries":entries,"requests":requests,"order":order}; entries={}; requests={}; order=[]; bytes=0
	if _payload_budget!=null:
		_payload_budget.used_bytes-=_payload_bytes
		_payload_bytes=0
	mutex.unlock()
	# Recursive Variant destruction can take seconds for expanded model graphs.
	# Never hold the shared catalog lock while releasing those graphs.
	detached.clear()
func load_data(request: String,expected: int,private_graph: bool=true) -> Dictionary:
	mutex.lock()
	if expected!=epoch or not requests.has(request) or not entries.has(requests[request]): misses+=1; mutex.unlock(); return {}
	var value: Dictionary=entries[requests[request]].value; hits+=1; mutex.unlock()
	return value.duplicate(true) if private_graph else value
func save_data(request: String,identity: String,value: Dictionary,expected: int,size_hint: int=-1,retain_immutable: bool=false,alias: String="") -> void:
	var began:=Time.get_ticks_usec(); var cost:=Accounting.retained_cost(value,maximum_bytes) if size_hint<0 else {}
	var measured: bool=cost.has("estimated_bytes"); var size:=size_hint if size_hint>=0 else (int(cost.estimated_bytes) if measured else var_to_bytes(value).size())
	mutex.lock(); accounting["hinted" if size_hint>=0 else ("native" if measured else "serialized")]+=1; accounting.usec+=Time.get_ticks_usec()-began; accounting.shared_storage+=int(cost.get("shared",0)); accounting.bounded+=int(cost.get("bounded",0)); mutex.unlock()
	if size>maximum_bytes or size<=0: return
	# Borrowing is restricted to an internal immutable source graph. Callers
	# requesting private state retain the deep-copy default.
	var copy: Dictionary=value if retain_immutable else value.duplicate(true)
	var detached: Array=[]
	var held_stores: Array=[]
	mutex.lock()
	if epoch!=expected: mutex.unlock(); return
	if not entries.has(identity):
		var entry:={"value":copy,"bytes":size}
		var payload: Variant=value.get("bytes") if _payload_budget!=null else null
		var charge: int=payload.size() if payload is PackedByteArray else 0
		if _payload_budget!=null and _payload_budget.maximum_bytes>=0 and charge>_payload_budget.maximum_bytes:
			mutex.unlock()
			return
		while not order.is_empty() and (bytes+size>maximum_bytes or entries.size()>=maximum_entries):
			evict_first_unlocked(detached)
		if _payload_budget!=null:
			_payload_budget.make_room_unlocked(charge,detached,held_stores)
			if _payload_budget.maximum_bytes>=0 and _payload_budget.used_bytes+charge>_payload_budget.maximum_bytes:
				mutex.unlock()
				return
			entry.payload_bytes=charge
			entry.payload_sequence=_payload_budget.next_sequence
			_payload_budget.next_sequence+=1
			_payload_bytes+=charge
			_payload_budget.used_bytes+=charge
		entries[identity]=entry; order.append(identity); bytes+=size
	requests[request]=identity
	if not alias.is_empty(): requests[alias]=identity
	mutex.unlock()
	detached.clear() # Worker-owned data disposal, outside the presentation lock.
func snapshot() -> Dictionary:
	# Frame diagnostics cannot wait behind a resource worker. The last snapshot
	# is owned only by this observer; worker code never mutates that dictionary.
	if not mutex.try_lock():
		var previous:=last_snapshot.duplicate(); previous.metadata_busy=true; return previous
	var value:={"generation":epoch,"entries":entries.size(),"estimated_bytes":bytes,"maximum_bytes":maximum_bytes,"hits":hits,"misses":misses,"evictions":evictions,"inflight":flights.size(),"coalesced":coalesced,"metadata_busy":false,"accounting":accounting.duplicate()}; mutex.unlock()
	last_snapshot=value; return value.duplicate()
func retained_size(request: String,expected: int) -> int:
	mutex.lock()
	var result:=int(entries[requests[request]].bytes) if expected==epoch and requests.has(request) and entries.has(requests[request]) else 0
	mutex.unlock(); return result
