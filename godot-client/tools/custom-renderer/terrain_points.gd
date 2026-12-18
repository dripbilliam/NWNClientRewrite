extends RefCounted
## Four test lamps over the loaded terrain. Each owns six consecutive depth
## slices. Camera changes never invalidate a lamp's world-space depth.
const Depth = preload("res://tools/custom-renderer/terrain_depth.gd")
const COUNT := 4
const FACES := 6
const RESOLUTION := 512
const NEAR := 0.08
const RIGHT := [Vector3.FORWARD, Vector3.BACK, Vector3.RIGHT, Vector3.RIGHT, Vector3.RIGHT, Vector3.LEFT]
const DOWN := [Vector3.UP, Vector3.UP, Vector3.FORWARD, Vector3.BACK, Vector3.UP, Vector3.UP]
const OFFSETS := [Vector2(-0.13, 0.12), Vector2(0.14, 0.09), Vector2(-0.14, -0.09), Vector2(0.11, -0.13)]
const LIGHTING := """
layout(set=2,binding=0) uniform sampler2DArrayShadow lamp_depth;
layout(location=3) in vec3 world_position;
layout(location=4) in vec3 world_normal;
layout(push_constant, std430) uniform Camera {
    vec4 right;
    vec4 down;
    vec4 forward;
    vec4 material;
    vec4 lamps[4];
} camera;

float shadow_visibility(int lamp, vec3 v, float radius, float facing) {
    // Match RIGHT, DOWN and cross(RIGHT, DOWN) in the depth pass.
    vec3 a = abs(v);
    float z = max(max(a.x, a.y), a.z);
    if (z <= LAMP_NEAR) return 1.0;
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
    float texel = 2.0 * z / float(textureSize(lamp_depth, 0).x);
    float depth = max(LAMP_NEAR, z - texel * mix(2.5, 0.45, facing));
    float ref_z = radius * (depth - LAMP_NEAR) / ((radius - LAMP_NEAR) * depth);
    return texture(lamp_depth, vec4(0.5 + 0.5 * xy / z, float(6 * lamp + face), ref_z));
}

vec3 point_lighting() {
    vec3 total = vec3(0.0);
    vec3 normal = normalize(world_normal);
    for (int i = 0; i < 4; ++i) {
        vec3 v = world_position - camera.lamps[i].xyz;
        float radius = camera.lamps[i].w;
        float d = length(v);
        if (d >= radius || d < 0.0001) continue;
        float facing = clamp(dot(normal, -v / d), 0.0, 1.0);
        if (facing <= 0.0) continue;
        float visible = shadow_visibility(i, v, radius, facing);
        float attenuation = 1.0 - d / radius;
        // Checks can disable one shadow without removing its light.
        float strength = camera.material.w == float(i + 1) ? 0.0 : camera.material.z;
        float amount = facing * attenuation * attenuation * mix(1.0, visible, strength);
        total += amount * vec3(2.35, 1.57, 0.83);
    }
    return total;
}
"""
var target := Depth.new()
var positions: Array[Vector3] = []
var radius := 0.0
var dirty := (1 << COUNT) - 1
var faces_drawn := 0
var light_rows := PackedByteArray()
var first_origin: Vector3

func place_lamps(bounds: AABB) -> void:
	positions.clear()
	dirty = (1 << COUNT) - 1
	var extent := minf(bounds.size.x, bounds.size.z)
	radius = clampf(0.27 * extent, 6.0, 26.0)
	for offset: Vector2 in OFFSETS:
		var p := bounds.get_center()
		p.x += extent * offset.x
		p.z += extent * offset.y
		p.y += 2.0
		positions.append(p)
	first_origin = positions[0]
	_pack()

func setup(rd: RenderingDevice, own: Callable, shader: RID, depth_shader: RID, layout: int, bounds: AABB) -> bool:
	place_lamps(bounds)
	return target.setup(rd, own, shader, depth_shader, layout, RESOLUTION, COUNT * FACES)

func _pack() -> void:
	var data := PackedFloat32Array()
	for p in positions:
		data.append_array(PackedFloat32Array([p.x, p.y, p.z, radius]))
	light_rows = data.to_byte_array()

func move_first(distance: float) -> void:
	var p := first_origin + Vector3.RIGHT * distance
	if p != positions[0]:
		positions[0] = p
		dirty |= 1
		_pack()

func update_depth(draw_face: Callable, force: bool) -> void:
	for i in COUNT:
		if not force and (dirty & (1 << i)) == 0:
			continue
		var p := positions[i]
		for face in FACES:
			var r: Vector3 = RIGHT[face]
			var d: Vector3 = DOWN[face]
			var rows := PackedFloat32Array([
				p.x, p.y, p.z, radius, r.x, r.y, r.z, NEAR,
				d.x, d.y, d.z, 0.0, 1.0, 0.0, 0.0, 0.0]).to_byte_array()
			draw_face.call(target.framebuffers[i * FACES + face], target.pipeline, rows)
			faces_drawn += 1
	dirty = 0
