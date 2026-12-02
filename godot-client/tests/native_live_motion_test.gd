extends SceneTree
const World=preload("res://systems/native_render/live_world.gd")
class ActorProbe extends Node3D:
	var rigs
	var entity_id := 1
	func setup(id: int = 1) -> void:
		entity_id = id
		rigs=preload("res://systems/model_rigs.gd").new(); add_child(rigs)
		var defaults:=[{"position":[0,0,0],"quaternion":[0,0,0,1],"scale":[1,1,1]}]
		var idle:={"name":"pause1","length":1.0,"transition":0.0,"events":[],"tracks":[]}
		var run:={"name":"run","length":1.0,"transition":0.0,"events":[],"tracks":[{"part":0,"property":"position","keys":[{"time":0.0,"value":[0,0,0]},{"time":1.0,"value":[0,1,0]}]}]}
		var source:={"id":id,"context":{"fieldDE":1,"fieldDD":1,"fieldDF":2,"fieldE0":0},"bodyType":1,"nodes":[{"name":"root","parent":-1,"position":[0,0,0],"quaternion":[0,0,0,1],"scale":[1,1,1]}],"models":[{"asset":0,"parts":[0],"follow":true,"clip":"pause1","loop":true}],"clipMap":{"0":"pause1","4":"run"}}
		var rig_instances: Dictionary = {}
		rig_instances[id] = self
		rigs.configure({"meshes_by_name":{}},rig_instances,{"rigs":{"version":1,"assets":[{"name":"authored","defaults":defaults,"clips":[idle,run]}],"entities":[source]},"meshes":[]})
		set_meta("native_combat_actor",{"id":id,"lifetime":0,"objectType":5})
	func set_animation(code: int,speed: float) -> void: rigs.set_animation(entity_id,code,speed)
	func sync_creature_visual_scale(_transform: Variant, _timer: Variant = null) -> void: pass
	func retire() -> void: queue_free()
var checks:=0
var failures: Array=[]
func _initialize() -> void: call_deferred("run")
func check(value: bool,label: String) -> void:
	checks+=1
	if not value: failures.append(label)
class PathCollisionProbe extends RefCounted:
	var queries := 0
	var probes := 0
	var block_until := 0
	var tested: Array[Vector3] = []
	var synced_ids := PackedInt64Array()
	func ready() -> bool: return true
	func query(_id: int, _radius: float) -> Callable:
		queries += 1
		return clear
	func clear(_start: Vector3, endpoint: Vector3) -> bool:
		probes += 1
		tested.append(endpoint)
		return probes > block_until
	func sync_motion_id(id: int) -> void:
		synced_ids.append(id)
	func close() -> void: pass

func verify_receive_path_admission() -> void:
	var owner := World.new()
	root.add_child(owner)
	owner.set_process(false)
	var collision := PathCollisionProbe.new()
	owner.drive_collision = collision
	owner.controlled_id = 1
	var initial := {"position": [10.0, 20.0, -20.0], "animation": 1}
	var state: Dictionary = owner.motion.ensure(1, initial)
	state.path = [Vector3(10, 20, -20), Vector3(0.001, 20, 23)]
	state.cursor = 1
	state.newPath = 0
	state.active = true
	state.acceleration = 0.375
	state.script = 1
	state.driveSequence = 17
	var retained: Array = state.path
	var packet := {"id": 1, "revision": 1, "initial": initial, "changes": {
		"animation": 4, "actionFlag": 17, "path": [[4.0, 20.0], [3.0, 20.0], [0.0, 20.0]],
		"field8EC": 0.75, "walkRate": 1250.0}}
	owner.observe_movement([packet])
	check(is_same(state.path, retained) and state.cursor == 1 and state.newPath == 0 and state.acceleration == 0.375,
		"Matched endpoint preserves path, cursor and gait acceleration at inclusive float32 XY boundary")
	check(state.animation == 4 and state.factor == 0.75 and state.walkRate == 1250.0 and collision.queries == 0,
		"Retained path applies independent rates and never constructs collision query")
	state.render = Vector3(0.001, 20, 15)
	packet.revision = 2
	packet.changes.actionFlag = 16
	packet.changes.field8EC = 0.625
	packet.changes.runRate = 2000.0
	packet.changes.orientation = [0.0, 1.0, 0.0]
	packet.changes.facingTarget = 19
	owner.observe_movement([packet])
	check(state.receivedDriveSequence == 16 and state.driveSequence == 17
		and state.targetOrientation == Vector3(0, 1, 0) and state.facingTarget == 19
		and state.orientation == Vector3(1, 0, 0),
		"Stale positive reply records the received sequence and look inputs without overwriting local sequence or displayed bearing")
	check(state.animation == 1 and is_same(state.path, retained) and state.active and state.script == 1,
		"Displayed endpoint restores saved rest with stale sequence and different Z without retiring the path")
	check(state.position == Vector3(10, 20, -20) and state.render == Vector3(0.001, 20, 15)
		and state.factor == 0.625 and state.runRate == 2000.0 and collision.queries == 0,
		"Rest preserves both positions and publishes stale packet rate metadata with no collision")
	packet.revision = 3
	packet.changes.path = [[3.0, 20.0], [0.02, 20.0]]
	owner.observe_movement([packet])
	check(is_same(state.path, retained) and collision.queries == 0,
		"Stale changed endpoint rejects before collision query construction")
	state.script = 0
	packet.revision = 4
	packet.changes.field8F4 = 1
	owner.observe_movement([packet])
	check(state.script == 1 and is_same(state.path, retained) and collision.queries == 0,
		"Incoming script latch participates in changed-endpoint stale admission")
	packet.revision = 5
	packet.changes.actionFlag = 17
	owner.observe_movement([packet])
	check(not is_same(state.path, retained) and state.cursor == 0 and state.path.back() == Vector3(0.02, 20, 0)
		and collision.queries == 1 and collision.probes == 1,
		"Admitted changed endpoint runs normal collision repair and installs its new route")
	packet.revision = 6
	state.path = [Vector3(0.0008, 0.0008, 0)]
	packet.changes.path = [[0.0, 0.0]]
	owner.observe_movement([packet])
	check(state.path.back() == Vector3.ZERO and collision.queries == 2,
		"Diagonal endpoint separation over the Euclidean threshold enters repair")
	var remote: Dictionary = owner.motion.ensure(2, initial)
	var remote_path := [Vector3(10, 20, -20), Vector3(0, 20, 3)]
	remote.path = remote_path
	remote.cursor = 1
	packet.id = 2
	packet.revision = 1
	packet.changes.path = [[4.0, 20.0], [0.0, 20.0]]
	owner.observe_movement([packet])
	check(is_same(remote.path, remote_path) and remote.cursor == 1 and collision.queries == 2,
		"Remote endpoint keeps retained route without controlled query")
	owner.observe_movement([{"id": 2, "revision": 2, "initial": initial, "changes": {"orientation": [1.0, 0.0, 0.0]}}])
	check(remote.receivedDriveSequence == 17, "Orientation without a movement byte retains the received sequence")
	owner.observe_movement([{"id": 2, "revision": 3, "initial": initial, "changes": {"actionFlag": 0, "animation": 1, "path": []}}])
	check(remote.receivedDriveSequence == 0, "Explicit movement sequence zero overwrites the received sequence")

	var displayed := Vector3(7, 8, 9)
	var simulation := Vector3(10, 11, 12)
	state.render = displayed
	state.position = simulation
	packet.id = 1
	packet.revision = 7
	packet.initial = {"position": [20.0, 21.0, 22.0]}
	packet.changes = {"animation": 4, "actionFlag": 17, "path": [[3.0, 2.0], [4.0, 2.0]]}
	collision.block_until = collision.probes + 1
	var prior_syncs := collision.synced_ids.size()
	owner.observe_movement([packet])
	check(collision.tested.back() == displayed and state.path.front() == displayed,
		"Positionless repair reconnects from displayed pose instead of cached or simulated position")
	check(state.render == displayed and state.position == simulation and collision.synced_ids.size() == prior_syncs,
		"Display-origin prefix leaves displayed position, simulation and collision publication unchanged")
	packet.revision = 8
	packet.changes.path = [[5.0, 4.0], [6.0, 4.0]]
	packet.changes.position = [30.0, 31.0, 32.0]
	collision.block_until = collision.probes + 5
	owner.observe_movement([packet])
	check(state.render == Vector3(30, 31, 32) and state.position == state.render
		and collision.synced_ids.size() == prior_syncs + 1 and collision.synced_ids[-1] == 1,
		"An explicit received position still resets both poses and publishes the changed collision XY")
	owner.close()
	owner.free()

func verify_raw_motion_mirror() -> void:
	var owner := World.new()
	root.add_child(owner)
	owner.set_process(false)
	owner.area_id = 42
	owner.generation = 7
	var original := {"id": 15, "areaId": 42, "objectType": 5, "nativeLifetime": 50,
		"clientKnownLifetime": 20, "appearance": {"appearance": 0},
		"replicated": {"position": [0, 0, 3], "orientation": [1, 0, 0], "animation": 0,
			"facingTarget": 10, "hitPoints": {"current": 80}}}
	owner.receive([original], 15)
	var prior: Dictionary = owner.desired[15].object
	var prior_copy := prior.duplicate(true)
	var packet := {"id": 15, "revision": 1, "rawMotionMirror": true, "clientKnownLifetime": 20,
		"initial": {"position": [2, 0, 3], "walkRate": 1600},
		"changes": {"position": [1, 0, 3], "walkRate": 1500, "facingTarget": 45,
			"orientation": [0, 1, 0], "hitPoints": {"current": 1}}}
	var mirrored := owner.observe_movement([packet])
	check(mirrored.size() == 1 and owner.take_raw_motion_receipts() == [[15, 20, 1]],
		"Known actor in the current area acknowledges its exact motion revision and lifetime")
	var latest: Dictionary = owner.desired[15].object
	check(prior == prior_copy and not is_same(prior, latest) and not is_same(prior.replicated, latest.replicated),
		"Mirroring leaves the original borrowed canonical row immutable")
	check(latest.replicated.position == [2, 0, 3] and latest.replicated.walkRate == 1600
		and latest.replicated.orientation == [0, 1, 0] and latest.replicated.facingTarget == 45
		and latest.replicated.hitPoints.current == 80,
		"Canonical initial values take precedence, and only motion fields are mirrored")
	check(owner.observe_movement([packet]).is_empty() and owner.take_raw_motion_receipts().is_empty(),
		"A repeated older revision issues no second motion receipt")

	var actor := ActorProbe.new()
	owner.add_child(actor)
	actor.setup(15)
	owner.instances[15] = actor
	owner.installed[15] = owner.signature(latest)
	owner.apply_pose(15)
	var evaluations := int(owner.stats.pose_evaluations)
	var mixed := latest.duplicate(true)
	mixed.rawMotionRevision = 1
	mixed.appearance.name = "Changed appearance name"
	mixed.replicated.hitPoints = {"current": 65}
	owner.motion.objects[15].facingTarget = 71
	owner.receive_delta([mixed], [], 15)
	check(owner.desired[15].object.replicated.hitPoints.current == 65
		and owner.desired[15].object.appearance.name == "Changed appearance name"
		and owner.motion.objects[15].facingTarget == 71,
		"Matching mixed raw row preserves non-motion fields and avoids reapplying facing")
	check(owner.stats.pose_evaluations == evaluations, "A matching mixed row skips an already-published transform")
	owner.motion.objects[15].render = Vector3(4, 0, 3)
	owner.motion.note_display_pose_changed(15)
	owner.receive_delta([mixed], [], 15)
	check(actor.position == Vector3(4, 3, 0) and owner.stats.pose_evaluations == evaluations + 1,
		"A pending displayed change publishes before mixed-row consumers")
	owner.apply_poses(false, true)
	check(owner.stats.pose_evaluations == evaluations + 1, "The next frame does not evaluate the same mixed-row pose again")

	var wrong_lifetime := packet.duplicate(true)
	wrong_lifetime.revision = 2
	wrong_lifetime.clientKnownLifetime = 19
	check(owner.observe_movement([wrong_lifetime]).is_empty() and owner.take_raw_motion_receipts().is_empty(),
		"Live actor cannot acknowledge a different disclosure lifetime")
	owner.area_id = 43
	packet.revision = 3
	check(owner.observe_movement([packet]).is_empty() and owner.take_raw_motion_receipts().is_empty(),
		"Mirroring refuses an actor owned by another area")
	owner.area_id = 42

	var sparse := {"id": 16, "revision": 1, "created": true, "sparseInitial": true,
		"rawMotionMirror": true, "clientKnownLifetime": 21, "initial": {"walkRate": 1700},
		"changes": {"position": [7, 8, 9], "animation": 1}}
	check(owner.observe_movement([sparse]).is_empty() and owner.take_raw_motion_receipts().is_empty(),
		"Creation without a prior canonical row never issues a motion receipt")
	var sparse_state: Dictionary = owner.motion.objects.get(16, {})
	check(sparse_state.get("render") == Vector3(7, 8, 9) and sparse_state.get("walkRate") == 1700
		and sparse_state.get("animation") == 1,
		"Creation combines complementary sparse initial and changed fields")

	packet.revision = 4
	owner.observe_movement([packet])
	owner.receive_delta([], [15], 15)
	check(owner.take_raw_motion_receipts().is_empty() and not owner.motion.objects.has(15),
		"Retirement discards pending receipt and local motion for that lifetime")
	var replacement := original.duplicate(true)
	replacement.nativeLifetime = 51
	replacement.clientKnownLifetime = 22
	replacement.rawMotionRevision = 4
	replacement.replicated.facingTarget = 56
	owner.receive_delta([replacement], [], 15)
	check(owner.motion.objects[15].facingTarget == 56,
		"A stale mixed marker does not suppress facing on the replacement lifetime")
	packet.revision = 5
	check(owner.observe_movement([packet]).is_empty() and owner.take_raw_motion_receipts().is_empty()
		and owner.desired[15].object.clientKnownLifetime == 22,
		"A late old-lifetime movement cannot attest or overwrite the replacement canonical row")
	packet.revision = 6
	packet.clientKnownLifetime = 22
	check(owner.observe_movement([packet]).size() == 1 and owner.take_raw_motion_receipts() == [[15, 22, 6]],
		"Recreated object acknowledges only its own new lifetime")
	owner.close()
	owner.free()

func run() -> void:
	var output:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	var owner:=World.new(); root.add_child(owner); owner.set_process(false); owner.area_id=42; owner.generation=7
	var source:={"id":1,"areaId":42,"objectType":5,"appearance":{"appearance":0},"replicated":{"position":[0.0,0.0,3.0],"orientation":{"vector":[1.0,0.0,0.0]},"animation":0,"walkRate":1000.0,"runRate":1000.0}}
	owner.receive([source],1)
	var actor:=ActorProbe.new(); owner.add_child(actor); actor.setup(); owner.instances[1]=actor; owner.installed[1]=owner.signature(source); owner.sync_combat(1)
	owner.motion.adopt([{"id":1,"state":{"modelType":1,"walkDistance":0.5,"runDistance":1.0}}])
	var changes:={"animation":4,"path":[[0.0,0.0],[2.0,0.0]],"field8F4":1,"field8EC":1.0}
	var packet:={"id":1,"revision":1,"created":false,"changes":changes,"initial":source.replicated}
	owner.observe_movement([packet]); check(owner.motion.objects[1].active,"Raw protocol path activates native simulation")
	var previous:=0.0; var maximum_step:=0.0
	for frame in 60:
		owner._process(1.0/60.0)
		var current:=actor.position.x; var step:=current-previous; maximum_step=maxf(maximum_step,step)
		check(step>0 and step<0.025,"Native per-frame progression %d"%frame)
		check(is_equal_approx(actor.position.y,3.0),"Retain original authoritative height %d"%frame)
		if frame%6==0:
			var before: Vector3=actor.position
			owner.receive([source.duplicate(true)],1)
			check(actor.position.is_equal_approx(before),"Repeated registry snapshots do not rewind motion %d"%frame)
		previous=current
	check(absf(actor.position.x-1.0)<0.002,"One second uses original script rate")
	check(actor.rigs.entities[1].animation==4 and absf(actor.rigs.entities[1].models[0].speed-1.0)<0.0001,"Native gait selects original animation and stride speed through actual combat and rig owners")
	owner.observe_movement([packet]); check(owner.stats.stale_movement_records==1,"Duplicate revision is discarded")
	check(absf(owner.motion.objects[1].position.x-1.0)<0.002,"Duplicate path does not restart simulation")
	for frame in 65: owner._process(1.0/60.0)
	check(absf(actor.position.x-2.0)<0.011 and not owner.motion.objects[1].active,"Original path reaches its endpoint and retires its active gait")
	check(actor.rigs.entities[1].animation==0,"Completed gait returns to its original resting animation")
	var resting: Dictionary = owner.motion.objects[1]
	var finished_path: Array = resting.path
	resting.render = Vector3(2, 0, 3)
	resting.active = true
	resting.gait = {"rate": 1000.0, "factor": 0.5, "script": 1}
	packet.revision = 2
	owner.observe_movement([packet])
	owner.apply_pose(1)
	check(resting.animation == 0 and is_same(resting.path, finished_path)
		and actor.rigs.entities[1].models[0].speed == 1.0,
		"Resting at the retained endpoint keeps the route without applying its gait rate to the idle clip")
	var before_lifetime:=int(owner.motion.objects[1].lifetime)
	owner.receive([],1)
	check(not owner.motion.objects.has(1) and not owner.motion_revisions.has(1) and owner.instances.is_empty(),"Removal retires pose, revision and instance ownership")
	owner.receive([source],1)
	check(int(owner.motion.objects[1].lifetime)>before_lifetime,"Reused object ID receives a new native motion lifetime")
	owner.observe_movement([{"id":1,"revision":2,"created":true,"changes":{"position":[5.0,0.0,3.0],"animation":0},"initial":{"position":[5.0,0.0,3.0],"animation":0}}])
	check(owner.motion.pose(1).position.is_equal_approx(Vector3(5,3,0)),"Created movement resets old object pose")
	owner.close(); owner.observe_movement([packet])
	check(owner.motion.objects.is_empty() and owner.motion_revisions.is_empty(),"Closed generation ignores late movement")
	owner.free()
	verify_receive_path_admission()
	verify_raw_motion_mirror()
	await process_frame; await process_frame
	var file:=FileAccess.open(output,FileAccess.WRITE)
	file.store_string(JSON.stringify({"success":failures.is_empty(),"passed":failures.is_empty(),"checks":checks,"failures":failures,"maximum_step":maximum_step,"native_only":true,"live_server_verified":false,"scope":"Headless raw protocol/native live-world movement integration through initialized combat and actual private rig playback; original movement math has a separate retained-binary oracle. No walkmesh, live-server, GPU, WASD or smooth gameplay acceptance."},"\t")); file.close()
	print(JSON.stringify({"checks":checks,"failures":failures,"report":output})); quit(0 if failures.is_empty() else 1)
