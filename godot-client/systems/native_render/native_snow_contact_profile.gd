extends RefCounted

const PickGeometry = preload("res://systems/native_render/pick_geometry.gd")
const PoseKeys = preload("res://systems/native_data/packed_animation_keys.gd")
const PoseSample = preload("res://systems/native_data/gui_pose.gd")
const Gait = preload("res://systems/native_data/stock_gait_presentation.gd")
const FOOT_CACHE := &"native_snow_foot_profiles"
const TAIL_CACHE := &"native_snow_tail_profile"
const MAX_FOOT_PROFILES := 8
const MAX_RIGID_POINTS := 2048
const MAX_TAIL_POINTS := 64
const MAX_SKIN_VERTICES := 4096
const MAX_SKIN_SOURCES := 3
const MAX_RIG_NODES := 1024
const MAX_CONTACT_PROBE_MESHES := 8
const CONTACT_PROBE_AXES := [
	Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0), Vector2(-1.0, 1.0),
	Vector2(-1.0, 0.0), Vector2(-1.0, -1.0), Vector2(0.0, -1.0), Vector2(1.0, -1.0),
]
const MAX_PLANT_TRACKS := 96
const MAX_PLANT_TRACK_KEYS := 64
const MAX_PLANT_CUES := 4
const MAX_SOLE_TRIANGLES := 256
const MAX_SOLE_CONTOUR_POINTS := 24
const MAX_SOLE_UNION_FRAGMENTS := 16
const MAX_SOLE_REGIONS := 8
const MIN_SOLE_AREA := 0.000001
const MAX_SOLE_WIDTH := 2.0
const MAX_SOLE_LENGTH := 3.0
const TAIL_MAX_GAP := 0.075
const TAIL_MAX_SINK := 0.10

static func build_foot(actor: Node3D, foot_anchor: Node3D, entry: Dictionary,
		_foot_side: StringName = &"", use_mesh_outline: bool = false) -> Dictionary:
	if not is_instance_valid(actor) or not is_instance_valid(foot_anchor) or not actor.is_ancestor_of(foot_anchor):
		return {}
	var meshes: Variant = actor.get("meshes")
	if not meshes is Array or meshes.is_empty():
		return {}
	var anchor_id := foot_anchor.get_instance_id()
	var key := -anchor_id if use_mesh_outline else anchor_id
	var cache: Dictionary = actor.get_meta(FOOT_CACHE, {})
	if cache.has(key):
		return cache[key]
	var actor_basis := actor.global_basis
	var neutral := _neutral_rig(entry, foot_anchor)
	var neutral_world: Dictionary = neutral.get("world", {})
	var anchor_pose: Transform3D = neutral_world.get(foot_anchor, foot_anchor.global_transform)
	if (not actor_basis.is_finite() or not anchor_pose.is_finite()
			or absf(actor_basis.determinant()) < 0.000001 or absf(anchor_pose.basis.determinant()) < 0.000001):
		return {}
	# Measure in world metres aligned to the actor. Keep the result in
	# anchor space so later poses can position and orient the stamp.
	var frame := Transform3D(actor_basis.orthonormalized(), anchor_pose.origin)
	var world_to_frame := frame.affine_inverse()
	var frame_to_anchor := anchor_pose.affine_inverse() * frame
	var profile := {}
	var probes: Array[Dictionary] = []
	if use_mesh_outline:
		probes = _contact_probes(meshes, foot_anchor, world_to_frame, neutral_world)
		profile = _articulated_sole_profile(meshes, probes, foot_anchor, entry, neutral, frame)
		if profile.is_empty():
			profile = _rigid_sole_profile(meshes, foot_anchor, world_to_frame, neutral_world, true)
		else:
			frame_to_anchor = profile.plant_frame_to_anchor
			profile.erase("plant_frame_to_anchor")
	if profile.is_empty():
		var samples := _rigid_foot_samples(meshes, foot_anchor, world_to_frame, neutral_world)
		if samples.is_empty():
			samples = _skinned_foot_samples(entry, foot_anchor, world_to_frame, neutral)
		profile = _sole_profile(samples)
	if not profile.is_empty():
		profile.offset = frame_to_anchor * profile.offset
		profile.forward = (frame_to_anchor.basis * profile.forward).normalized()
		if use_mesh_outline:
			profile.contact_probes = probes
	if cache.size() >= MAX_FOOT_PROFILES:
		cache.clear()
	cache[key] = profile
	actor.set_meta(FOOT_CACHE, cache)
	return profile

# The first footstep often arrives with one foot tilted or swinging. Read
# authored neutral transforms already retained by the rig instead of baking
# a gait sample into the profile's sole dimensions.
static func _neutral_rig(entry: Dictionary, anchor: Node3D) -> Dictionary:
	var root: Node3D = entry.get("root")
	var nodes: Array = entry.get("nodes", [])
	var parents: Variant = entry.get("parents", [])
	var joint := nodes.find(anchor)
	if (not is_instance_valid(root) or joint < 0 or nodes.size() > MAX_RIG_NODES
			or parents.size() != nodes.size()):
		return {}
	var rest := {}
	for model: Dictionary in entry.get("models", []):
		var source: Dictionary = model.get("part_source", {})
		var parts: Array = source.get("parts", [])
		var defaults: Array = source.get("defaults", [])
		for index in mini(parts.size(), defaults.size()):
			rest[int(parts[index])] = defaults[index]
	if not rest.has(joint):
		return {}
	var world := _world_poses(root, nodes, parents, rest)
	return {"rest": rest, "world": world} if not world.is_empty() else {}

static func _world_poses(root: Node3D, nodes: Array, parents: Variant, rest: Dictionary) -> Dictionary:
	var world := {}
	var poses := _rig_poses(nodes, parents, rest, true)
	var root_pose := root.global_transform
	for index in poses.size():
		world[nodes[index]] = root_pose * poses[index]
	return world

# A separate lower foot branch can be pitched in the bind pose. Find it from
# its contact geometry and measure that branch at its authored walking plant.
static func _articulated_sole_profile(meshes: Array, probes: Array[Dictionary], anchor: Node3D,
		entry: Dictionary, neutral: Dictionary, neutral_frame: Transform3D) -> Dictionary:
	if neutral.is_empty():
		return {}
	var neutral_to_local := neutral_frame.affine_inverse()
	var lower := _lower_contact_branch(probes, anchor, neutral.world, neutral_to_local)
	if not is_instance_valid(lower):
		return {}
	var nodes: Array = entry.get("nodes", [])
	var parents: Variant = entry.get("parents", [])
	var joint := nodes.find(anchor)
	var slot := str(Gait.WALK)
	var clip_map: Dictionary = entry.get("side_maps", {}).get(str(entry.get("side", 0)), entry.get("clip_map", {}))
	var gait_names := ["cwalk", "walk"]
	if clip_map.has(slot):
		var name := str(clip_map[slot])
		gait_names = [str(entry.get("animation_replacements", {}).get(name, name)).to_lower()]
	var channels: Array[Dictionary] = []
	var cues := PackedFloat32Array()
	for model: Dictionary in entry.get("models", []):
		var parts: Array = model.get("part_source", {}).get("parts", [])
		if not parts.has(joint):
			continue
		var asset: Dictionary = model.get("asset_source", {})
		for clip: Dictionary in asset.get("clips", []):
			if str(clip.name).to_lower() not in gait_names or clip.tracks.size() > MAX_PLANT_TRACKS:
				continue
			for event: Dictionary in clip.get("events", []):
				var time := float(event.get("time", -1.0))
				if str(event.get("name", "")).nocasecmp_to("snd_footstep") == 0 and time >= 0.0 and time <= float(clip.length):
					cues.append(time)
			if cues.is_empty() or cues.size() > MAX_PLANT_CUES:
				return {}
			for track: Dictionary in clip.tracks:
				var part := int(track.part)
				if part < 0 or part >= parts.size():
					continue
				if track.has("native_keys") and int(track.native_keys.rows) > MAX_PLANT_TRACK_KEYS:
					return {}
				var keys := PoseKeys.keys(track)
				if keys.size() > MAX_PLANT_TRACK_KEYS:
					return {}
				if not keys.is_empty():
					channels.append({"part": parts[part], "keys": keys, "property": track.property,
						"interpolation": track.get("sourceInterpolation", "linear")})
			break
		break
	if channels.is_empty():
		return {}
	var result := {}
	var lowest := INF
	for time in cues:
		var rest: Dictionary = neutral.rest.duplicate()
		var sampled := {}
		for channel in channels:
			var part := int(channel.part)
			if not sampled.has(part):
				rest[part] = rest[part].duplicate()
				sampled[part] = true
			rest[part][channel.property] = PoseSample.sample(channel.keys, time, channel.property, channel.interpolation)
		var world := _world_poses(entry.root, nodes, parents, rest)
		if world.is_empty():
			continue
		var anchor_pose: Transform3D = world[anchor]
		var frame := Transform3D(neutral_frame.basis, anchor_pose.origin)
		var candidate := _rigid_sole_profile(meshes, lower, frame.affine_inverse(), world)
		if candidate.is_empty():
			continue
		var height := (neutral_to_local * (frame * Vector3(candidate.offset))).y
		if height < lowest:
			lowest = height
			result = candidate
			result.plant_frame_to_anchor = anchor_pose.affine_inverse() * frame
	return result

static func _lower_contact_branch(probes: Array[Dictionary], anchor: Node3D, neutral_world: Dictionary,
		world_to_frame: Transform3D) -> Node3D:
	var upper_bottom := INF
	var lower_bottom := INF
	var contact_band := 0.0
	var lower: Node3D
	for probe in probes:
		var mesh: MeshInstance3D = probe.mesh
		var branch := mesh.get_parent() as Node3D
		while is_instance_valid(branch) and not (branch == anchor or branch.get_parent() == anchor):
			branch = branch.get_parent() as Node3D
		if not is_instance_valid(branch):
			continue
		var pose := world_to_frame * _mesh_pose(mesh, neutral_world)
		var bottom := INF
		for point: Vector3 in probe.points:
			bottom = minf(bottom, (pose * point).y)
		if branch == anchor:
			upper_bottom = minf(upper_bottom, bottom)
		else:
			if is_instance_valid(lower) and lower != branch:
				return null
			lower = branch
			if bottom < lower_bottom:
				lower_bottom = bottom
				contact_band = probe.band
	return lower if is_finite(upper_bottom) and upper_bottom - lower_bottom >= contact_band else null

static func _mesh_pose(mesh: MeshInstance3D, neutral_world: Dictionary) -> Transform3D:
	if neutral_world.is_empty():
		return mesh.global_transform
	var parent := mesh.get_parent() as Node3D
	if neutral_world.has(parent):
		return neutral_world[parent] * mesh.transform
	var ancestor := parent
	while is_instance_valid(ancestor):
		if neutral_world.has(ancestor):
			return neutral_world[ancestor] * ancestor.global_transform.affine_inverse() * mesh.global_transform
		ancestor = ancestor.get_parent() as Node3D
	return mesh.global_transform

static func _rigid_foot_samples(meshes: Array, anchor: Node3D, world_to_frame: Transform3D,
		neutral_world: Dictionary) -> PackedVector3Array:
	var points := PackedVector3Array()
	for mesh: MeshInstance3D in meshes:
		if not is_instance_valid(mesh) or not mesh.visible or mesh.skin != null or not anchor.is_ancestor_of(mesh):
			continue
		var vertices := _resident_vertices(mesh)
		var budget := MAX_RIGID_POINTS - points.size()
		if budget <= 0:
			break
		var stride := maxi(1, ceili(float(vertices.size()) / float(budget)))
		var to_frame := world_to_frame * _mesh_pose(mesh, neutral_world)
		for index in range(0, vertices.size(), stride):
			var point := to_frame * vertices[index]
			if point.is_finite():
				points.append(point)
	return points

# Keep a small set of original vertices per independent part. An articulated
# toe can touch the floor while the ankle and the rest of the foot are high.
static func _contact_probes(meshes: Array, anchor: Node3D, world_to_frame: Transform3D,
		neutral_world: Dictionary) -> Array[Dictionary]:
	var probes: Array[Dictionary] = []
	var vertex_budget := MAX_RIGID_POINTS
	for mesh: MeshInstance3D in meshes:
		if (not is_instance_valid(mesh) or not mesh.visible or mesh.skin != null
				or not anchor.is_ancestor_of(mesh)):
			continue
		var vertices := _resident_vertices(mesh)
		if vertices.size() < 3:
			continue
		var entries := PackedVector3Array()
		var indices := PackedInt32Array()
		var pose := world_to_frame * _mesh_pose(mesh, neutral_world)
		var lowest := 0
		var highest := -INF
		var stride := maxi(1, ceili(float(vertices.size()) / float(vertex_budget)))
		for index in range(0, vertices.size(), stride):
			var point := pose * vertices[index]
			if not point.is_finite():
				continue
			if entries.is_empty() or point.y < entries[lowest].y:
				lowest = entries.size()
			highest = maxf(highest, point.y)
			indices.append(index)
			entries.append(point)
		vertex_budget -= entries.size()
		if entries.size() >= 3:
			var band := clampf((highest - entries[lowest].y) * 0.19, 0.025, 0.085)
			var directions := PackedFloat32Array()
			directions.resize(CONTACT_PROBE_AXES.size())
			directions.fill(-INF)
			var extrema := PackedInt32Array()
			extrema.resize(CONTACT_PROBE_AXES.size())
			extrema.fill(lowest)
			for index in entries.size():
				var point := entries[index]
				if point.y > entries[lowest].y + band:
					continue
				var planar := Vector2(point.x, point.z)
				for axis in CONTACT_PROBE_AXES.size():
					var score := planar.dot(CONTACT_PROBE_AXES[axis])
					if score > directions[axis]:
						directions[axis] = score
						extrema[axis] = index
			var points := PackedVector3Array([vertices[indices[lowest]]])
			for index in extrema:
				var source := vertices[indices[index]]
				if not points.has(source):
					points.append(source)
			probes.append({"mesh": mesh, "points": points, "band": band})
		if vertex_budget <= 0 or probes.size() >= MAX_CONTACT_PROBE_MESHES:
			break
	return probes

# Project the actual near-ground surface, including toe meshes parented to the
# foot. The convex point fit used for ordinary rigs fills gaps between toes.
static func _rigid_sole_profile(meshes: Array, anchor: Node3D, world_to_frame: Transform3D,
		neutral_world: Dictionary, allow_separate: bool = false) -> Dictionary:
	var sources: Array[Dictionary] = []
	var bottom := INF
	var top := -INF
	var vertex_count := 0
	var triangle_count := 0
	for mesh: MeshInstance3D in meshes:
		if (not is_instance_valid(mesh) or not mesh.visible or mesh.skin != null
				or not anchor.is_ancestor_of(mesh) or not mesh.has_meta("native_pick_geometry")):
			continue
		var geometry := mesh.get_meta("native_pick_geometry") as PickGeometry
		if geometry == null or geometry.vertices.is_empty() or geometry.indices.is_empty():
			continue
		vertex_count += geometry.vertices.size()
		triangle_count += int(geometry.indices.size() / 3)
		if (vertex_count > MAX_RIGID_POINTS or triangle_count > MAX_SOLE_TRIANGLES
				or geometry.indices.size() % 3 != 0):
			return {}
		var to_frame := world_to_frame * _mesh_pose(mesh, neutral_world)
		var vertices := PackedVector3Array()
		vertices.resize(geometry.vertices.size())
		for index in vertices.size():
			var point := to_frame * geometry.vertices[index]
			if not point.is_finite():
				return {}
			bottom = minf(bottom, point.y)
			top = maxf(top, point.y)
			vertices[index] = point
		sources.append({"vertices": vertices, "indices": geometry.indices})
	if sources.is_empty():
		return {}
	var band := clampf((top - bottom) * 0.19, 0.025, 0.085)
	var contours := _sole_regions(sources, bottom + band)
	if contours.size() != 1:
		var wider := _sole_regions(sources, bottom + 2.0 * band)
		if not wider.is_empty():
			contours = wider
	if (contours.is_empty() or contours.size() > MAX_SOLE_REGIONS
			or not allow_separate and contours.size() != 1):
		return {}
	var bounds_min := Vector2.INF
	var bounds_max := -Vector2.INF
	for contour in contours:
		for point in contour:
			bounds_min = bounds_min.min(point)
			bounds_max = bounds_max.max(point)
	var size := bounds_max - bounds_min
	if size.x < 0.025 or size.y < 0.015 or size.x > MAX_SOLE_LENGTH or size.y > MAX_SOLE_WIDTH:
		return {}
	var centre := (bounds_max + bounds_min) * 0.5
	for region in contours.size():
		var contour := contours[region]
		_limit_sole_contour(contour)
		for index in contour.size():
			contour[index] = (contour[index] - centre) / size
		contours[region] = contour
	var profile := {"size": size, "offset": Vector3(centre.y, bottom, -centre.x), "forward": Vector3.FORWARD,
		"kind": &"sole", "outline": contours[0] if contours.size() == 1 else PackedVector2Array(),
		"mesh_outline": true}
	if contours.size() > 1:
		profile.outlines = contours
	return profile

static func _sole_regions(sources: Array[Dictionary], height: float) -> Array[PackedVector2Array]:
	var regions: Array[PackedVector2Array] = []
	for source in sources:
		var vertices: PackedVector3Array = source.vertices
		var indices: PackedInt32Array = source.indices
		for i in range(0, indices.size(), 3):
			var a := indices[i]
			var b := indices[i + 1]
			var c := indices[i + 2]
			if (a < 0 or b < 0 or c < 0 or a >= vertices.size()
					or b >= vertices.size() or c >= vertices.size()):
				return []
			var clipped := _clip_sole_face(vertices[a], vertices[b], vertices[c], height)
			if clipped.size() < 3 or absf(_sole_signed_area(clipped)) < MIN_SOLE_AREA:
				continue
			var region := 0
			while region < regions.size():
				var exterior := _merged_sole_exterior(regions[region], clipped)
				if exterior.is_empty():
					region += 1
					continue
				clipped = exterior
				regions.remove_at(region)
				region = 0
			regions.append(clipped)
			if regions.size() > MAX_SOLE_UNION_FRAGMENTS:
				return []
	return regions

static func _merged_sole_exterior(a: PackedVector2Array, b: PackedVector2Array) -> PackedVector2Array:
	var exterior := PackedVector2Array()
	for polygon in Geometry2D.merge_polygons(a, b):
		# Geometry2D returns inner contours with the opposite winding. An
		# enclosed hole cannot alter the exterior, even if later faces fill it.
		if _sole_signed_area(polygon) <= MIN_SOLE_AREA:
			continue
		if not exterior.is_empty():
			return PackedVector2Array()
		exterior = polygon
	return exterior

static func _clip_sole_face(a: Vector3, b: Vector3, c: Vector3, height: float) -> PackedVector2Array:
	var face := [a, b, c]
	var polygon := PackedVector2Array()
	for i in 3:
		var point: Vector3 = face[i]
		var next: Vector3 = face[(i + 1) % 3]
		if point.y <= height:
			polygon.append(Vector2(-point.z, point.x))
		if (point.y < height and next.y > height) or (point.y > height and next.y < height):
			var hit := point.lerp(next, (height - point.y) / (next.y - point.y))
			polygon.append(Vector2(-hit.z, hit.x))
	if _sole_signed_area(polygon) < 0.0:
		polygon.reverse()
	return polygon

static func _sole_signed_area(polygon: PackedVector2Array) -> float:
	var area := 0.0
	for index in polygon.size():
		area += polygon[index].cross(polygon[(index + 1) % polygon.size()])
	return area * 0.5

static func _limit_sole_contour(contour: PackedVector2Array) -> void:
	# Drop the least significant turns first. This keeps the deep toe notch
	# while removing redundant edge intersections produced by the union.
	while contour.size() > MAX_SOLE_CONTOUR_POINTS:
		var least := INF
		var remove := 0
		for index in contour.size():
			var previous := contour[posmod(index - 1, contour.size())]
			var point := contour[index]
			var next := contour[(index + 1) % contour.size()]
			var nearest := Geometry2D.get_closest_point_to_segment(point, previous, next)
			var error := point.distance_squared_to(nearest)
			if error < least:
				least = error
				remove = index
		contour.remove_at(remove)

static func _resident_vertices(mesh: MeshInstance3D) -> PackedVector3Array:
	if not mesh.has_meta("native_pick_geometry"):
		return PackedVector3Array()
	var geometry: Variant = mesh.get_meta("native_pick_geometry")
	return geometry.vertices if geometry is PickGeometry else PackedVector3Array()

static func _skinned_foot_samples(entry: Dictionary, anchor: Node3D, world_to_frame: Transform3D,
		neutral: Dictionary) -> PackedVector3Array:
	var positions := PackedVector3Array()
	var nodes: Array = entry.get("nodes", [])
	var parents: Variant = entry.get("parents", [])
	var joint := nodes.find(anchor)
	if joint < 0 or nodes.size() > MAX_RIG_NODES or parents.size() != nodes.size():
		return positions
	var family := {joint: true}
	for index in range(joint + 1, nodes.size()):
		if family.has(int(parents[index])):
			family[index] = true
	var rigid: Array[Transform3D] = []
	var sources := 0
	for row: Dictionary in entry.get("skins", []):
		var bones: Array = row.get("bones", [])
		if not bones.any(func(bone): return family.has(int(bone))):
			continue
		if rigid.is_empty():
			# The authored skin publisher uses a separate scale-free bone chain.
			rigid = _rig_poses(nodes, parents, neutral.get("rest", {}), false)
			if rigid.is_empty():
				return positions
		_append_skin_samples(positions, row, family, rigid, world_to_frame, neutral.get("world", {}))
		sources += 1
		if sources >= MAX_SKIN_SOURCES:
			break
	return positions

static func _rig_poses(nodes: Array, parents: Variant, rest: Dictionary,
		include_scale: bool) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	for index in nodes.size():
		var node: Node3D = nodes[index]
		var parent := int(parents[index])
		if not is_instance_valid(node) or parent < -1 or parent >= index:
			return []
		var local := node.transform if include_scale else Transform3D(Basis(node.quaternion), node.position)
		if rest.has(index):
			var authored: Dictionary = rest[index]
			var q: Array = authored.quaternion
			var basis := Basis(Quaternion(q[0], q[1], q[2], q[3]))
			if include_scale:
				var scale: Array = authored.scale
				basis = basis.scaled_local(Vector3(scale[0], scale[1], scale[2]))
			var origin: Array = authored.position
			local = Transform3D(basis, Vector3(origin[0], origin[1], origin[2]))
		result.append(local if parent < 0 else result[parent] * local)
	return result

static func _append_skin_samples(result: PackedVector3Array, row: Dictionary, family: Dictionary,
		rigid: Array[Transform3D], world_to_frame: Transform3D, neutral_world: Dictionary) -> void:
	var mesh: MeshInstance3D = row.get("mesh")
	var part := int(row.get("part", -1))
	var source: Dictionary = row.get("source", {})
	var position: Variant = source.get("position", [])
	var influences: Variant = source.get("bones", [])
	var weights: Variant = source.get("weights", [])
	var inverse: Array = row.get("inverse", [])
	var bones: Array = row.get("bones", [])
	var count := int(position.size() / 3)
	if (not is_instance_valid(mesh) or not mesh.visible or part < 0 or part >= rigid.size() or count == 0
			or influences.size() != count * 4 or weights.size() != count * 4 or inverse.size() != bones.size()):
		return
	var mesh_to_frame := world_to_frame * _mesh_pose(mesh, neutral_world) * rigid[part].affine_inverse()
	var matrices: Array[Transform3D] = []
	for slot in bones.size():
		var bone := int(bones[slot])
		matrices.append(mesh_to_frame * rigid[bone] * inverse[slot] if bone >= 0 and bone < rigid.size() else Transform3D.IDENTITY)
	var stride := maxi(1, ceili(float(count) / float(MAX_SKIN_VERTICES)))
	for index in range(0, count, stride):
		var total := 0.0
		var foot_weight := 0.0
		var first := index * 4
		for influence in range(first, first + 4):
			var weight := float(weights[influence])
			var slot := int(influences[influence])
			if weight <= 0.0 or slot < 0 or slot >= bones.size() or int(bones[slot]) < 0:
				continue
			total += weight
			if family.has(int(bones[slot])):
				foot_weight += weight
		# Most body vertices belong elsewhere. Only selected foot vertices get
		# transformed, and this work runs once for this recorded foot shape.
		if total <= 0.0 or foot_weight < total * 0.60:
			continue
		var point := Vector3(position[index * 3], position[index * 3 + 1], position[index * 3 + 2])
		var posed := Vector3.ZERO
		for influence in range(first, first + 4):
			var weight := float(weights[influence])
			var slot := int(influences[influence])
			if weight > 0.0 and slot >= 0 and slot < bones.size() and int(bones[slot]) >= 0:
				posed += (matrices[slot] * point) * weight
		if posed.is_finite():
			result.append(posed / total)

static func _sole_profile(points: PackedVector3Array) -> Dictionary:
	if points.size() < 3:
		return {}
	var bottom := points[0].y
	var top := bottom
	for point in points:
		bottom = minf(bottom, point.y)
		top = maxf(top, point.y)
	var band := clampf((top - bottom) * 0.19, 0.025, 0.085)
	var profile := _outline(points, bottom, band)
	if profile.is_empty():
		profile = _outline(points, bottom, band * 2.0)
	return profile

static func _outline(points: PackedVector3Array, bottom: float, band: float) -> Dictionary:
	var contacts := PackedVector2Array()
	var sum := Vector2.ZERO
	var squares := Vector3.ZERO
	for point in points:
		if point.y > bottom + band:
			continue
		# First component is actor-forward distance, second is across.
		var contact := Vector2(-point.z, point.x)
		contacts.append(contact)
		sum += contact
		squares += Vector3(contact.x * contact.x, contact.y * contact.y, contact.x * contact.y)
	if contacts.size() < 3:
		return {}
	var mean := sum / float(contacts.size())
	var spread := squares / float(contacts.size()) - Vector3(mean.x * mean.x, mean.y * mean.y, mean.x * mean.y)
	var separation := Vector2(spread.x - spread.y, 2.0 * spread.z)
	# Round pads do not have a stable major axis. Keep their authored facing.
	var rotation := 0.5 * separation.angle() if separation.length() > 0.12 * (spread.x + spread.y) else 0.0
	var bounds_min := Vector2.INF
	var bounds_max := -Vector2.INF
	for index in contacts.size():
		var aligned := contacts[index].rotated(-rotation)
		contacts[index] = aligned
		bounds_min = bounds_min.min(aligned)
		bounds_max = bounds_max.max(aligned)
	var size := bounds_max - bounds_min
	if size.x < 0.025 or size.y < 0.015 or size.x > MAX_SOLE_LENGTH or size.y > MAX_SOLE_WIDTH:
		return {}
	var centre := (bounds_max + bounds_min) * 0.5
	var support := PackedVector2Array()
	for direction in 12:
		var axis := Vector2.from_angle(TAU * float(direction) / 12.0)
		var best := -INF
		var picked := Vector2.ZERO
		for point in contacts:
			var score := point.dot(axis)
			if score > best:
				best = score
				picked = point
		support.append((picked - centre) / size)
	var outline := Geometry2D.convex_hull(support)
	if outline.size() < 4:
		return {}
	outline.resize(outline.size() - 1)
	var pads: Array[Vector4] = []
	for side in 2:
		var pad_min := Vector2.INF
		var pad_max := -Vector2.INF
		for contact in contacts:
			if (contact.x < centre.x) != (side == 0):
				continue
			pad_min = pad_min.min(contact)
			pad_max = pad_max.max(contact)
		var pad_size := pad_max - pad_min
		if pad_size.x < 0.015 or pad_size.y < 0.015:
			continue
		var pad_centre := ((pad_max + pad_min) * 0.5 - centre) / size
		var radii := pad_size / (size * 2.0)
		pads.append(Vector4(pad_centre.x, pad_centre.y, radii.x, radii.y))
	var centre_in_frame := centre.rotated(rotation)
	return {"size": size, "offset": Vector3(centre_in_frame.y, bottom, -centre_in_frame.x),
		"forward": Vector3(sin(rotation), 0.0, -cos(rotation)), "kind": &"sole", "outline": outline,
		"pads": pads}

static func build_tail(mesh: MeshInstance3D) -> Dictionary:
	if not is_instance_valid(mesh) or mesh.mesh == null or mesh.skin != null:
		return {}
	if mesh.mesh.has_meta(TAIL_CACHE):
		return mesh.mesh.get_meta(TAIL_CACHE)
	var vertices := _resident_vertices(mesh)
	if vertices.size() < 3:
		return {}
	var lower := Vector3.INF
	var upper := -Vector3.INF
	var minimums := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var maximums := minimums.duplicate()
	var anchors := PackedVector3Array()
	var stride := maxi(1, ceili(float(vertices.size()) / float(MAX_RIGID_POINTS)))
	var sample_stride := maxi(1, ceili(float(vertices.size()) / float(MAX_TAIL_POINTS)))
	for index in range(0, vertices.size(), stride):
		var point := vertices[index]
		if not point.is_finite():
			continue
		if index % sample_stride < stride and anchors.size() < MAX_TAIL_POINTS:
			anchors.append(point)
		for axis in 3:
			if point[axis] < lower[axis]:
				lower[axis] = point[axis]
				minimums[axis] = point
			if point[axis] > upper[axis]:
				upper[axis] = point[axis]
				maximums[axis] = point
	var dimensions := upper - lower
	var length := maxf(dimensions.x, dimensions.z)
	var width := minf(dimensions.x, dimensions.z)
	if not dimensions.is_finite() or length < 0.03 or width < 0.005:
		return {}
	anchors.append_array(minimums)
	anchors.append_array(maximums)
	var z_aligned := dimensions.z > dimensions.x
	var forward := Vector3.BACK if z_aligned else Vector3.RIGHT
	var lateral := Vector3.RIGHT if z_aligned else Vector3.FORWARD
	var axis := 2 if z_aligned else 0
	if absf(lower[axis]) > absf(upper[axis]):
		forward = -forward
	var profile := {"kind": &"tail", "points": anchors, "forward": forward, "lateral": lateral,
		"size": Vector2(clampf(minf(length, width * 2.5), 0.05, 0.75), clampf(width, 0.02, 0.48))}
	mesh.mesh.set_meta(TAIL_CACHE, profile)
	return profile

static func tail_probe(profile: Dictionary, pose: Transform3D, body_invisible: bool) -> Vector3:
	if not body_invisible or profile.is_empty() or not pose.is_finite():
		return Vector3.INF
	var lowest := Vector3.INF
	for candidate: Vector3 in profile.get("points", PackedVector3Array()):
		var point := pose * candidate
		if point.is_finite() and point.y < lowest.y:
			lowest = point
	return lowest

static func tail_contact(profile: Dictionary, pose: Transform3D, ground_point: Vector3,
		ground_normal: Vector3, body_invisible: bool) -> Dictionary:
	if not body_invisible or not ground_point.is_finite() or not ground_normal.is_finite():
		return {}
	var normal := Vector3.UP if ground_normal.is_zero_approx() else ground_normal.normalized()
	if normal.y <= 0.45:
		return {}
	var point := tail_probe(profile, pose, body_invisible)
	var gap := point - ground_point
	if (not gap.is_finite() or gap.y > TAIL_MAX_GAP or gap.y < -TAIL_MAX_SINK
			or Vector2(gap.x, gap.z).length_squared() > 0.0225):
		return {}
	var along: Vector3 = pose.basis * profile.forward
	var across: Vector3 = pose.basis * profile.lateral
	var tangent := along.slide(normal)
	if tangent.length_squared() < 0.0001:
		tangent = across.slide(normal)
	var heading := Vector2(tangent.x, tangent.z).normalized()
	if heading.is_zero_approx():
		return {}
	var scale := Vector2(along.length(), across.length())
	return {"position": ground_point, "heading": heading, "size": profile.size * scale, "kind": &"tail"}
