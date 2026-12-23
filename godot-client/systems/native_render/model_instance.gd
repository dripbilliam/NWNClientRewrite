extends Node3D
const Assets = preload("res://systems/native_data/asset_service.gd")
const ModelReference=preload("res://systems/native_render/model_reference.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const MeshProvenance=preload("res://systems/native_render/visibility/mesh_provenance.gd")
static var _completion_diagnostics:=OS.get_cmdline_user_args().has("--publication-completion-diagnose")
# Static placements retain authored Part transforms and CPU triangles for gameplay.
var failure := ""
var parts: Array = []
var meshes: Array = []
var pick_surfaces: Array=[]
var limitations: Array = []
var installed := false
var retired := false
var install_timings: Dictionary={}
var _installation: Dictionary={}
func begin_install(bundle: Dictionary,pool) -> bool:
	if OS.get_thread_caller_id()!=OS.get_main_thread_id():failure="Native model publication requires main thread";return false
	if installed or retired or not _installation.is_empty():failure="Native model owner already used";return false
	if not str(bundle.get("error", "")).is_empty(): failure = str(bundle.error); return false
	if not Assets.tile_reference_geometry(bundle):
		failure = "Expected gameplay-only Alloy static geometry"
		return false
	set_meta(&"alloy_static_geometry", true)
	var model: Dictionary=bundle.value
	set_meta("native_model_name",str(bundle.get("resource_name",model.name)))
	_installation={"bundle":bundle,"pool":pool,"model":model,"index":0,"basis":Quaternion(Vector3.RIGHT,-PI/2)}
	return true
func install_step(maximum_units: int=8,budget_us: int=1500) -> Dictionary:
	if OS.get_thread_caller_id()!=OS.get_main_thread_id():return {"status":"failed","reason":"Native model publication requires main thread","units":0}
	if installed:return {"status":"ready","units":0}
	if retired or _installation.is_empty():return {"status":"failed","reason":failure if not failure.is_empty() else "No active model installation","units":0}
	var began:=Time.get_ticks_usec();var units:=0
	while units<maxi(1,maximum_units):
		if units>0 and budget_us>0 and Time.get_ticks_usec()-began>=budget_us:break
		var state: Dictionary=_installation;var model: Dictionary=state.model;var index:=int(state.index)
		if index>=model.nodes.size():
			installed=true;_installation.clear();return {"status":"ready","units":units}
		state.index=index+1;units+=1
		if not _install_part(state.bundle,state.pool,model,index,state.basis):
			_installation.clear();return {"status":"failed","reason":failure,"units":units}
	return {"status":"pending","units":units}
func cancel_install() -> void:
	_installation.clear();_clear_parts()
func install(bundle: Dictionary,pool) -> bool:
	if not begin_install(bundle,pool):return false
	while not installed:
		var result:=install_step(65536,0)
		if result.status=="failed":return false
	return true
func _install_part(bundle: Dictionary,pool,model: Dictionary,index: int,basis: Quaternion) -> bool:
	var phase_began:=Time.get_ticks_usec() if _completion_diagnostics else Timing.begin()
	var row: Dictionary = model.nodes[index]
	var part := Node3D.new()
	part.name = "part_"+str(index); part.set_meta("native_part_name",row.name); part.set_meta("native_part_index",index)
	if not row.mesh.is_empty():
		part.set_meta("native_mesh_source", MeshProvenance.capture(bundle,row,index))
	part.set_meta("native_part_parent",int(row.parent)); part.set_meta("native_part_area",row.mesh.get("native_area") if (int(row.flags)&0x21)==0x21 or int(row.flags)==0 and not row.mesh.is_empty() else 0.0)
	var parent := int(row.parent)
	if parent >= index or parent < -1: part.free(); failure = "Invalid physical native model parent"; _clear_parts(); return false
	if parent == -1: add_child(part)
	else: parts[parent].add_child(part)
	parts.append(part)
	part.position = Vector3(row.position[0],row.position[2],-row.position[1])
	var q := Quaternion(row.orientation[0],row.orientation[1],row.orientation[2],row.orientation[3])
	if q.length_squared() < 1e-16: q = Quaternion.IDENTITY
	part.quaternion = basis * q.normalized() * basis.inverse(); part.scale = Vector3.ONE * float(row.scale)
	for feature in row.features:
		if not limitations.has(feature): limitations.append(feature)
	if row.has("reference"):
		var reference:=ModelReference.new(); reference.name="native_reference"; reference.original_header=row.reference; reference.origin_resource=str(bundle.get("resource_name",model.name)); part.add_child(reference)
	var data: Dictionary = row.mesh
	if phase_began>0: install_timings.parts_ms=float(install_timings.get("parts_ms",0.0))+(Time.get_ticks_usec()-phase_began)/1000.0; phase_began=Time.get_ticks_usec()
	if data.is_empty() or (data.indices.is_empty() and data.get("collision_indices", []).is_empty()): return true
	# Alloy owns the draw. Camera and support traces use the existing CPU
	# pick surfaces for both visible faces and authored hidden collision.
	var hit=pool.hidden_geometry(str(bundle.sha256),index,data)
	if phase_began>0: install_timings.hidden_ms=float(install_timings.get("hidden_ms",0.0))+(Time.get_ticks_usec()-phase_began)/1000.0
	if hit==null: failure=pool.failure; _clear_parts(); return false
	# Retain hit data on the existing physical part: scenery does not
	# need a new scene node just to support a possible later flag change.
	part.set_meta("native_pick_geometry",hit); pick_surfaces.append(part)
	return true

func _clear_parts() -> void:
	_installation.clear()
	for part in parts:
		if is_instance_valid(part) and part.get_parent() == self: part.free()
	parts.clear(); meshes.clear(); pick_surfaces.clear()
func retire() -> void:
	if retired: return
	retired = true; _clear_parts(); queue_free()
