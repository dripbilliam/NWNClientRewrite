extends SceneTree

const Rigs=preload("res://systems/model_rigs.gd")
var failures: Array[String]=[]
var checks:=0

func _initialize() -> void: call_deferred("run")

func check(ok: bool,description: String) -> void:
	checks+=1
	if not ok: failures.append(description)

func clip(name: String,height: float,yaw: float,transition: float) -> Dictionary:
	var q:=Quaternion(Vector3.UP,yaw)
	return {"name":name,"length":2.0,"transition":transition,"events":[],"tracks":[
		{"part":1,"property":"position","sourceInterpolation":"linear","keys":[{"time":0.0,"value":[0,height,0]}]},
		{"part":1,"property":"quaternion","sourceInterpolation":"linear","keys":[{"time":0.0,"value":[q.x,q.y,q.z,q.w]}]}]}

func setup(native: bool) -> Dictionary:
	var host:=Node3D.new()
	root.add_child(host)
	var rigs:=Rigs.new()
	host.add_child(rigs)
	rigs.use_native_skin_publisher=native
	var base:=Node3D.new()
	base.name="base"
	host.add_child(base)
	var hip:=Node3D.new()
	hip.name="hip"
	base.add_child(hip)
	var nodes: Array[Node3D]=[base,hip]
	var defaults: Array=[]
	for node in nodes: defaults.append({"position":[0,0,0],"quaternion":[0,0,0,1],"scale":[1,1,1]})
	var source:={"parts":[0,1],"defaults":defaults,"follow":true,"clip":"pause","loop":true,"speed":1.0,"time":0.0}
	var asset:={"defaults":defaults,"unsupported":[],"clips":[clip("pause",2.0,0.0,0.25),clip("sit",1.0,0.8,0.25),clip("snap",0.5,0.4,0.0)]}
	var model: Dictionary=rigs._model(host,nodes,source,asset)
	var mesh:=MeshInstance3D.new()
	base.add_child(mesh)
	var arrays: Array=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.UP])
	arrays[Mesh.ARRAY_NORMAL]=PackedVector3Array([Vector3.BACK,Vector3.BACK,Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV]=PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2.UP])
	var geometry:=ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	mesh.mesh=geometry
	var slots: Array=[]
	slots.resize(64)
	slots.fill(-1)
	slots[0]=1
	var skin: Dictionary=rigs._skin(mesh,{"part":0,"slots":slots,"inverseQuaternions":[[1,0,0,0],[1,0,0,0]],"inversePositions":[[0,0,0],[0,0,0]],"groups":[],"position":[0,0,0,1,0,0,0,1,0],"normal":[0,0,1,0,0,1,0,0,1],"uv":[0,0,1,0,0,1],"weights":[1,0,0,0,1,0,0,0,1,0,0,0],"bones":[0,0,0,0,0,0,0,0,0,0,0,0]},[0,1])
	rigs.entities[1]={"nodes":nodes,"parents":[-1,0],"models":[model],"animated_models":[0],"manual_poses":{},"attachments":[],"skins":[skin],"clip_map":{"0":"pause","19":"sit","999":"snap"},"side_maps":{},"loop_map":{},"side":0}
	rigs._refresh_processing()
	rigs.set_process(false)
	return {"host":host,"rigs":rigs,"hip":hip,"skin":skin,"model":model}

func sample(row: Dictionary,delta: float) -> Vector2:
	row.rigs._update(delta)
	var skeleton: Skeleton3D=row.skin.skeleton
	var y:=skeleton.get_bone_pose_position(0).y
	var yaw:=skeleton.get_bone_pose_rotation(0).get_euler().y
	check(is_equal_approx(y,row.hip.position.y) and is_equal_approx(yaw,row.hip.quaternion.get_euler().y),"Skinned mesh bone receives the current local position and rotation")
	return Vector2(y,yaw)

func transition(row: Dictionary) -> Dictionary:
	var initial:=sample(row,0.1)
	var rigs: Node=row.rigs
	rigs.set_playback(1,19,1.0,true,false)
	var enter_phase: Array[Vector2]=[]
	for index in 8:
		rigs.set_playback(1,19,1.0,true,false)
		enter_phase.append(sample(row,0.05))
	check(enter_phase.any(func(p):return p.x>1.01 and p.x<1.99 and p.y>0.01 and p.y<0.79),"Entering sitting publishes intermediate translated and rotated poses")
	check(enter_phase[-1].is_equal_approx(Vector2(1.0,0.8)),"Sitting blend reaches the authored sitting pose")
	check(is_equal_approx(float(row.model.last_time),0.4),"Repeated sitting requests do not restart phase")
	rigs.set_playback(1,0,1.0,true,false)
	var leave_phase: Array[Vector2]=[]
	for index in 8: leave_phase.append(sample(row,0.05))
	check(leave_phase.any(func(p):return p.x>1.01 and p.x<1.99 and p.y>0.01 and p.y<0.79),"Leaving sitting publishes intermediate translated and rotated poses")
	check(leave_phase[-1].is_equal_approx(initial),"Standing blend restores the authored standing pose")
	rigs.set_playback(1,999,1.0,true,false)
	var snap:=sample(row,0.0)
	check(snap.is_equal_approx(Vector2(0.5,0.4)),"A zero-duration incoming clip applies immediately")
	return {"enter":enter_phase,"leave":leave_phase,"snap":snap}

func run() -> void:
	var native:=ClassDB.class_exists("NwnRigSkinPublisher")
	var script_row:=setup(false)
	var script_poses:=transition(script_row)
	script_row.host.free()
	if native:
		var native_row:=setup(true)
		var native_poses:=transition(native_row)
		var publication: Dictionary=native_row.rigs.native_skin_snapshot(1)
		check(int(publication.get("completed",0))==18 and int(publication.get("fallbacks",0))==0,"Compiled rig publisher owns every sampled skin update")
		check(native_poses==script_poses,"Script and compiled mesh pose publication agree on every sampled transition")
		native_row.host.free()
	print(JSON.stringify({"passed":failures.is_empty(),"checks":checks,"native_publisher":native,"samples":script_poses,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
