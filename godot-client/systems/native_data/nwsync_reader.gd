extends RefCounted
# Native read-only SQLite helper. Requests are serialized across asset workers;
# only raw cache records cross this pipe, never renderer-prepared data.
const LIMIT:=256*1024*1024
const TRACE_CONTROL:=8
const TRACE_THRESHOLD_DEFAULT:=800
const TRACE_THRESHOLD_MAX:=60000
static var _trace_mutex:=Mutex.new()
static var _trace_preferences: Dictionary={"generation":0,"mask":0,"threshold":TRACE_THRESHOLD_DEFAULT,"directory":""}
var child: Dictionary={}
var mutex:=Mutex.new()
var closed:=false
var timeout_ms:=30000
var _trace_generation:=0
var _trace_enabled:=false
var _trace_reported_unavailable:=false

static func supports_sqlite_trace(executable: String,directory: String) -> bool:
	var probe=new()
	probe.timeout_ms=600
	if not probe.open(executable,directory):return false
	var request:=PackedByteArray([0,0,0,0,0])
	request.encode_u32(1,TRACE_THRESHOLD_DEFAULT)
	var reply: Dictionary=probe._request(TRACE_CONTROL,request)
	probe.close()
	return reply.has("bytes") and reply.bytes.is_empty()

static func configure_sqlite_trace(profile_enabled: bool,threshold_msec: int,statements_enabled: bool,trace_directory: String) -> bool:
	var mask: int=int(statements_enabled)|(int(profile_enabled)<<1)
	if threshold_msec<0 or threshold_msec>TRACE_THRESHOLD_MAX or (mask!=0 and not trace_directory.is_absolute_path()): return false
	if mask!=0 and not DirAccess.dir_exists_absolute(trace_directory):
		if DirAccess.make_dir_recursive_absolute(trace_directory)!=OK:return false
	_trace_mutex.lock()
	if _trace_preferences.mask!=mask or _trace_preferences.threshold!=threshold_msec or _trace_preferences.directory!=trace_directory:
		_trace_preferences={"generation":int(_trace_preferences.generation)+1,"mask":mask,"threshold":threshold_msec,"directory":trace_directory}
	_trace_mutex.unlock()
	return true

func _sync_sqlite_trace() -> void:
	_trace_mutex.lock()
	var current:=_trace_preferences
	_trace_mutex.unlock()
	if _trace_generation==current.generation: return
	_trace_generation=current.generation
	if not _trace_enabled and int(current.mask)==0: return
	if closed or child.is_empty(): return
	var payload:=PackedByteArray()
	payload.resize(5)
	payload[0]=current.mask
	payload.encode_u32(1,current.threshold)
	if int(current.mask)!=0:
		var filename:="-".join(["nwn-sqlite-trace-godot",str(OS.get_process_id()),str(child.pid)])+".log"
		payload.append_array(String(current.directory).path_join(filename).to_utf8_buffer())
	var result:=_request(TRACE_CONTROL,payload)
	if not result.has("bytes"):
		if not _trace_reported_unavailable: push_warning("SQLite tracing is unavailable for this NWSync helper.")
		_trace_reported_unavailable=true
	else:
		_trace_enabled=int(current.mask)!=0

func open(executable: String, directory: String) -> bool:
	if not child.is_empty() or closed or not executable.is_absolute_path() or not directory.is_absolute_path(): return false
	child=OS.execute_with_pipe(executable,PackedStringArray([directory]),false)
	return child.has("stdio") and child.has("pid")
func exact(pipe: FileAccess, count: int, deadline: int) -> PackedByteArray:
	var result:=PackedByteArray()
	while result.size()<count and Time.get_ticks_msec()<deadline:
		var part:=pipe.get_buffer(mini(65536,count-result.size()))
		if not part.is_empty(): result.append_array(part)
		elif not OS.is_process_running(int(child.pid)): break
		else: OS.delay_usec(1000)
	return result
func request(operation: int, payload: PackedByteArray) -> Dictionary:
	var began:=Time.get_ticks_usec()
	mutex.lock()
	var acquired:=Time.get_ticks_usec()
	var result: Dictionary
	if not closed and (operation not in [1,2,4,5,6,7] or payload.size()>40):
		result={"error":"Invalid native NWSync request"}
	else:
		_sync_sqlite_trace()
		result=_request(operation,payload)
	result.timings={"wait_us":acquired-began,"pipe_us":Time.get_ticks_usec()-acquired}
	mutex.unlock()
	return result
func _request(operation: int, payload: PackedByteArray) -> Dictionary:
	if closed or child.is_empty(): return {"error":"Native NWSync reader is closed"}
	var pipe: FileAccess=child.stdio
	var frame:=PackedByteArray(); frame.resize(5); frame.encode_u32(0,payload.size()+1); frame[4]=operation; frame.append_array(payload)
	pipe.store_buffer(frame)
	var deadline:=Time.get_ticks_msec()+timeout_ms
	var header:=exact(pipe,4,deadline)
	if header.size()!=4: _close(); return {"error":"Native NWSync reader timed out or exited"}
	var length:=int(header.decode_u32(0))
	if length<1 or length>LIMIT+1: _close(); return {"error":"Native NWSync response exceeds bound"}
	var body:=exact(pipe,length,deadline)
	if body.size()!=length: _close(); return {"error":"Native NWSync response is incomplete"}
	if body[0]==1: return {"missing":true}
	if body[0]!=0: return {"error":"Native NWSync cache rejected the request"}
	return {"bytes":body.slice(1)}
func close() -> void:
	mutex.lock(); _close(); mutex.unlock()
func _close() -> void:
	if closed: return
	closed=true
	if child.is_empty(): return
	var pid:=int(child.pid)
	child.stdio.close()
	if child.has("stderr"): child.stderr.close()
	var deadline:=Time.get_ticks_msec()+100
	while OS.is_process_running(pid) and Time.get_ticks_msec()<deadline: OS.delay_usec(1000)
	if OS.is_process_running(pid): OS.kill(pid)
	child.clear()
func _notification(what: int) -> void:
	# During RefCounted destruction GDScript method dispatch may already have
	# lost its script instance. Release native handles here without self calls.
	if what==NOTIFICATION_PREDELETE and not closed:
		closed=true
		if not child.is_empty():
			child.stdio.close()
			if child.has("stderr"): child.stderr.close()
			if OS.is_process_running(int(child.pid)): OS.kill(int(child.pid))
