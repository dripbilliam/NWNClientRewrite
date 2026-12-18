extends RefCounted
const Depth = preload("res://tools/custom-renderer/terrain_depth.gd")
## One world-aligned depth map per immutable terrain scene and sun direction.
## The caller owns all RIDs and releases them after the last draw.
const RESOLUTION := 2048
const INITIAL_DIRECTION := Vector3(-0.55, 0.85, 0.33)
const DEPTH_FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D bitmap;
layout(location=0) in vec2 texcoord;
layout(location=2) in float opacity;
void main() {
    if (texture(bitmap, texcoord).a * opacity < 0.035) discard;
}
"""

var framebuffer: RID
var pipeline: RID
var binding: RID
var light_rows := PackedByteArray()
var redraws := 0
var valid := false

func setup(rd: RenderingDevice, own: Callable, scene_shader: RID, depth_shader: RID,
		layout: int, bounds: AABB) -> bool:
	var target := Depth.new()
	if not target.setup(rd, own, scene_shader, depth_shader, layout, RESOLUTION, 1):
		return false
	framebuffer = target.framebuffers[0]
	pipeline = target.pipeline
	binding = target.binding
	set_light(bounds, INITIAL_DIRECTION)
	return true

func set_light(bounds: AABB, to_sun: Vector3) -> void:
	var forward := -to_sun.normalized()
	var up := Vector3.RIGHT if absf(forward.y) > 0.99 else Vector3.UP
	var right := forward.cross(up).normalized()
	var down := forward.cross(right)
	var center := bounds.get_center()
	# Tight independent axis extents in light space, with a small filter margin.
	right *= 1.98 / maxf(right.abs().dot(bounds.size), 0.001)
	down *= 1.98 / maxf(down.abs().dot(bounds.size), 0.001)
	forward *= 0.98 / maxf(forward.abs().dot(bounds.size), 0.001)
	var rows := PackedFloat32Array([
		right.x, right.y, right.z, -right.dot(center),
		down.x, down.y, down.z, -down.dot(center),
		forward.x, forward.y, forward.z, 0.5 - forward.dot(center)]).to_byte_array()
	if rows != light_rows:
		light_rows = rows
		valid = false
