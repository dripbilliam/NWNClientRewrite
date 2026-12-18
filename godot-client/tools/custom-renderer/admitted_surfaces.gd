extends RefCounted
## Call on the main thread after live reveal and pose updates. Keep off-camera
## casters available for the shadow pass.
## A fixture needs a Node3D world with closed, retiring, area_id, terrain.instances,
## instances, hidden, installed and desired. Each placement owns a meshes array.
## desired[id] contains key and object {id, areaId, objectType}, as in LiveWorld.

const READER := "res://tools/custom-renderer/terrain_reader.gdextension"
const ActorPacket = preload("res://tools/custom-renderer/admitted_actor_packet.gd")
var packet := ActorPacket.new()
var tiles: Array[MeshInstance3D] = []
var props: Array[MeshInstance3D] = []
var actors: Array[MeshInstance3D] = []
var walk_marker: Array[MeshInstance3D] = []
var outside := {}
var _actor_ends := PackedInt32Array()
var _actor_ids := PackedInt64Array()
var admitted := {}
var actor_bounds := {}

# AreaStream publishes immutable tile placements. Keep the exact source list
# only when every tile and mesh was admitted. A partial admission always goes
# through the full checks, including visibility restoration on the next frame.
class Tile:
	var index: int
	var placement: Node3D
	var parts: Array

var _published: Array[Tile] = []
var _mask := -1
var _ids := PackedInt64Array()
var _snapshot := PackedByteArray()
var verified_tiles := false

func _snapshot_parts(ids: PackedInt64Array) -> PackedByteArray:
	var packed: Variant = ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_snapshot", ids)
	return packed if packed is PackedByteArray else PackedByteArray()

func _matches_parts(ids: PackedInt64Array, previous: PackedByteArray) -> bool:
	return ClassDB.class_call_static(&"NwnCustomTerrain", &"custom_terrain_matches", ids, previous) == true

func _unchanged(terrain: Node, mask: int) -> bool:
	if _mask != mask or _published.is_empty() or terrain.instances.size() != _published.size():
		return false
	for entry in _published:
		var tile := entry.placement
		if not is_instance_valid(tile) or terrain.instances.get(entry.index) != tile or tile.get_parent() != terrain \
				or tile.is_queued_for_deletion() or not tile.is_visible_in_tree() or tile.get("retired") == true \
				or tile.meshes != entry.parts:
			return false
		if tile.has_method("renderer_disclosure_opacity") and tile.renderer_disclosure_opacity() <= 0.0:
			return false
	# Compare the entire ordered state, without a hash. A missing part,
	# visibility change or unsupported layout requires fresh admission.
	verified_tiles = _matches_parts(_ids, _snapshot)
	return verified_tiles

func _retire_tiles() -> void:
	_mask = -1

func _collect_tiles(terrain: Node, mask: int, seen: Dictionary) -> int:
	if _unchanged(terrain, mask):
		return _published.size()
	_snapshot.clear()
	_ids.clear()
	tiles.clear()
	_published.clear()
	var count := 0
	var complete := true
	for index in terrain.instances:
		var tile: Variant = terrain.instances[index]
		var start := tiles.size()
		if not tile is Node3D or not _submit_placement(tile, terrain, mask, seen, tiles):
			complete = false
			continue
		count += 1
		if tiles.size() - start != tile.meshes.size():
			complete = false
		if complete:
			var entry := Tile.new()
			entry.index = index
			entry.placement = tile
			entry.parts = tile.meshes.duplicate()
			_published.append(entry)
	if not complete or not terrain.done:
		_published.clear()
	else:
		# Reparenting invalidates the original ownership check.
		for mesh in tiles:
			_ids.append(mesh.get_instance_id())
			if not mesh.tree_exiting.is_connected(_retire_tiles):
				mesh.tree_exiting.connect(_retire_tiles, CONNECT_ONE_SHOT)
		_snapshot = _snapshot_parts(_ids)
		if _snapshot.is_empty():
			_published.clear()
	_mask = mask
	return count

# The live object ledger has already authorized these placements for this
# frame. Reuse only a complete, identically ordered list of rigid parts.
# A tree exit invalidates the earlier placement ancestry proof even if a
# reparent preserves every transform and material.
var _placements: Array[Node3D] = []
var _prop_parts: Array[Array] = []
var _prop_ids := PackedInt64Array()
var _prop_snapshot := PackedByteArray()
var _prop_mask := -1
var verified_props := false

func _retire_props() -> void:
	_prop_mask = -1

func _same_props(placements: Array[Node3D], mask: int) -> bool:
	if _prop_mask != mask or _prop_snapshot.is_empty() or placements != _placements:
		return false
	for i in placements.size():
		if placements[i].meshes != _prop_parts[i]:
			return false
	return _matches_parts(_prop_ids, _prop_snapshot)

func _collect_props(placements: Array[Node3D], mask: int, seen: Dictionary) -> int:
	verified_props = _same_props(placements, mask)
	if verified_props:
		return placements.size()
	props.clear()
	_prop_ids.clear()
	_prop_parts.clear()
	_placements = placements
	_prop_snapshot.clear()
	var count := 0
	var complete := true
	for instance in placements:
		var first := props.size()
		if _submit_meshes(instance, mask, seen, props):
			count += 1
		if props.size() - first != instance.meshes.size() or props.size() == first:
			complete = false
		if complete:
			_prop_parts.append(instance.meshes.duplicate())
	if not complete or props.is_empty():
		return count
	for mesh in props:
		_prop_ids.append(mesh.get_instance_id())
		if not mesh.tree_exiting.is_connected(_retire_props):
			mesh.tree_exiting.connect(_retire_props, CONNECT_ONE_SHOT)
	_prop_snapshot = _snapshot_parts(_prop_ids)
	_prop_mask = mask
	return count

# Local click feedback belongs to the current controller. The model is
# installed asynchronously, independently of the replicated actor roster.
func _collect_walk_marker(world, mask: int, seen: Dictionary) -> void:
	var feedback = world.get("targeting_feedback")
	if not is_instance_valid(feedback) or feedback.retired or feedback.walk_marker.is_empty() \
			or not feedback.walk_active or not preload("res://systems/native_render/targeting_feedback.gd").admitted(feedback.mode, feedback.pause_flags) \
			or feedback.get_parent() != world or feedback._world() != world or feedback.is_queued_for_deletion():
		return
	var id: int = world.controlled_id
	var controller: Node3D = world.instances.get(id)
	if not is_instance_valid(controller) or admitted.get(controller.get_instance_id()) != id:
		return
	var actor: Dictionary = world.desired[id].object
	var lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd").token(actor)
	if int(actor.get("objectType", -1)) != 5 or feedback.controller_scope != [world.generation, world.area_id, id, lifetime]:
		return
	var mount: Node3D = feedback.walk_marker.node
	var reference = feedback.walk_marker.reference
	if not is_instance_valid(mount) or mount.get_parent() != feedback or not mount.is_visible_in_tree() or mount.is_queued_for_deletion() \
			or not is_instance_valid(reference) or reference.get_parent() != mount or not reference.is_visible_in_tree() \
			or reference.retired or reference.is_queued_for_deletion() or not reference.failure.is_empty() \
			or reference.original_header.get("model") != "gui_walkto":
		return
	var hub = world.references
	if not is_instance_valid(hub) or hub.closed or hub.is_queued_for_deletion() or reference.hub != hub or reference.generation != hub.generation:
		return
	var model = reference.model68
	if is_instance_valid(model) and model.installation_complete and model.failure.is_empty() and is_instance_valid(model.rigs):
		_submit_placement(model, reference, mask, seen, walk_marker)

func collect(world, camera: Camera3D, poses: PackedFloat32Array, measure := false) -> Dictionary:
	var begin := Time.get_ticks_usec() if measure else 0
	verified_tiles = false
	verified_props = false
	actors.clear()
	walk_marker.clear()
	outside.clear()
	_actor_ends.clear()
	_actor_ids.clear()
	admitted.clear()
	# A submitted frame owns the previous dictionary until the GPU work is recorded.
	actor_bounds = {}
	var counts := {"tiles": 0, "placeables": 0, "actors": 0, "doors": 0, "items": 0, "player": false, "outside_view": 0}
	if not is_instance_valid(world) or world.closed or world.retiring or world.is_queued_for_deletion() or not is_instance_valid(camera):
		props.clear()
		_retire_props()
		tiles.clear()
		_published.clear()
		return counts
	var seen := {}
	var mask := camera.cull_mask
	var terrain: Node = world.terrain
	if is_instance_valid(terrain) and not terrain.is_queued_for_deletion():
		counts.tiles = _collect_tiles(terrain, mask, seen)
		counts.verified_tiles = verified_tiles
	else:
		tiles.clear()
		_published.clear()
	var terrain_end := Time.get_ticks_usec() if measure else 0
	var planes := camera.get_frustum()
	var allowed := {}
	var kinds := {}
	var placements: Array[Node3D] = []
	for id in world.instances:
		if world.hidden.has(id) or not world.desired.has(id):
			continue
		var wanted: Dictionary = world.desired[id]
		var key: Variant = wanted.get("key")
		if not key is String or key.is_empty() or world.installed.get(id) != key:
			continue
		var source: Dictionary = wanted.get("object", {})
		if source.get("id") != id or source.get("areaId") != world.area_id:
			continue
		if source.get("replicationRemoved", false) or source.get("destroyed", false):
			continue
		# Ground items use the creature stream. An equipped item only appears
		# through its owner's model, even while its old world node still exists.
		var kind := int(source.get("objectType", -1))
		if kind == 6:
			var state: Variant = source.get("replicated")
			if source.get("equipmentOwnerId") != null or not state is Dictionary \
					or not state.get("position") is Array or state.position.size() < 3:
				continue
		# Effects may belong to a placement without a visible mesh. Verify
		# the actual node as well as the replicated ID before publishing it.
		var instance: Node3D = world.instances[id]
		if not is_instance_valid(instance) or instance.get_parent() != world or instance.is_queued_for_deletion() \
				or not instance.is_visible_in_tree() or instance.get("retired") == true:
			continue
		if instance.has_method("renderer_disclosure_opacity") and instance.renderer_disclosure_opacity() <= 0.0:
			continue
		admitted[instance.get_instance_id()] = id
		# JSON numbers from the live client are floats. Match is type-strict.
		match kind:
			9:
				placements.append(instance)
			5, 6, 10:
				var actor := instance
				if actor.get("object_id") != id or actor.get("failure") != "" \
						or actor.get("installation_complete") != true or actor.get("rigs") == null:
					continue
				allowed[actor.get_instance_id()] = actor
				kinds[actor.get_instance_id()] = kind
	_collect_walk_marker(world, mask, seen)
	var ledger_end := Time.get_ticks_usec() if measure else 0
	counts.placeables = _collect_props(placements, mask, seen)
	counts.verified_props = verified_props
	var prop_end := Time.get_ticks_usec() if measure else 0
	packet.refresh(allowed, poses, mask)
	var packet_end := Time.get_ticks_usec() if measure else 0
	for owner: int in allowed:
		var first := actors.size()
		var batched := packet.append_actor(owner, actors)
		if not batched and not _submit_meshes(allowed[owner], mask, seen, actors):
			continue
		_actor_ends.append(actors.size())
		_actor_ids.append(owner)
		var outside_camera: bool
		if batched:
			actor_bounds[owner] = packet.bounds[owner]
			outside_camera = _culled(packet.bounds[owner], planes)
		else:
			outside_camera = _outside_view(owner, first, planes)
		var player: bool = kinds[owner] == 5 and admitted[owner] == world.controlled_id
		if not player and outside_camera:
			# Keep off-camera casters in the admitted pose list.
			for i in range(first, actors.size()):
				outside[actors[i]] = true
			counts.outside_view += 1
			continue
		match kinds[owner]:
			5: counts.actors += 1
			6: counts.items += 1
			10: counts.doors += 1
		if player:
			counts.player = true
	counts.batched_parts = packet.finish(actors, _actor_ids, _actor_ends)
	if measure:
		counts.admission_us = {"terrain": terrain_end - begin, "replication": ledger_end - terrain_end,
			"props": prop_end - ledger_end, "actor_packet": packet_end - prop_end,
			"actor_list": Time.get_ticks_usec() - packet_end}
	return counts

func capture_actors(order: Array[MeshInstance3D], batches: Array[Dictionary]) -> void:
	packet.capture(actors, _actor_ids, _actor_ends, order, batches)

# Caster batches are rebuilt only after a structural or blend change.
# Expand this frame's admitted ranges only when a rebuild actually needs
# the part-to-owner lookup, retaining actors outside the camera as well.
func caster_owners(skip_verified := false) -> Dictionary:
	var owners := {}
	var first := 0
	for index in _actor_ids.size():
		var owner := _actor_ids[index]
		var end := _actor_ends[index]
		if not skip_verified or not packet.bounds.has(owner):
			for i in range(first, end):
				owners[actors[i]] = owner
		first = end
	return owners

# Cull only the color pass. A rigid actor's current box includes its moving
# attachments. Bind-pose bounds cannot exclude a skinned actor safely.
func _outside_view(owner: int, first: int, planes: Array[Plane]) -> bool:
	var bounds := AABB()
	var rigid := false
	var skinned := false
	for i in range(first, actors.size()):
		var node := actors[i]
		if node.skin != null:
			skinned = true
			continue
		var part := node.global_transform * node.get_aabb()
		bounds = bounds.merge(part) if rigid else part
		rigid = true
	# Shadow culling uses these bounds only for the rigid attachments.
	# A mixed actor stays in the camera list regardless of those bounds.
	if rigid:
		actor_bounds[owner] = bounds
	if skinned or not rigid:
		return false
	return _culled(bounds, planes)

func _culled(bounds: AABB, planes: Array[Plane]) -> bool:
	var center := bounds.get_center()
	var half := bounds.size * 0.5
	for plane in planes:
		if plane.distance_to(center) > plane.normal.abs().dot(half) + 0.01:
			return true
	return false

func _submit_placement(placement: Node3D, owner: Node, mask: int, seen: Dictionary, nodes: Array[MeshInstance3D]) -> bool:
	if not is_instance_valid(placement) or placement.get_parent() != owner or placement.is_queued_for_deletion():
		return false
	if placement.get("retired") == true or not placement.is_visible_in_tree():
		return false
	if placement.has_method("renderer_disclosure_opacity") and placement.renderer_disclosure_opacity() <= 0.0:
		return false
	return _submit_meshes(placement, mask, seen, nodes)

func _submit_meshes(placement: Node3D, mask: int, seen: Dictionary, nodes: Array[MeshInstance3D]) -> bool:
	var submitted := false
	# Only published model surfaces. Descendants can also include effects,
	# selection overlays and private hit geometry with independent lifetimes.
	for node in placement.meshes:
		if not is_instance_valid(node) or not node is MeshInstance3D or node.is_queued_for_deletion():
			continue
		var mesh := node as MeshInstance3D
		if mesh.mesh == null or not mesh.is_visible_in_tree() or not placement.is_ancestor_of(mesh):
			continue
		if (mesh.layers & mask) == 0 or mesh.transparency >= 1.0 or seen.has(mesh):
			continue
		if mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		seen[mesh] = true
		nodes.append(mesh)
		submitted = true
	return submitted
