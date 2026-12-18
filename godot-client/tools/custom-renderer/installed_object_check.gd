extends RefCounted
## Use installed models with the same actor installation, animation and
## material code as the live world. Only the replicated rows are fixtures.
const Door = preload("res://systems/native_render/door_instance.gd")
const Actor = preload("res://systems/native_render/actor_instance.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const SkinCheck = preload("res://tools/custom-renderer/skin_check.gd")

# These captures use only the reference camera's ambient color and the
# fixture sun. The production lighting packet expects linear RGB energies.
class InstalledLighting extends RefCounted:
	var world: Node3D
	var closed := false
	var _packet: PackedByteArray

	func _init(owner: Node3D, env: Environment, sun: DirectionalLight3D) -> void:
		world = owner
		var ambient := env.ambient_light_color.srgb_to_linear() * env.ambient_light_energy
		var diffuse := sun.light_color.srgb_to_linear() * sun.light_energy
		var direction := sun.global_basis.z.normalized()
		_packet = PackedFloat32Array([ambient.r, ambient.g, ambient.b, 1,
			diffuse.r, diffuse.g, diffuse.b, 0, direction.x, direction.y, direction.z, 0]).to_byte_array()

	func custom_world_lighting() -> PackedByteArray:
		return _packet

static func run(world, renderer, camera: Camera3D, catalog, pool, png: String) -> String:
	var service := Assets.new()
	world.add_child(service)
	service.maximum_workers = 1
	service.configure(catalog.fork())
	var received := {}
	service.completed.connect(func(id, value): received[id] = value)
	var saved := camera.global_transform
	var previous = world.focus_lighting
	if renderer != null:
		world.focus_lighting = InstalledLighting.new(world, camera.environment, world.sunlight)
	var reason := ""
	for name in ["t_door01", "gi_armor01"]:
		var ticket := service.request(name, 2002, "actor-model", {"relevant_tracks": true})
		var until := Time.get_ticks_msec() + 30000
		while ticket >= 0 and not received.has(ticket) and Time.get_ticks_msec() < until:
			await world.get_tree().process_frame
		var bundle: Dictionary = received.get(ticket, {})
		if not str(bundle.get("error", "no worker response")).is_empty():
			reason = "Cannot load " + name + " " + str(bundle.get("error", "request timed out"))
			break
		reason = await _exercise(world, renderer, camera, pool, bundle, name, png)
		if not reason.is_empty():
			break
	service.close()
	service.free()
	if reason.is_empty():
		reason = await _marker(world, renderer, camera, catalog, pool, png)
	world.focus_lighting = previous
	camera.global_transform = saved
	await SkinCheck._capture(camera)
	return reason

# Exercise the normal asynchronous reference request, its top-level
# model and the same controller lifetime rules as a real ground click.
static func _marker(world, renderer, camera: Camera3D, catalog, pool, png: String) -> String:
	var hub := preload("res://systems/native_render/reference_assets.gd").new()
	world.references = hub
	world.add_child(hub)
	hub.configure(catalog.fork(), pool)
	var feedback := preload("res://systems/native_render/targeting_feedback.gd").new()
	world.targeting_feedback = feedback
	world.add_child(feedback)
	feedback.source = weakref(world)
	var previous: int = world.controlled_id
	var controller := SkinCheck.FixtureActor.new()
	SkinCheck._admit(world, controller, Transform3D.IDENTITY)
	world.controlled_id = controller.object_id
	var center := Vector3(0, 250, 0)
	camera.look_at_from_position(center + Vector3(0.3, 2.2, 1.0), center)
	var empty := await SkinCheck._capture(camera)
	var rebuilds: int = renderer.actor_rebuilds if renderer != null else 0
	feedback.begin_walk([0.0, 0.0, 250.0])
	var until := Time.get_ticks_msec() + 30000
	while not hub.ready() and Time.get_ticks_msec() < until:
		await world.get_tree().process_frame
	var error := ""
	var marker := feedback.walk_marker
	if marker.is_empty() or not is_instance_valid(marker.reference.model68):
		error = "Walk marker did not publish " + str(hub.snapshot())
	else:
		var model = marker.reference.model68
		model.rigs.set_process(false)
		model.rigs._update(0.1)
		var frame := await SkinCheck._capture(camera)
		if frame.get_data() == empty.get_data():
			error = "Published walk marker was invisible"
		elif renderer != null and (renderer.counts.walk_marker_parts == 0 or renderer._source.admitted.has(model.get_instance_id())):
			error = "Walk marker missing or treated as a replicated actor"
		elif not png.is_empty() and frame.save_png(png.get_basename() + ".gui_walkto.png") != OK:
			error = "Cannot save marker image"
		feedback.begin_walk([10.0, 0.0, 250.0])
		if (await SkinCheck._capture(camera)).get_data() != empty.get_data() or marker.reference.model68 != model:
			error = "A second click did not move the same walk model"
		feedback.begin_walk([0.0, 0.0, 250.0])
		model.rigs._update(0.1)
		if (await SkinCheck._capture(camera)).get_data() == empty.get_data():
			error = "Walk marker did not return on the second click"
		if renderer != null:
			world.hidden[controller.object_id] = true
			if (await SkinCheck._capture(camera)).get_data() != empty.get_data():
				error = "Walk marker outlived controller visibility"
			world.hidden.clear()
			var prior: Array = feedback.controller_scope
			feedback.controller_scope = []
			if (await SkinCheck._capture(camera)).get_data() != empty.get_data():
				error = "Walk marker outlived the controller scope"
			feedback.controller_scope = prior
		feedback.set_mode(0)
		if (await SkinCheck._capture(camera)).get_data() != empty.get_data():
			error = "A hidden walk marker retained a draw"
		if renderer != null and (renderer.actor_rebuilds != rebuilds or renderer.counts.walk_marker_parts != 0):
			error = "Walk feedback left stale parts or changed actor membership"
	feedback.retire()
	feedback.free()
	hub.close()
	hub.free()
	world.references = null
	world.targeting_feedback = null
	world.controlled_id = previous
	SkinCheck._remove(world, controller)
	return error

static func _exercise(world, renderer, camera: Camera3D, pool, bundle: Dictionary, name: String, png: String) -> String:
	var door := name == "t_door01"
	var id := 91000 if door else 91001
	var node = Door.new() if door else Actor.new()
	node.actor_alpha_enabled = true
	world.add_child(node)
	node.position = Vector3(0, 250, 0)
	var state := {"position": [0.0, 0.0, 250.0]}
	if door:
		state.merge({"doorOpenState": 0, "animation": 22})
		node.install_door(bundle, pool, id, state)
	else:
		node.install([{"bundle": bundle, "anchor": "", "follow": true}], pool, id, {})
	if not node.installation_complete or node.meshes.is_empty() or not node.failure.is_empty():
		var message: String = "Failed to install " + name + " " + node.failure
		node.retire()
		return message
	node.set_process(false)
	node.rigs.set_process(false)
	node.rigs._update(0.1)
	var bounds := AABB()
	for part: MeshInstance3D in node.meshes:
		var box := part.global_transform * part.get_aabb()
		bounds = box if not bounds.has_surface() else bounds.merge(box)
	var eye := Vector3(0.3, 0.2, 1) if bounds.size.x >= bounds.size.z else Vector3(1, 0.2, 0.3)
	eye = eye * 1.3 if door else Vector3(0.35, 1.0, 0.45)
	camera.look_at_from_position(bounds.get_center() + eye * maxf(0.3, bounds.size.length()), bounds.get_center())
	# In the reference viewport hide the model until its fixture row is
	# published. In custom mode the ledger alone must gate its pixels.
	if renderer == null:
		node.hide()
	var empty := await SkinCheck._capture(camera)
	var row := {"id": id, "areaId": world.area_id, "objectType": 10.0 if door else 6.0, "replicated": state}
	world.instances[id] = node
	world.desired[id] = {"key": name, "object": row}
	world.installed[id] = name
	if renderer == null:
		node.show()
	var frame := await SkinCheck._capture(camera)
	var key := "doors" if door else "items"
	var reason := ""
	if frame.get_data() == empty.get_data():
		reason = "No independent visible " + name
	elif renderer != null and (renderer.counts.get(key) != 1 or renderer.counts.get("actors") != 0 or renderer.counts.get("player")):
		reason = "Wrong object counts " + name + " " + str(renderer.counts)
	elif not png.is_empty() and frame.save_png(png.get_basename() + "." + name + ".png") != OK:
		reason = "Cannot save installed model capture " + name
	elif door:
		var opened := {"doorOpenState": 1, "animation": 50, "position": state.position}
		row.replicated = opened
		node.observe_door(opened)
		var duration: float = node.remaining
		var middle: Image
		for step in 30:
			node.rigs._update(duration / 30.0)
			node._process(duration / 30.0)
			if step == 14:
				middle = await SkinCheck._capture(camera)
		node._process(0.01)
		node.rigs._update(0.2)
		var after := await SkinCheck._capture(camera)
		if node.received_state != 1 or (renderer != null and renderer.counts.get("doors") != 1) \
				or after.get_data() == empty.get_data() or frame.get_data() == after.get_data() \
				or middle.get_data() == frame.get_data() or middle.get_data() == after.get_data() or middle.get_data() == empty.get_data():
			reason = "The installed door did not visibly open %s" % [{"state": node.received_state, "duration": duration,
				"blank": after.get_data() == empty.get_data(),
				"clip": node.rigs.entities[id].models[0].clip, "changes": node.door_stats}]
		elif not png.is_empty() and (after.save_png(png.get_basename() + ".opened.png") != OK \
				or middle.save_png(png.get_basename() + ".opening.png") != OK):
			reason = "Cannot save open door capture"
		world.installed[id] = "stale"
	elif renderer != null:
		row.equipmentOwnerId = 123
		var equipped := await SkinCheck._capture(camera)
		if renderer.counts.get("items") != 0 or equipped.get_data() != empty.get_data() or renderer._source.admitted.has(node.get_instance_id()):
			reason = "Equipped item retained its independent ground representation"
		row.erase("equipmentOwnerId")
		if (await SkinCheck._capture(camera)).get_data() != frame.get_data():
			reason = "Restored ground item did not return to the same pixels"
		state.erase("position")
	if renderer != null:
		var removed := await SkinCheck._capture(camera)
		if reason.is_empty() and (removed.get_data() != empty.get_data() or renderer.counts.get(key) != 0 \
				or renderer._source.admitted.has(node.get_instance_id())):
			reason = "Invalidated object still draws " + name
	world.desired.erase(id)
	world.installed.erase(id)
	world.instances.erase(id)
	node.retire()
	await world.get_tree().process_frame
	return reason
