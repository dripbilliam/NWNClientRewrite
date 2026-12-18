extends RefCounted
## Direct illumination of ordinary BaseMaterial3D surfaces. Scene energy
## omits Godot's light-side factor of pi, cancelling the BRDF divisor.
const SOURCE := """
layout(set=6,binding=2) uniform sampler2D ggx_energy;

vec3 display_rgb(vec3 linear) {
    return mix(1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
            12.92 * linear, lessThan(linear, vec3(0.0031308)));
}

struct BaseSurface {
    vec3 n, v, diffuse, f0, compensation;
    float nv, roughness, metal, specular;
};
BaseSurface base_surface(vec3 albedo) {
    BaseSurface s;
    s.n = normalize(world_normal);
    s.v = normalize(eye.xyz - world_position);
    s.nv = clamp(dot(s.n, s.v), 0.0001, 1.0);
    s.roughness = ambient_response.x;
    s.metal = ambient_response.y;
    s.specular = ambient_response.z;
    s.diffuse = albedo * (1.0 - s.metal);
    s.f0 = mix(vec3(0.16 * s.specular * s.specular), albedo, s.metal);
    float energy = textureLod(ggx_energy, vec2(s.nv, s.roughness), 0.0).r;
    s.compensation = 1.0 + s.f0 * (1.0 / max(energy, 1e-6) - 1.0);
    return s;
}

vec3 base_direct(BaseSurface s, vec3 l) {
    float nl = dot(s.n, l);
    float cosine = max(nl, 0.0);
    vec3 half_sum = s.v + l;
    vec3 h = half_sum * inversesqrt(max(dot(half_sum, half_sum), 1e-8));
    float lh = clamp(dot(l, h), 0.0, 1.0);
    // In this model the two quality bits hold the diffuse mode.
    float diffuse = cosine;
    if (self_light.w == 0.0) {
        float grazing = 2.0 * lh * lh * s.roughness - 0.5;
        diffuse *= (1.0 + grazing * fresnel(s.nv, 2.0)) * (1.0 + grazing * fresnel(cosine, 2.0));
    } else if (self_light.w == 2.0) {
        float wrap = 1.0 + s.roughness;
        diffuse = max(0.0, nl + s.roughness) / (wrap * wrap);
    } else if (self_light.w == 3.0) {
        diffuse = smoothstep(-s.roughness, max(0.01, s.roughness), nl);
    }
    if (s.specular == -2.0 && s.roughness > 0.0) {
        float mid = (1.0 - s.roughness) * (1.0 - s.roughness);
        float edge = max(0.5 * s.roughness, 1e-6);
        diffuse += 3.14159265 * mid * smoothstep(mid - edge, mid + edge, dot(reflect(-l, s.n), s.v));
    }
    vec3 result = s.diffuse * diffuse;
    if (s.specular < 0.0 || cosine <= 0.0 || s.roughness <= 0.0) return result;
    float nh = clamp(dot(s.n, h), 0.0, 1.0);
    float a = s.roughness * s.roughness;
    float k = a / max(1.0 - nh * nh + nh * nh * a * a, 1e-10);
    float visibility = 0.5 / mix(2.0 * cosine * s.nv, cosine + s.nv, a);
    float f90 = clamp(dot(s.f0, vec3(16.5)), s.metal, 1.0);
    vec3 f = mix(s.f0, vec3(f90), fresnel(lh, 2.0));
    return result + s.compensation * f * (cosine * k * k * visibility);
}
"""

# Integrate the GGX single-scatter energy once per render target, only
# if ordinary lit materials actually enter the view. Each invocation
# uses the same 1024 Hammersley directions as the reference DFG table.
const INTEGRATE := """#version 450
layout(local_size_x=8, local_size_y=8) in;
layout(r32f, set=0, binding=0) uniform writeonly image2D energy;
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    vec2 uv = (vec2(p) + 0.5) / vec2(imageSize(energy));
    float nv = uv.x;
    float vx = sqrt(1.0 - nv * nv);
    float alpha = uv.y * uv.y;
    float k = alpha * 0.5;
    float view_factor = 1.0 / mix(nv, 1.0, k);
    float sum = 0.0;
    for (uint i = 0u; i < 1024u; ++i) {
        float u = float(bitfieldReverse(i)) * exp2(-32.0);
        float nh = sqrt((1.0 - u) / (1.0 - u + u * alpha * alpha));
        float hx = sqrt(max(0.0, 1.0 - nh * nh)) * sin(float(i) * (6.28318530718 / 1024.0));
        float vh = nv * nh + vx * hx;
        float nl = max(0.0, 2.0 * vh * nh - nv);
        sum += view_factor * (nl / mix(nl, 1.0, k)) * max(vh, 0.0) / nh;
    }
    imageStore(energy, p, vec4(sum / 1024.0));
}
"""

var texture: RID
var _integrated := false

func prepare(rd: RenderingDevice, needed: bool, own: Callable) -> String:
	if not texture.is_valid():
		var format := RDTextureFormat.new()
		format.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
		format.width = 128
		format.height = 128
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		texture = own.call(rd.texture_create(format, RDTextureView.new()))
		if not texture.is_valid():
			return "Cannot allocate GGX energy texture"
	if not needed or _integrated:
		return ""
	var source := RDShaderSource.new()
	source.source_compute = INTEGRATE
	var code := rd.shader_compile_spirv_from_source(source)
	var error := code.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
	if not error.is_empty():
		return error
	var shader: RID = own.call(rd.shader_create_from_spirv(code))
	if not shader.is_valid():
		return "Cannot create GGX integration shader"
	var pipeline: RID = own.call(rd.compute_pipeline_create(shader))
	var image := RDUniform.new()
	image.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	image.binding = 0
	image.add_id(texture)
	var binding: RID = own.call(rd.uniform_set_create([image], shader, 0))
	if not pipeline.is_valid() or not binding.is_valid():
		return "Cannot bind GGX integration shader"
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, pipeline)
	rd.compute_list_bind_uniform_set(list, binding, 0)
	rd.compute_list_dispatch(list, 16, 16, 1)
	rd.compute_list_end()
	_integrated = true
	return ""
