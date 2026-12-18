extends RefCounted
## Ordinary unmapped material terms from native_standard_light.gd. The scene
## palette owns the textures. This pass owns its sampler and descriptor set.
const LIGHTING := """
struct Lamp { vec4 position_range; vec4 rgb_ambient; vec2 curve; uvec2 identity; };
layout(set=3,binding=0,std430) readonly buffer Lighting {
    vec4 fog_color;
    vec4 fog_range;
    vec4 camera_depth;
    vec4 eye;
    vec4 camera_right;
    vec4 camera_up;
    vec4 ambient;
    vec4 sun_color;
    vec4 sun_count;
    Lamp lamps[];
};
vec2 environment_uv(vec3 n, vec3 world) {
    mat3 world_to_view = transpose(mat3(camera_right.xyz, camera_up.xyz, -camera_depth.xyz));
    vec3 normal = world_to_view * n;
    vec3 p = world_to_view * (world - eye.xyz);
    vec2 uv = normal.xy / (1.0 + abs(normal.z)) + 0.5 * p.xy / (-p.z + 0.2);
    return 0.5 * uv + vec2(0.5, 0.25);
}
"""
const SOURCE := """
layout(set=6,binding=0) uniform sampler2D environment_map;
layout(set=6,binding=1) uniform samplerCube environment_cube;

vec3 scene_radiance(vec3 n, vec3 view, float roughness) {
    vec3 sample_rgb;
    if (eye.w < 0.5) return vec3(0.0);
    if (eye.w > 1.5) {
        vec3 r = reflect(-view, n);
        sample_rgb = texture(environment_cube, vec3(r.x, -r.z, r.y)).rgb;
    } else {
        // Quality 1 interpolates vertex coordinates. Quality 2 uses the
        // corrected fragment normal. Roughness biases the footprint LOD.
        vec2 uv = self_light.w > 1.5 ? environment_uv(n, world_position) : vertex_environment_uv;
        float bias = clamp(roughness * 30.0 - 1.0, 0.0, 10.0);
        sample_rgb = texture(environment_map, uv, bias).rgb;
    }
    return sign(sample_rgb) * pow(abs(sample_rgb), vec3(2.2));
}

// In the lighting sum, response multiplies the same light as the
// environment reflection. The direct specular term is independent of it.
struct Surface {
    vec3 normal;
    vec3 view;
    float ndotv;
    float alpha;
    float env_spec;
    float quality;
    float roughness;
    float f0;
};
float fresnel(float cosine, float quality) {
    float x = 1.0 - cosine;
    float xx = x * x;
    return xx * xx * (quality > 1.5 ? x : 1.0);
}
Surface surface_terms(vec3 n, float alpha, float reflection) {
    Surface s;
    s.quality = self_light.w;
    s.roughness = mix(0.55, s.quality > 1.5 ? 0.125 : 0.175, min(2.5 * reflection, 1.0));
    s.f0 = mix(0.04, 0.98, min(8.0 * reflection, 1.0));
    s.alpha = alpha;
    s.view = normalize(eye.xyz - world_position);
    float v = dot(n, s.view);
    s.normal = v < 0.0 && s.quality > 0.5 ? normalize(n - v * s.view) : n;
    s.ndotv = max(v, 0.0);
    s.env_spec = mix(mix(s.f0, 1.0, fresnel(s.ndotv, s.quality)), s.f0, sqrt(s.roughness));
    return s;
}
float alpha_scale(float a) {
    return a < 1.0 && a > 0.001 ? 1.0 / max(a, 0.1) : 1.0;
}
float specular(Surface s, vec3 l, float ndotl) {
    float vdoth = sqrt(clamp(dot(s.view, l) * 0.5 + 0.5, 1.e-8, 1.0));
    float ndoth = clamp((ndotl + s.ndotv) * 0.5 / vdoth, 0.0, 1.0);
    float rr = s.roughness * s.roughness;
    float d = 1.0 - ndoth * ndoth * (1.0 - rr);
    float base = 0.25 * rr / (d * d);
    if (s.quality > 1.5) {
        base *= mix(s.f0, 1.0, fresnel(vdoth, s.quality));
        base /= mix(s.ndotv, 1.0, s.roughness) * mix(ndotl, 1.0, s.roughness);
    } else {
        base *= s.env_spec;
    }
    return base * alpha_scale(s.alpha);
}
void direct_light(Surface s, vec3 l, vec3 rgb, inout vec3 diffuse, inout vec3 highlight) {
    float nl = dot(s.normal, l);
    float cosine = max(nl, 0.0);
    float through = 0.0;
    if (s.quality > 1.5) {
        cosine = 2.0 * smoothstep(0.0, 2.0, mix(nl, 1.0, 0.2));
        through = max(-nl, 0.0) * (1.0 - s.alpha);
    }
    diffuse += rgb * (cosine + through);
    if (s.quality > 0.5 && cosine > 0.0)
        highlight += rgb * (cosine * specular(s, l, max(nl, 0.0)));
}
vec3 shaded_color(Surface s, vec3 texel, vec3 light, vec3 highlight) {
    if (s.quality < 0.5) {
        vec3 base = ambient_response.w > 0.5 ? texel : texel * diffuse_color;
        return base * pow(max(light + self_light.xyz, vec3(0.0)), vec3(1.0 / 2.2));
    }
    vec3 albedo_linear = sign(texel) * pow(abs(texel), vec3(2.2));
    vec3 tint_linear = albedo_linear * diffuse_color;
    float scale = min(1.0, max(max(tint_linear.r, tint_linear.g), tint_linear.b) / pow(0.5, 2.2));
    float metal = clamp(10.0 * (s.f0 - 0.04), 0.0, 1.0);
    vec3 specular_color = mix(vec3(scale), tint_linear, metal);
    vec3 reflected = scene_radiance(s.normal, s.view, s.roughness) * s.env_spec * alpha_scale(s.alpha);
    vec3 linear = albedo_linear * (light * (1.0 - s.env_spec) + self_light.xyz)
        + specular_color * (highlight + reflected * light);
    return sign(linear) * pow(abs(linear), vec3(1.0 / 2.2));
}
"""

var _sampler: RID
var _anisotropy := 0
var _flat: RID
var _cube: RID
var binding: RID

func _make_sampler(rd: RenderingDevice, level: int) -> RID:
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	# Global scene maps inherit the spatial shader's repeat policy.
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	state.use_anisotropy = level > 1
	state.anisotropy_max = float(level)
	return rd.sampler_create(state)

func refresh(rd: RenderingDevice, shader: RID, flat: Texture2D, cube: Cubemap, level: int) -> bool:
	var a := RenderingServer.texture_get_rd_texture(flat.get_rid())
	var b := RenderingServer.texture_get_rd_texture(cube.get_rid())
	if not a.is_valid() or not b.is_valid():
		return false
	if binding.is_valid() and rd.uniform_set_is_valid(binding):
		if a == _flat and b == _cube and level == _anisotropy:
			return true
		rd.free_rid(binding)
	if level != _anisotropy:
		if _sampler.is_valid():
			rd.free_rid(_sampler)
		_sampler = _make_sampler(rd, level)
		if not _sampler.is_valid():
			return false
		_anisotropy = level
	_flat = a
	_cube = b
	var uniforms: Array[RDUniform] = []
	for handle in [a, b]:
		var entry := RDUniform.new()
		entry.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		entry.binding = uniforms.size()
		entry.add_id(_sampler)
		entry.add_id(handle)
		uniforms.append(entry)
	binding = rd.uniform_set_create(uniforms, shader, 6)
	return binding.is_valid()

func release(rd: RenderingDevice) -> void:
	if binding.is_valid() and rd.uniform_set_is_valid(binding):
		rd.free_rid(binding)
	if _sampler.is_valid():
		rd.free_rid(_sampler)
	_sampler = RID()
	_anisotropy = 0
