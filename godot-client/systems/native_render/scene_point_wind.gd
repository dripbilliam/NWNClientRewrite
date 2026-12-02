extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Kernel=preload("res://systems/native_render/particle_kernel.gd")
const M=preload("res://systems/native_render/particle_math.gd")
var native_owner: RefCounted
var token:=0
var rng
var maximum_records:=32768
var closed:=false
var failure:=""
var last_noise_draws:=0
var point_count:=0
var grass_batch_available := false
var _typed_grass_surface_available := false
var area_signature: Array=[]
var parameters: Dictionary={}
var stats:={"added":0,"expired":0,"frames":0,"samples":0,"peak_records":0}
# Explicit diagnostics only; runtime never exports noise tables or points.
var state: Dictionary:
	get:
		if native_owner==null: return {"records":[],"capacity":0}
		var raw: Dictionary=native_owner.call("dispatch",4,{})
		return {"capacity":int(raw.capacity),"records":raw.records.map(func(row):return {"position":row.slice(0,3),"radius":row[3],"duration":row[4],"remaining":row[5],"strength":row[6]})}
func _ready() -> void:
	process_priority=10
	if not Kernel.available() or not ClassDB.class_exists("NwnWindManager"): failure="Native scene wind kernel is unavailable"; return
	var ancestor:=get_parent()
	while ancestor!=null:
		if ancestor.has_meta("native_particle_random"): rng=ancestor.get_meta("native_particle_random"); break
		ancestor=ancestor.get_parent()
	if rng==null: rng=preload("res://systems/native_render/particle_random.gd").new()
	native_owner=ClassDB.instantiate("NwnWindManager")
	var result: Dictionary=native_owner.call("dispatch",0,{"seed":rng.state,"deviation":0.0,"pitch":0.0,"cache":not OS.get_cmdline_user_args().has("--wind-cache=off")})
	if not accept(result): return
	token=int(native_owner.call("dispatch",6,{}))
	grass_batch_available = native_owner.call("dispatch",12,{}) == 1
	_typed_grass_surface_available = grass_batch_available and native_owner.has_method(&"advance_grass_surface")
func accept(value: Dictionary,sync_rng: bool=true) -> bool:
	if value.has("error"): failure=str(value.error); return false
	if sync_rng and value.has("seed"):
		rng.state=int(value.seed); rng.draws+=int(value.draws)-last_noise_draws; last_noise_draws=int(value.draws)
	return true
func set_area(fields: Dictionary) -> bool:
	if closed or native_owner==null: return false
	var signature: Array=[]
	for name in ["e4","e8","ec","f0","f4","f8","fc"]: signature.append(fields.get(name))
	if signature==area_signature: return true
	var power:=int(fields.get("e4",0)); var direction:=[0.7071067690849304,0.7071067690849304,0.0]
	var magnitude:=0.0; var yaw:=0.0; var pitch:=0.0
	match power:
		0: pass
		1: magnitude=1.0; yaw=100.0; pitch=3.0
		2: magnitude=2.0; yaw=150.0; pitch=5.0
		3:
			for name in ["e8","ec","f0","f4","f8","fc"]:
				if not fields.get(name) is float and not fields.get(name) is int: failure="Native custom area wind fields are unavailable"; return false
			direction=[M.f(fields.e8),M.f(fields.ec),M.f(fields.f0)]; magnitude=M.f(fields.f4); yaw=M.f(fields.f8); pitch=M.f(fields.fc)
		_: failure="Native area wind power is invalid"; return false
	# Original helper7e6870 formats renderer commands with %f before the
	# scene converts degrees to radians. Retain its six decimal boundary.
	var wind: Array=direction.map(func(value):return M.f(float("%.6f"%M.f(M.f(value)*magnitude))))
	parameters={"wind":wind,"deviation":M.f(M.f(float("%.6f"%yaw))*M.f(0.017453292)),"pitch":M.f(M.f(float("%.6f"%pitch))*M.f(0.017453292))}
	var result: Variant=native_owner.call("dispatch",5,parameters)
	if result is Dictionary and result.has("error"): failure=str(result.error); return false
	area_signature=signature; return true
func add_source(position: Array,radius: float,duration: float,strength: float) -> bool:
	if closed or native_owner==null: failure="Native point-wind scene is retired"; return false
	if point_count>=maximum_records: failure="Native point-wind source allocation exceeds explicit limit"; return false
	if not accept(native_owner.call("dispatch",3,{"position":position,"radius":radius,"duration":duration,"strength":strength}),false): return false
	point_count+=1; stats.added+=1; stats.peak_records=maxi(stats.peak_records,point_count); return true
func tick(delta: float) -> void:
	if closed or native_owner==null or not failure.is_empty(): return
	var result: Dictionary=native_owner.call("dispatch",1,{"seed":rng.state,"delta":delta})
	if not accept(result): return
	stats.expired+=point_count-int(result.points); point_count=int(result.points); stats.frames+=1
func point_vector(position: Array) -> Array:
	if closed or native_owner==null: return []
	stats.samples+=1
	return native_owner.call("dispatch",8,{"position":position})
func grass_sampling_available() -> bool:
	if closed or native_owner == null or not failure.is_empty(): return false
	var sample: Variant = native_owner.call("dispatch", 10, {"position": [0.0, 0.0, 0.0], "factor": 1.0})
	return sample is Array and sample.size() == 3
func advance_grass_positions(positions: PackedByteArray, vertex_count: int, mode: int, delta: float, height: float, magnitude: float,
		compact_publication: bool = false) -> Dictionary:
	if not grass_batch_available or closed or native_owner == null:
		return {}
	var request := {"positions":positions,"mode":mode,"delta":delta,"height":height,"magnitude":magnitude}
	if compact_publication:
		request["compact_publication"] = true
	var result: Variant = native_owner.call("dispatch", 12, request)
	if not result is Dictionary or result.has("error"):
		return {}
	stats.samples += int(vertex_count / 6.0)
	return result

func advance_grass_surface(positions: PackedByteArray, vertex_count: int, mode: int,
		delta: float, height: float, magnitude: float) -> Variant:
	if not grass_batch_available or closed or native_owner == null:
		return null
	if not _typed_grass_surface_available:
		var result := advance_grass_positions(positions, vertex_count, mode, delta, height, magnitude, true)
		return true if result.get("unchanged", false) == true else result
	var result: Variant = native_owner.call(&"advance_grass_surface", positions, mode, delta, height, magnitude)
	if result == null:
		return null
	stats.samples += int(vertex_count / 6.0)
	return result

func grass_ambient_magnitude() -> float:
	var value: Array = parameters.get("wind", [0.0, 0.0, 0.0])
	return Vector3(value[0], value[1], value[2]).length()
func grass_ambient_vector(position: Vector3) -> Vector3:
	var sample: Array = native_owner.call("dispatch", 10, {"position": [position.x, position.y, position.z], "factor": 1.0})
	return Vector3(sample[0], sample[1], sample[2])
func grass_point_vector(position: Vector3) -> Vector3:
	var sample := point_vector([position.x, position.y, position.z])
	return Vector3(sample[0], sample[1], sample[2])
func stock_render_points() -> PackedByteArray:
	if closed or native_owner == null:
		return PackedByteArray()
	var payload: Variant = native_owner.call("dispatch", 11, {})
	if not payload is PackedByteArray or payload.size() < 16:
		return PackedByteArray()
	var count: int = payload.decode_u32(12)
	if count > 128 or payload.size() != 16 + count * 28:
		return PackedByteArray()
	return payload
func wind_vector(position: Array,factor: float) -> Array:
	if closed or native_owner==null: return []
	stats.samples+=1
	var result: Variant=native_owner.call("dispatch",2,{"position":position,"factor":factor})
	if result is Dictionary: failure=str(result.get("error","Native wind sampling failed")); return []
	return result
func _process(delta: float) -> void:
	var began:=Timing.begin(); tick(delta); Timing.finish("callback_wind",began)
func snapshot() -> Dictionary:
	var out:=stats.duplicate(); var native: Dictionary=native_owner.call("dispatch",7,{}) if native_owner!=null else {}
	out.merge({"records":point_count,"failure":failure,"closed":closed,"native_only":true,"parameters":parameters.duplicate(true),"native":native,"complete_wind_manager":false,"scope":"Native ambient/noise and point-source sampling/lifetime with cached cell rotations. Original startup seed/global frame ordering, grass and complete mixed-client parity remain separate."})
	return out
func close() -> void:
	if closed: return
	closed=true; set_process(false)
	if native_owner!=null: native_owner.call("dispatch",9,{})
	native_owner=null; token=0; point_count=0; grass_batch_available=false
func _exit_tree() -> void: close()
