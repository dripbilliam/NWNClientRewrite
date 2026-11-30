extends SceneTree

const DepthOwner = preload("res://systems/native_render/cx_directional_depth.gd")
const ActorShadowMesh = preload("res://systems/native_render/actor_shadow_mesh.gd")
const DOWN := Vector3(0.0, -1.0, 0.0)

class Terrain extends Node3D:
	signal progress(state: Dictionary)

class References extends Node:
	signal published(reference: Node, model: Node)

class CameraObserver extends Camera3D:
	var transform_notices := 0

	func _notification(what: int) -> void:
		if what == NOTIFICATION_TRANSFORM_CHANGED: transform_notices += 1

class World extends Node3D:
	signal instance_ready(id: int, source: Dictionary, instance: Node3D)
	signal instance_removed(id: int)
	signal instance_state_changed(id: int, source: Dictionary)
	var area_id := 19
	var terrain: Node
	var references: Node
	var base_draw_merge: Node
	var instances: Dictionary = {}
	var desired: Dictionary = {}

var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func expect(condition: bool, label: String) -> void:
	checks += 1
	if not condition: failures.append(label)

func add_mesh(parent: Node3D) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	parent.add_child(mesh)
	return mesh

func scheduled(views: Array[SubViewport]) -> Array:
	var modes := []
	for view in views: modes.append(view.render_target_update_mode)
	return modes

func clear_schedule(views: Array[SubViewport]) -> void:
	for view in views: view.render_target_update_mode = SubViewport.UPDATE_DISABLED

func proxy_skeleton(row: Variant) -> RID:
	var value: Variant = row.get("skeleton")
	return value if value is RID else RID()

func run() -> void:
	var reference_run := OS.get_cmdline_user_args().has("--reference-camera-write")
	var world := World.new()
	root.add_child(world)
	world.terrain = Terrain.new()
	world.references = References.new()
	world.add_child(world.terrain)
	world.add_child(world.references)
	add_mesh(world.terrain)
	var actor := Node3D.new()
	world.add_child(actor)
	world.instances[1] = actor
	world.desired[1] = {"object": {"objectType": 5, "areaId": world.area_id}}
	var branch := Node3D.new()
	branch.position.x = 8.0
	actor.add_child(branch)
	var rigid := add_mesh(actor)
	var rigid_id := rigid.get_instance_id()
	var repeated := MultiMeshInstance3D.new()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = BoxMesh.new()
	multimesh.instance_count = 1
	repeated.multimesh = multimesh
	actor.add_child(repeated)
	var rejected := add_mesh(actor)
	rejected.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var rig := Skeleton3D.new()
	rig.name = "Rig"
	rig.add_bone("Root")
	actor.add_child(rig)
	var skinned := add_mesh(actor)
	skinned.skeleton = NodePath("../Rig")
	var depth := DepthOwner.new()
	world.add_child(depth)
	depth.configure(world, PackedFloat32Array([24.0, 96.0]), PackedFloat32Array([1.2, 4.8]), true)
	# Flush initialization and priming signals before checking stable frames.
	await process_frame
	depth.update(Vector3.ZERO, DOWN)
	var both := [SubViewport.UPDATE_ONCE, SubViewport.UPDATE_ONCE]
	var neither := [SubViewport.UPDATE_DISABLED, SubViewport.UPDATE_DISABLED]
	expect(scheduled(depth.viewports) == both and scheduled(depth.moving_views) == both, "First eligible captures schedule both fits and layers")
	expect(depth.renderables.size() == 1 and depth.moving_meshes.size() == 4, "Static and moving membership")
	expect(depth.moving_meshes[rigid_id].rid.is_valid() and depth.moving_meshes[repeated.get_instance_id()].rid.is_valid(), "Rigid and MultiMesh proxies admitted")
	expect(not depth.moving_meshes[rejected.get_instance_id()].rid.is_valid(), "Cast-off caster rejected")
	var skin_rid := skinned.get_skin_reference().get_skeleton()
	expect(proxy_skeleton(depth.moving_meshes[skinned.get_instance_id()]) == skin_rid, "Skin RID mirrored")
	expect(rig.skeleton_updated.is_connected(depth._moving_pose_updated), "Skin pose watcher admitted")
	var initial_watcher: WeakRef = depth.watched_skeletons[rig.get_instance_id()]
	clear_schedule(depth.viewports)
	clear_schedule(depth.moving_views)
	depth.update(Vector3.ZERO, DOWN)
	expect(scheduled(depth.viewports) == neither and scheduled(depth.moving_views) == neither, "Settled poses leave both captures untouched")
	var retained_watcher := is_same(depth.watched_skeletons[rig.get_instance_id()], initial_watcher)
	expect(retained_watcher != reference_run, "Unchanged rig retains its existing watcher reference")

	depth.update(Vector3(4.0, 0.0, 0.0), DOWN)
	expect(scheduled(depth.viewports) == [SubViewport.UPDATE_ONCE, SubViewport.UPDATE_DISABLED], "Near-only movement updates only its static map")
	clear_schedule(depth.viewports)
	depth.update(Vector3(5.0, 0.0, 0.0), DOWN)
	expect(scheduled(depth.viewports) == [SubViewport.UPDATE_DISABLED, SubViewport.UPDATE_ONCE], "Far-only refit with unchanged casters retains near static depth")
	clear_schedule(depth.viewports)
	depth._caster_visibility()
	depth.update(Vector3(5.0, 0.0, 0.0), DOWN)
	expect(scheduled(depth.viewports) == both, "Explicit content invalidation refreshes both static maps")
	depth.update(Vector3.ZERO, DOWN)

	var original_rid: RID = depth.moving_meshes[rigid_id].rid
	rigid.reparent(branch, false)
	actor.position.y = 2.0
	expect(depth._sync_moving_meshes(), "Reparent and root motion observed before drawing")
	expect(depth.moving_meshes[rigid_id].transform == rigid.global_transform, "Live world transform mirrored")
	expect(depth.moving_meshes[rigid_id].rid == original_rid, "Transform does not rebuild geometry")
	branch.hide()
	expect(depth._sync_moving_meshes() and not depth.moving_meshes[rigid_id].visible, "Parent visibility hides proxy")
	rigid.material_override = StandardMaterial3D.new()
	expect(depth._sync_moving_meshes() and depth.moving_meshes[rigid_id].material == rigid.material_override, "Hidden proxy still tracks override")
	branch.show()
	expect(depth._sync_moving_meshes() and depth.moving_meshes[rigid_id].visible, "Parent visibility reveals proxy")
	rigid.mesh = SphereMesh.new()
	expect(depth._sync_moving_meshes() and depth.moving_meshes[rigid_id].rid != original_rid and depth.moving_meshes[rigid_id].geometry == rigid.mesh, "Geometry replacement rebinds proxy")
	rigid.layers = 0
	expect(depth._sync_moving_meshes() and not depth.moving_meshes[rigid_id].rid.is_valid(), "Layer removal retires proxy")
	rigid.layers = 4
	expect(depth._sync_moving_meshes() and depth.moving_meshes[rigid_id].rid.is_valid(), "Layer restoration readmits proxy")
	rejected.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	expect(depth._sync_moving_meshes() and depth.moving_meshes[rejected.get_instance_id()].rid.is_valid(), "Cast mode readmits proxy")
	repeated.multimesh = null
	expect(depth._sync_moving_meshes() and not depth.moving_meshes[repeated.get_instance_id()].rid.is_valid(), "Missing MultiMesh withdraws proxy")
	repeated.multimesh = multimesh
	expect(depth._sync_moving_meshes() and depth.moving_meshes[repeated.get_instance_id()].rid.is_valid(), "MultiMesh restored")
	rig.skeleton_updated.emit()
	expect(depth._sync_moving_meshes(), "Pose notification dirties a stationary proxy")
	skinned.hide()
	expect(depth._sync_moving_meshes() and not rig.skeleton_updated.is_connected(depth._moving_pose_updated), "Hidden skin disconnects watcher")
	skinned.show()
	expect(depth._sync_moving_meshes() and rig.skeleton_updated.is_connected(depth._moving_pose_updated), "Shown skin reconnects watcher")
	skinned.skeleton = NodePath("")
	expect(depth._sync_moving_meshes() == skin_rid.is_valid() and not proxy_skeleton(depth.moving_meshes[skinned.get_instance_id()]).is_valid(), "Detached skin clears proxy skeleton")
	expect(not rig.skeleton_updated.is_connected(depth._moving_pose_updated), "Unused skin watcher disconnected")
	var late := add_mesh(branch)
	world.references.published.emit(late, late)
	depth.update(Vector3.ZERO, DOWN)
	expect(depth.moving_meshes.has(late.get_instance_id()), "Late reference scans its moving root")

	if not (Engine.get_process_frames() & 1): await process_frame
	clear_schedule(depth.moving_views)
	var near_camera := depth.moving_cameras[0]
	near_camera.set_script(CameraObserver)
	near_camera.force_update_transform()
	near_camera.set("transform_notices", 0)
	var near_fit := near_camera.global_transform
	actor.position.x += 2.0
	depth.update(Vector3.ZERO, DOWN)
	expect(scheduled(depth.moving_views) == [SubViewport.UPDATE_ONCE, SubViewport.UPDATE_DISABLED], "Odd dirty frame keeps the established far-fit hold")
	near_camera.force_update_transform()
	var redundant_camera_writes := int(near_camera.get("transform_notices"))
	expect(near_camera.global_transform == near_fit, "Caster motion keeps the near-fit projection identical")
	expect(redundant_camera_writes == (1 if reference_run else 0), "Unchanged fit skips the repeated camera transform notification")
	await process_frame
	clear_schedule(depth.moving_views)
	depth.update(Vector3.ZERO, DOWN)
	expect(scheduled(depth.moving_views) == [SubViewport.UPDATE_DISABLED, SubViewport.UPDATE_ONCE], "Next even frame publishes the pending far fit")
	clear_schedule(depth.moving_views)
	depth.update(Vector3(20.0, 0.0, 0.0), DOWN)
	expect(scheduled(depth.moving_views) == both, "Changed fit forces both moving captures")

	rigid.free()
	expect(depth._sync_moving_meshes() and not depth.moving_meshes[rigid_id].rid.is_valid(), "Direct scene deletion safely retires the proxy")
	if not reference_run:
		var second_skin := add_mesh(actor)
		skinned.skeleton = NodePath("../Rig")
		second_skin.skeleton = NodePath("../Rig")
		world.references.published.emit(second_skin, second_skin)
		depth._sync_moving_roots()
		depth._sync_moving_meshes()
		expect(rig.skeleton_updated.is_connected(depth._moving_pose_updated) and depth.watched_skeletons.size() == 1, "Two new meshes share one skeleton watcher")
		skinned.hide()
		depth._sync_moving_meshes()
		expect(rig.skeleton_updated.is_connected(depth._moving_pose_updated), "One visible skin keeps the shared watcher")
		second_skin.hide()
		depth._sync_moving_meshes()
		expect(not rig.skeleton_updated.is_connected(depth._moving_pose_updated), "Final hidden skin releases the shared watcher")
	if not reference_run:
		var observed := ActorShadowMesh.new()
		observed.mesh = BoxMesh.new()
		actor.add_child(observed)
		var observed_id := observed.get_instance_id()
		world.references.published.emit(observed, observed)
		depth._sync_moving_roots()
		observed.force_update_transform()
		depth._sync_moving_meshes()
		expect(not depth.moving_polled.has(observed_id) and depth.moving_changed.is_empty(),
			"An enrolled rigid actor mesh leaves the polling set once initialized")
		var observed_rid: RID = depth.moving_meshes[observed_id].rid
		actor.position.z += 4.0
		observed.force_update_transform()
		expect(depth.moving_changed.has(observed_id) and not depth.moving_changed[observed_id],
			"A parent transform queues only the actor mesh transform input")
		depth._sync_moving_meshes()
		expect(depth.moving_meshes[observed_id].transform == observed.global_transform
			and depth.moving_meshes[observed_id].rid == observed_rid, "Transform-only update reuses the proxy")
		actor.hide()
		depth._sync_moving_meshes()
		expect(not depth.moving_observed_visible.has(observed_id), "Inherited visibility withdraws the actor caster")
		actor.show()
		observed.material_override = StandardMaterial3D.new()
		ActorShadowMesh.invalidate(observed)
		depth._sync_moving_meshes()
		expect(depth.moving_observed_visible.has(observed_id) and depth.moving_meshes[observed_id].material == observed.material_override,
			"Visibility and explicit material changes reach the next capture")
		observed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ActorShadowMesh.invalidate(observed)
		depth._sync_moving_meshes()
		expect(not depth.moving_meshes[observed_id].rid.is_valid(), "Explicit shadow disable retires the proxy")
		observed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		observed.mesh = SphereMesh.new()
		ActorShadowMesh.invalidate(observed)
		depth._sync_moving_meshes()
		expect(depth.moving_meshes[observed_id].rid.is_valid() and depth.moving_meshes[observed_id].geometry == observed.mesh,
			"Re-enabled caster publishes its new mesh")
		observed.skeleton = NodePath("../Rig")
		ActorShadowMesh.invalidate(observed)
		depth._sync_moving_meshes()
		expect(depth.moving_polled.has(observed_id) and rig.skeleton_updated.is_connected(depth._moving_pose_updated),
			"Actor mesh which acquires a skin joins pose reconciliation")
	world.instance_removed.emit(1)
	depth.update(Vector3.ZERO, DOWN)
	expect(depth.moving_meshes.is_empty() and depth.moving_fits().is_empty(), "Owner removal clears all moving proxies and fits")
	world.free()
	print("CX_MOVING_SHADOW_PROXY " + JSON.stringify({"passed":failures.is_empty(), "checks":checks, "failures":failures, "unchanged_camera_notifications":redundant_camera_writes, "retained_skeleton_watcher":retained_watcher}))
	quit(0 if failures.is_empty() else 1)
