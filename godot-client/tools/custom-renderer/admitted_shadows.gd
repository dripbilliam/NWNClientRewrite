extends RefCounted
## The custom render thread owns both arrays. Slots belong to lights within
## one scene generation. The camera never participates in shadow invalidation.
const Slots = preload("res://tools/custom-renderer/shadow_slots.gd")
const Depth = preload("res://tools/custom-renderer/terrain_depth.gd")
const Points = preload("res://tools/custom-renderer/terrain_points.gd")
# Both passes use the same threshold and comparison from the response
# table. Ordinary native cutouts test texture alpha before instance fade.
const COVERAGE := """
layout(set=0,binding=0) uniform sampler2D albedo;
layout(set=0,binding=1) uniform sampler2D albedo_srgb;
layout(location=9) flat in vec3 coverage;
vec4 sample_albedo() {
    return coverage.z > 0.5 ? texture(albedo_srgb, texcoord) : texture(albedo, texcoord);
}
bool rejected(float texel, float opacity) {
    if (coverage.y == 1.0) return texel < coverage.x;
    float effective = coverage.y == 3.0 ? opacity : texel * opacity;
    return coverage.y == 0.0 ? effective < coverage.x : effective <= coverage.x;
}
"""
const FRAGMENT := """#version 450
layout(location=0) in vec2 texcoord;
layout(location=1) in vec4 tint;
layout(location=2) flat in uint alpha_mode;
""" + COVERAGE + """
void main() {
    if (alpha_mode == 2u && rejected(sample_albedo().a, tint.a)) discard;
}
"""
const SAMPLE := """
layout(set=4,binding=0) uniform sampler2DArrayShadow static_depth;
layout(set=5,binding=0) uniform sampler2DArrayShadow moving_depth;
float visibility(uint slot, vec3 v, float radius, float cosine) {
    if (slot == 0u) return 1.0;
    vec3 a = abs(v);
    float z = max(max(a.x, a.y), a.z);
    float near_z = min(0.08, 0.01 * radius);
    if (z <= near_z) return 1.0;
    int face;
    vec2 xy;
    if (z == a.x) {
        face = v.x > 0.0 ? 0 : 1;
        xy = vec2(-sign(v.x) * v.z, v.y);
    } else if (z == a.y) {
        face = v.y > 0.0 ? 2 : 3;
        xy = vec2(v.x, -sign(v.y) * v.z);
    } else {
        face = v.z > 0.0 ? 4 : 5;
        xy = vec2(sign(v.z) * v.x, v.y);
    }
    float texel = 2.0 * z / float(textureSize(moving_depth, 0).x);
    float depth = max(near_z, z - texel * mix(2.5, 0.45, clamp(cosine, 0.0, 1.0)));
    float reference = radius * (depth - near_z) / ((radius - near_z) * depth);
    vec4 uv = vec4(0.5 + 0.5 * xy / z, float(6 * (int(slot) - 1) + face), reference);
    return min(texture(static_depth, uv), texture(moving_depth, uv));
}
"""

const Solid = preload("res://tools/custom-renderer/admitted_solid_shadows.gd")
const Commands = preload("res://tools/custom-renderer/admitted_commands.gd")
var solid := Solid.new()
var slots := Slots.new()
var scenery := Depth.new()
var actors := Depth.new()
var _faces: Array[Array] = []
var _pose_check := 0
var _culling := true
var _poses := PackedByteArray()
var _views: Array[PackedByteArray] = []
var matrix_builds := 0

func setup(rd: RenderingDevice, own: Callable, shader: RID, vertex: String, layout: int) -> String:
	var source := RDShaderSource.new()
	source.source_vertex = vertex
	source.source_fragment = FRAGMENT
	var code := rd.shader_compile_spirv_from_source(source)
	for stage in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := code.get_stage_compile_error(stage)
		if not error.is_empty():
			return error
	var depth: RID = own.call(rd.shader_create_from_spirv(code))
	if not depth.is_valid() or not scenery.setup(rd, own, shader, depth, layout, 512, 24, 4) \
			or not actors.setup(rd, own, shader, depth, layout, 256, 24, 5):
		return "Cannot create split point shadow maps"
	_views.resize(Slots.CAPACITY * 6)
	_faces.resize(_views.size())
	return solid.setup(rd, own, actors.framebuffers[0])

func _matrix(slot: int, face: int) -> PackedByteArray:
	var right: Vector3 = Points.RIGHT[face]
	var down: Vector3 = Points.DOWN[face]
	var camera := Transform3D(Basis(right, -down, -right.cross(down)), slots.positions[slot])
	var radius := slots.radii[slot]
	var clip := Projection.create_perspective(90, 1, minf(0.08, radius * 0.01), radius) * Projection(camera.inverse())
	var params := PackedFloat32Array()
	for column in [clip.x, clip.y, clip.z, clip.w]:
		params.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	params.resize(20)
	return params.to_byte_array()

# Test the current pose of each rigid group and skinned mesh against the
# lamp views. A missing bound submits the group to all faces.
func _lists(slot: int, bounds: Dictionary, casters: Dictionary) -> Array:
	var lists := [[], [], [], [], [], []]
	var origin := slots.positions[slot]
	var radius := slots.radii[slot]
	for owner in casters:
		if not bounds.has(owner):
			for list in lists:
				list.append(casters[owner])
			continue
		var box: AABB = bounds[owner]
		if origin.distance_squared_to(origin.clamp(box.position, box.end)) > radius * radius:
			continue
		var v := box.get_center() - origin
		var h := box.size * 0.5
		var side := v.abs() - h
		for axis in 3:
			var edge := maxf(0, maxf(side[(axis + 1) % 3], side[(axis + 2) % 3])) - 0.001
			if v[axis] + h[axis] >= edge:
				lists[axis * 2].append(casters[owner])
			if h[axis] - v[axis] >= edge:
				lists[axis * 2 + 1].append(casters[owner])
	return lists

# Like Alloy's union of current and departed caster faces, membership is
# tested on both sides of the update. A changed group, even for the same
# owner, also invalidates the face. Equal group lists can still have new
# poses. Compare each resident group's bytes at most once across all lamps.
func _changed(layer: int, groups: Array, previous: PackedByteArray) -> bool:
	if _faces[layer] != groups:
		return true
	for group: Commands.Group in groups:
		if group.pose_check != _pose_check:
			group.pose_check = _pose_check
			group.pose_changed = previous.slice(group.pose_begin, group.pose_end) != _poses.slice(group.pose_begin, group.pose_end)
		if group.pose_changed:
			return true
	return false

func render(frame: Dictionary, selection: Dictionary, streams: Array, draw: Callable) -> bool:
	var static_changed: bool = streams[0].commands.shadow_changed or streams[1].commands.shadow_changed
	var movers_changed: bool = streams[2].commands.shadow_changed
	var jobs := []
	var previous := _poses
	_pose_check += 1
	if frame.updates.has(2):
		var update: Dictionary = frame.updates[2]
		movers_changed = movers_changed or update.poses != _poses
		_poses = update.poses
	if frame.cull != _culling:
		movers_changed = true
		_culling = frame.cull
	var static_faces := 0
	var actor_faces := 0
	var retained := 0
	var static_draws := 0
	var actor_draws := 0
	var fixed_groups := [streams[0].commands.shadow.get(0), streams[1].commands.shadow.get(0)]
	for slot: int in selection.active:
		var refresh: bool = (selection.dirty & (1 << slot)) != 0
		if not refresh and not static_changed and not movers_changed:
			continue
		var lists := _lists(slot, frame.bounds, streams[2].commands.shadow) if refresh or movers_changed else []

		for face in 6:
			var layer := slot * 6 + face
			var fixed: bool = refresh or static_changed
			var moving: bool = refresh or (movers_changed and _changed(layer, lists[face], previous))
			if movers_changed and not moving and not lists[face].is_empty():
				retained += 1
			if not fixed and not moving:
				continue
			# Slot acquisition, position and radius are the only inputs
			# that can change the first 64 bytes. The batch suffix is
			# per-draw scratch, written on this same render thread.
			if refresh:
				_views[layer] = _matrix(slot, face)
				matrix_builds += 1
			var params := _views[layer]
			if fixed:
				static_draws += int(draw.call(scenery.framebuffers[layer], scenery.pipeline, params,
					fixed_groups, Vector2i.ZERO, true))
				static_faces += 1
			if moving:
				# Clear previously occupied slices even after the last caster left.
				jobs.append([layer, params, lists[face], solid.gather(lists[face])])
				_faces[layer] = lists[face]
				actor_faces += 1
	# Publish all dirty faces together before recording any of their draws.
	if not solid.publish():
		return false
	for job: Array in jobs:
		actor_draws += int(draw.call(actors.framebuffers[job[0]], actors.pipeline, job[1], job[2], job[3]))
	if static_faces or actor_faces or retained or frame.has("tag"):
		frame.report_faces.call_deferred(static_faces, actor_faces, selection.causes, Vector2i(static_draws, actor_draws), retained)
	return true
