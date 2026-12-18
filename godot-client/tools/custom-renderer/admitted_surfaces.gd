extends RefCounted
## Call on the main thread after live reveal and pose updates. Keep off-camera
## casters available for the shadow pass.
## A fixture needs a Node3D world with closed, retiring, area_id, terrain.instances,
## instances, hidden, installed and desired. Each placement owns a meshes array.
## desired[id] contains key and object {id, areaId, objectType}, as in LiveWorld.

var tiles: Array[MeshInstance3D] = []
var props: Array[MeshInstance3D] = []
var actors: Array[MeshInstance3D] = []

func collect(world, camera: Camera3D) -> Dictionary:
	tiles.clear()
	props.clear()
	actors.clear()
	var counts := {"tiles": 0, "placeables": 0}
	if not is_instance_valid(world) or world.closed or world.retiring or world.is_queued_for_deletion():
		return counts
	if not is_instance_valid(camera):
		return counts
	var seen := {}
	var mask := camera.cull_mask
	var terrain: Node = world.terrain
	if is_instance_valid(terrain) and not terrain.is_queued_for_deletion():
		for index in terrain.instances:
			var tile: Variant = terrain.instances[index]
			if tile is Node3D and _submit_placement(tile, terrain, mask, seen, tiles):
				counts.tiles += 1
	for id in world.instances:
		if world.hidden.has(id) or not world.desired.has(id):
			continue
		var wanted: Dictionary = world.desired[id]
		var key: Variant = wanted.get("key")
		if not key is String or key.is_empty() or world.installed.get(id) != key:
			continue
		var source: Dictionary = wanted.get("object", {})
		if source.get("objectType") != 9 or source.get("id") != id or source.get("areaId") != world.area_id:
			continue
		if source.get("replicationRemoved", false) or source.get("destroyed", false):
			continue
		if _submit_placement(world.instances[id], world, mask, seen, props):
			counts.placeables += 1
	return counts

func _submit_placement(placement: Node3D, owner: Node, mask: int, seen: Dictionary, nodes: Array[MeshInstance3D]) -> bool:
	if not is_instance_valid(placement) or placement.get_parent() != owner or placement.is_queued_for_deletion():
		return false
	if placement.get("retired") == true or not placement.is_visible_in_tree():
		return false
	if placement.has_method("renderer_disclosure_opacity") and placement.renderer_disclosure_opacity() <= 0.0:
		return false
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
