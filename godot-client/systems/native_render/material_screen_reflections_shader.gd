extends RefCounted

# Screen-space reflection stages for the Forward+ normal/roughness prepass.
# The trace produces UV, GGX PDF and reciprocal origin depth. Only the resolve
# reads color. A separate signed delta lets misses keep the original image.
const PYRAMID := """#version 450
layout(local_size_x=8, local_size_y=8) in;
layout(set=0, binding=0) uniform sampler2D source_depth;
layout(set=0, binding=1) uniform sampler2D source_color;
layout(set=0, binding=2, r32f) writeonly uniform image2D depth_level;
layout(set=0, binding=3, rgba16f) writeonly uniform image2D color_level;
layout(push_constant, std430) uniform Level { vec4 settings; } level;
void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(depth_level);
	if (any(greaterThanEqual(pixel, size))) return;
	ivec2 input_size = textureSize(source_depth, 0);
	ivec2 first = pixel * 2;
	ivec2 last = min(first + 2, input_size);
	// An odd-sized final row or column belongs in the last cell.
	if (pixel.x == size.x - 1) last.x = input_size.x;
	if (pixel.y == size.y - 1) last.y = input_size.y;
	float closest = 0.0;
	vec3 sum = vec3(0.0);
	float count = 0.0;
	for (int y = first.y; y < last.y; ++y) {
		for (int x = first.x; x < last.x; ++x) {
			ivec2 uv = ivec2(x, y);
			closest = max(closest, texelFetch(source_depth, uv, 0).r);
			vec3 radiance = clamp(texelFetch(source_color, uv, 0).rgb, vec3(0.0), vec3(16.0));
			sum += level.settings.x == 1.0 ? radiance : pow(radiance, vec3(level.settings.x));
			count += 1.0;
		}
	}
	imageStore(depth_level, pixel, vec4(closest));
	imageStore(color_level, pixel, vec4(sum / max(count, 1.0), 1.0));
}
"""

const COMMON := """
layout(set=0, binding=0) uniform sampler2D scene_depth;
layout(set=0, binding=1) uniform sampler2D surface_record;
layout(set=0, binding=2, std140) uniform Frame {
	mat4 projection;
	mat4 inverse_projection;
	mat4 camera;
	mat4 previous_view_projection;
	vec4 depth_terms; // inverse-depth slope and offset, near, noise phase
	vec4 quality; // block width, trace limit, surface transfer exponent, history ready
	vec4 probe; // origin, ready
} frame;

const float PI = 3.141592653589793;
const float ROUGHNESS_CAP = 0.72;

float inverse_depth(float depth) {
	return depth * frame.depth_terms.x + frame.depth_terms.y;
}

ivec2 scene_limit() {
	return textureSize(scene_depth, 0) - 1;
}

vec3 view_position(vec2 uv, float depth) {
	vec4 point = frame.inverse_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return point.xyz / point.w;
}

vec3 normal_at(ivec2 pixel) {
	return normalize(texelFetch(surface_record, pixel, 0).xyz * 2.0 - 1.0);
}

bool receiver(ivec2 pixel, out float depth, out float perceptual, out float response) {
	depth = texelFetch(scene_depth, pixel, 0).r;
	vec4 record = texelFetch(surface_record, pixel, 0);
	// Forward+ stores static and dynamic roughness on opposite sides of alpha.
	// Native reflective materials publish a dedicated band with 8 roughness
	// bins and 3 specular response classes. Other draws leave it untouched.
	int packed = int(round(min(record.a, 1.0 - record.a) * 255.0)) - 4;
	perceptual = float(packed / 3) / 7.0;
	response = float(packed % 3);
	return depth > 0.000001 && packed >= 0 && packed < 24 && perceptual < ROUGHNESS_CAP;
}

float ggx(float no_h, float alpha) {
	float a2 = alpha * alpha;
	float denominator = no_h * no_h * (a2 - 1.0) + 1.0;
	return a2 / max(PI * denominator * denominator, 1e-9);
}

vec2 sample_sequence(ivec2 pixel) {
	float scramble = fract(dot(vec2(pixel), vec2(0.06711056, 0.00583715)));
	return fract(vec2(scramble, fract(52.9829189 * scramble))
		+ vec2(0.754877667, 0.569840291) * frame.depth_terms.w);
}
"""

const TRACE := "#version 450\n" + COMMON + """
layout(local_size_x=8, local_size_y=8) in;
layout(set=0, binding=3) uniform sampler2D depth_pyramid;
layout(set=0, binding=4, rgba16f) writeonly uniform image2D ray_hits;

// The ray's 1/w is linear in projected space. Walk cells that are wholly
// in front of their closest surface, then refine overlap to a real pixel.
bool trace(vec3 origin, vec3 ray, float roughness, out vec2 hit) {
	float distance_limit = ray.z > 0.0
		? min(60.0, (-frame.depth_terms.z * 1.01 - origin.z) / ray.z) : 60.0;
	if (distance_limit <= 0.0) return false;
	vec4 start = frame.projection * vec4(origin, 1.0);
	vec4 end = frame.projection * vec4(origin + distance_limit * ray, 1.0);
	vec2 size = vec2(textureSize(scene_depth, 0));
	float initial_depth = 1.0 / start.w;
	float final_depth = 1.0 / end.w;
	vec2 begin = (start.xy * initial_depth * 0.5 + 0.5) * size;
	vec2 travel = (end.xy * final_depth * 0.5 + 0.5) * size - begin;
	bvec2 moving = greaterThan(abs(travel), vec2(0.0001));
	vec2 reciprocal = 1.0 / mix(vec2(1.0), travel, moving);
	vec2 step_side = step(0.0, travel);
	vec2 stop = mix(vec2(1.0), (mix(vec2(0.0), size, step_side) - begin) * reciprocal, moving);
	float stop_at = clamp(min(stop.x, stop.y), 0.0, 1.0);
	float pixels = max(abs(travel.x), abs(travel.y));
	if (pixels * stop_at < 1.0) return false;
	float epsilon = 0.01 / pixels;
	vec2 exit_cell = mix(vec2(1e30), (floor(begin) + step_side - begin) * reciprocal, moving);
	float along = max(0.0, min(exit_cell.x, exit_cell.y)) + epsilon;
	int top = min(textureQueryLevels(depth_pyramid), 6);
	int mip = min(top, roughness > 0.28 ? 2 : 1);
	int budget = int(round(mix(frame.quality.y, min(frame.quality.y, 40.0), smoothstep(0.15, 0.50, roughness))));
	for (int visit = 0; visit < budget && along < stop_at; ++visit) {
		float width = float(1 << mip);
		vec2 cell = floor((begin + travel * along) / width);
		exit_cell = mix(vec2(1e30), ((cell + step_side) * width - begin) * reciprocal, moving);
		float leave = min(min(exit_cell.x, exit_cell.y), stop_at);
		ivec2 pixel = clamp(ivec2(cell), ivec2(0), scene_limit());
		float surface_depth;
		if (mip == 0) {
			surface_depth = texelFetch(scene_depth, pixel, 0).r;
		} else {
			ivec2 bounds = textureSize(depth_pyramid, mip - 1) - 1;
			surface_depth = texelFetch(depth_pyramid, clamp(ivec2(cell), ivec2(0), bounds), mip - 1).r;
		}
		float closest = inverse_depth(surface_depth);
		float start_depth = mix(initial_depth, final_depth, along);
		float finish_depth = mix(initial_depth, final_depth, leave);
		if (surface_depth <= 0.000001 || min(start_depth, finish_depth) > closest) {
			along = leave + epsilon;
			mip = min(mip + 1, top);
			continue;
		}
		if (start_depth > closest && abs(final_depth - initial_depth) > 1e-9) {
			along = clamp((closest - initial_depth) / (final_depth - initial_depth), along, leave);
		}
		if (mip > 0) {
			mip--;
			continue;
		}
		float distance_at = 1.0 / mix(initial_depth, final_depth, along);
		float separation = distance_at - 1.0 / closest;
		if (separation > -0.004 && separation < max(0.15, 0.015 * distance_at)
			&& dot(normal_at(pixel), ray) < 0.0) {
			hit = (begin + travel * along) / size;
			return true;
		}
		along = leave + epsilon;
	}
	return false;
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, imageSize(ray_hits)))) return;
	int block = int(frame.quality.x);
	int cells = block * block;
	vec2 sequence = sample_sequence(pixel);
	int first = int(sequence.x * float(cells));
	ivec2 origin_pixel = ivec2(-1);
	float depth, perceptual, response;
	for (int i = 0; i < cells; ++i) {
		int cell = (first + i) % cells;
		ivec2 candidate = min(pixel * block + ivec2(cell % block, cell / block), scene_limit());
		if (receiver(candidate, depth, perceptual, response)) {
			origin_pixel = candidate;
			break;
		}
	}
	vec4 result = vec4(0.0);
	if (origin_pixel.x >= 0) {
		vec2 size = vec2(textureSize(scene_depth, 0));
		vec3 point = view_position((vec2(origin_pixel) + 0.5) / size, depth);
		vec3 n = normal_at(origin_pixel);
		vec3 v = -normalize(point);
		float alpha = max(perceptual * perceptual, 0.02);
		float draw = sequence.y * 0.55;
		float phi = 2.0 * PI * fract(sequence.x * float(cells));
		float cosine = sqrt((1.0 - draw) / (1.0 + (alpha * alpha - 1.0) * draw));
		float sine = sqrt(max(1.0 - cosine * cosine, 0.0));
		vec3 tangent = normalize(cross(abs(n.z) < 0.999 ? vec3(0,0,1) : vec3(1,0,0), n));
		vec3 half_angle = tangent * (sine * cos(phi)) + cross(n, tangent) * (sine * sin(phi)) + n * cosine;
		vec3 ray = reflect(-v, half_angle);
		if (dot(ray, n) <= 0.0) { half_angle = n; ray = reflect(-v, n); }
		float no_h = max(dot(n, half_angle), 1e-4);
		float pdf = ggx(no_h, alpha) * no_h / (4.0 * max(dot(v, half_angle), 1e-4));
		vec2 hit;
		result.w = inverse_depth(depth);
		if (trace(point + n * 0.035, ray, perceptual, hit))
			result.xyz = vec3(hit, min(pdf, 32000.0));
	}
	if (any(isnan(result)) || any(isinf(result))) result = vec4(0.0);
	imageStore(ray_hits, pixel, result);
}
"""

const RESOLVE := "#version 450\n" + COMMON + """
layout(local_size_x=8, local_size_y=8) in;
layout(set=0, binding=3) uniform sampler2D ray_hits;
layout(set=0, binding=4) uniform sampler2D color_pyramid;
layout(set=0, binding=5) uniform sampler2D source_color;
layout(set=0, binding=6) uniform sampler2D history;
layout(set=0, binding=7) uniform samplerCube probe_cube;
layout(set=0, binding=8, rgba16f) writeonly uniform image2D correction;

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
const ivec2 NEIGHBORS[4] = ivec2[4](ivec2(0), ivec2(1,0), ivec2(-1,1), ivec2(0,-1));

vec3 probe_radiance(vec3 relative, vec3 ray, float lod) {
	vec3 lookup = ray;
	float along = -dot(relative, ray);
	float radius_squared = dot(relative, relative);
	for (int i = 0; i < 2; ++i) {
		float reciprocal_depth = textureLod(probe_cube, lookup, lod).a;
		if (reciprocal_depth <= 0.0001) break;
		float depth = 1.0 / reciprocal_depth;
		float travel = along + sqrt(max(along * along - radius_squared + depth * depth, 0.0));
		vec3 corrected = relative + ray * travel;
		if (dot(corrected, corrected) <= 1e-8) break;
		lookup = corrected;
	}
	return textureLod(probe_cube, lookup, lod).rgb;
}

float depth_at(ivec2 pixel) {
	return inverse_depth(texelFetch(scene_depth, clamp(pixel, ivec2(0), scene_limit()), 0).r);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 extent = imageSize(correction);
	if (any(greaterThanEqual(pixel, extent))) return;
	imageStore(correction, pixel, vec4(0.0));
	float depth, perceptual, response;
	if (frame.probe.w <= 0.0 || !receiver(pixel, depth, perceptual, response)) return;
	vec2 uv = (vec2(pixel) + 0.5) / vec2(extent);
	vec3 point = view_position(uv, depth);
	vec3 world_point = (frame.camera * vec4(point, 1.0)).xyz;
	vec3 relative = world_point - frame.probe.xyz;
	float probe_fade = 1.0 - smoothstep(12.0, 26.0, length(relative));
	if (probe_fade <= 0.0) return;
	vec3 n = normal_at(pixel);
	vec3 v = -normalize(point);
	float no_v = max(dot(n, v), 1e-4);
	float alpha = max(0.02, perceptual * perceptual);
	float k = inverse_depth(depth);
	float step_x = min(abs(k - depth_at(pixel + ivec2(1,0))), abs(k - depth_at(pixel - ivec2(1,0))));
	float step_y = min(abs(k - depth_at(pixel + ivec2(0,1))), abs(k - depth_at(pixel - ivec2(0,1))));
	ivec2 trace_limit = textureSize(ray_hits, 0) - 1;
	int block = int(frame.quality.x);
	int turn = int(4.0 * sample_sequence(pixel).x);
	vec3 radiance = vec3(0.0);
	float total_weight = 0.0, compatible = 0.0, confidence = 0.0;
	float cone = perceptual * 0.55 * no_v * sqrt(perceptual)
		* mix(clamp(no_v * 2.0, 0.0, 1.0), 1.0, sqrt(perceptual));
	for (int i = 0; i < 4; ++i) {
		ivec2 offset = NEIGHBORS[i];
		for (int rotation = 0; rotation < turn; ++rotation) offset = ivec2(-offset.y, offset.x);
		ivec2 tile = pixel / block + offset;
		if (any(lessThan(tile, ivec2(0))) || any(greaterThan(tile, trace_limit))) continue;
		vec4 hit = texelFetch(ray_hits, tile, 0);
		if (hit.w <= 0.0) continue;
		vec2 low = vec2(tile * block - pixel);
		vec2 reach = max(abs(low), abs(low + float(block - 1)));
		float gap = max(abs(k - hit.w) - dot(vec2(step_x, step_y), reach), 0.0) / max(k, 1e-6);
		float join = 1.0 - smoothstep(0.01, 0.03, gap);
		compatible += join;
		if (join <= 0.0 || hit.z <= 0.0) continue;
		ivec2 hit_pixel = clamp(ivec2(hit.xy * vec2(extent)), ivec2(0), scene_limit());
		float hit_depth = texelFetch(scene_depth, hit_pixel, 0).r;
		vec3 direction = normalize(view_position(hit.xy, hit_depth) - point);
		if (dot(n, direction) <= 0.0) continue;
		float weight = join * ggx(max(dot(n, normalize(v + direction)), 0.0), alpha) / hit.z;
		if (!(weight > 0.0) || isinf(weight)) continue;
		vec2 margin = min(hit.xy, 1.0 - hit.xy);
		float edge = smoothstep(0.0, 0.08, min(margin.x, margin.y));
		float footprint = cone * distance(hit.xy, uv) * float(max(extent.x, extent.y));
		vec3 sample_color;
		if (footprint < 2.0) {
			sample_color = pow(clamp(textureLod(source_color, hit.xy, 0.0).rgb, vec3(0.0), vec3(16.0)), vec3(frame.quality.z));
		} else {
			float lod = clamp(log2(footprint) - 1.0, 0.0, float(textureQueryLevels(color_pyramid) - 1));
			sample_color = textureLod(color_pyramid, hit.xy, lod).rgb;
		}
		radiance += sample_color / (1.0 + dot(sample_color, LUMA)) * weight;
		total_weight += weight;
		confidence += join * edge;
	}
	if (total_weight <= 0.0) return;
	vec3 hit_color = radiance / total_weight;
	hit_color /= max(1.0 - dot(hit_color, LUMA), 0.05);
	vec3 reflection = mat3(frame.camera) * reflect(-v, n);
	float lod = perceptual * float(textureQueryLevels(probe_cube) - 1);
	vec3 fallback = probe_radiance(relative, reflection, lod);
	// Forward+ has no per-pixel RGB specular MRT. An authored material's
	// quantized response class supplies the probe-correction weight.
	float reflectance = response < 0.5 ? 0.08 : response < 1.5 ? 0.25 : 0.55;
	float strength = reflectance;
	float trust = min(1.0, confidence / max(1.0, compatible)) * probe_fade
		* (1.0 - smoothstep(0.55, ROUGHNESS_CAP, perceptual));
	vec3 delta = (max(hit_color, fallback * 0.25) - fallback) * strength * trust;
	vec3 before = texelFetch(source_color, pixel, 0).rgb;
	vec3 linear = sign(before) * pow(abs(before), vec3(frame.quality.z));
	vec3 updated = max(linear + delta, vec3(0.0));
	// Store signed display-space correction so compositing can blend into
	// the real color attachment even when it is also the resolved source.
	delta = pow(updated, vec3(1.0 / frame.quality.z)) - before;
	if (frame.quality.w > 0.0) {
		vec4 previous = frame.previous_view_projection * vec4(world_point, 1.0);
		vec2 previous_uv = (previous.xy / max(previous.w, 1e-6)) * 0.5 + 0.5;
		if (previous.w > 0.0 && all(greaterThan(previous_uv, vec2(0.0))) && all(lessThan(previous_uv, vec2(1.0)))) {
			vec4 cached = textureLod(history, previous_uv, 0.0);
			if (cached.a > 0.0 && abs(previous.w * cached.a - 1.0) < 0.02) {
				vec3 slack = abs(delta) * 0.75 + vec3(0.012 * trust);
				delta = mix(delta, clamp(cached.rgb, delta - slack, delta + slack), 0.7);
			}
		}
	}
	if (any(isnan(delta)) || any(isinf(delta))) return;
	imageStore(correction, pixel, vec4(delta, k));
}
"""

const COMPOSITE_VERTEX := """#version 450
void main() {
	vec2 p = vec2(gl_VertexIndex == 2 ? 3.0 : -1.0, gl_VertexIndex == 1 ? 3.0 : -1.0);
	gl_Position = vec4(p, 0.0, 1.0);
}
"""

const COMPOSITE_FRAGMENT := """#version 450
layout(location=0) out vec4 output_color;
layout(set=0, binding=0) uniform sampler2D correction;
void main() {
	vec3 delta = texelFetch(correction, ivec2(gl_FragCoord.xy), 0).rgb;
	if (all(equal(delta, vec3(0.0)))) discard;
	output_color = vec4(delta, 0.0);
}
"""
