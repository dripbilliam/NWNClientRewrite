// Indoor torch dust uses local lamp lighting and soft scene-depth intersections.
// Copyright (c) 2026 Michał Piasecki. MIT license, see native/CX-LICENSE.txt.
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

const int MOTE_LAMPS = 16;

uniform vec3 ambient;
uniform bool display_encoded;
uniform vec4 lamps[16];
uniform vec3 lamp_colors[16];
uniform vec2 lamp_attenuation[16];
uniform float dust_clock;
uniform float dust_opacity_scale = 1.0;
uniform float dust_visibility_boost = 0.0;
uniform vec4 dust_fog_color_density = vec4(0.0);
uniform vec4 dust_fog_range = vec4(0.0, 1.0, 1.0, 0.0);
uniform sampler2D dust_scene_depth : hint_depth_texture, repeat_disable, filter_nearest;

varying vec4 mote_color;
varying vec3 mote_view;
varying flat float mote_seed;
vec3 dust_lamp_diffuse(vec3 center, vec3 normal) {
	vec3 result = vec3(0.0);
	for (int index = 0; index < MOTE_LAMPS; ++index) {
		vec4 lamp = lamps[index];
		if (lamp.w <= 0.0) {
			continue;
		}
		vec3 offset = lamp.xyz - center;
		float distance_sq = dot(offset, offset);
		float range_sq = lamp.w * lamp.w;
		if (distance_sq >= range_sq) {
			continue;
		}
		float range_fraction_sq = distance_sq / range_sq;
		vec2 attenuation = lamp_attenuation[index];
		float irradiance = (1.0 - range_fraction_sq) / max(attenuation.x + attenuation.y * range_fraction_sq, 0.00001);
		float normal_dot = dot(normal, offset * inversesqrt(max(distance_sq, 1e-8)));
		// Softened diffuse for vertex-lit surfaces.
		float diffuse = min(2.0 * smoothstep(0.0, 2.0, (normal_dot + 0.25) / 1.25), 1.0);
		// Larger presets show how dust scatters nearby light across viewing angles.
		float scattering = mix(diffuse, 0.6 + 0.4 * diffuse, dust_visibility_boost);
		result += lamp_colors[index] * (irradiance * scattering);
	}
	return max(result, vec3(0.0));
}

void vertex() {
	// The batch's stateful owner supplies the world position and visual packet.
	// INSTANCE_CUSTOM holds shape seed, tone seed, birth/range glow, and a spare.
	float glow = INSTANCE_CUSTOM.z;
	mote_seed = INSTANCE_CUSTOM.x;

	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 tint = mix(vec3(0.68, 0.68, 0.66), vec3(0.78, 0.74, 0.68), INSTANCE_CUSTOM.y);
	float radius = (0.008 + 0.015 * mote_seed * mote_seed) * mix(1.0, 1.65, dust_visibility_boost);
	vec3 eye_offset = INV_VIEW_MATRIX[3].xyz - center;
	float eye_distance = length(eye_offset);
	float effective_radius = min(max(radius, eye_distance * 0.00095), 1.8 * radius);
	if (dust_visibility_boost > 0.0) {
		// Give enhanced flecks enough screen coverage to survive the soft grain mask.
		float clip_w = (PROJECTION_MATRIX * VIEW_MATRIX * vec4(center, 1.0)).w;
		float pixel_radius = 2.0 * max(clip_w, 0.001) / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
		effective_radius = max(effective_radius, min(3.0 * dust_visibility_boost * pixel_radius, 2.6 * radius));
	}
	float area_scale = max(radius * radius / max(effective_radius * effective_radius, 1e-8), 0.50 * dust_visibility_boost);
	vec2 corner = UV * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec3 axes = INV_VIEW_MATRIX[0].xyz * corner.x + INV_VIEW_MATRIX[1].xyz * corner.y;
	vec3 eye_direction = eye_distance > 1e-4 ? eye_offset / eye_distance : INV_VIEW_MATRIX[2].xyz;
	vec3 face_normal = normalize(eye_direction + 0.35 * axes);

	vec3 light = dust_lamp_diffuse(center, face_normal);
	float light_luminance = dot(light, vec3(0.2126, 0.7152, 0.0722));
	float light_gate = smoothstep(0.0, 0.05, light_luminance);
	vec3 raw_lit = ambient * (0.35 * light_gate) + light * 0.78;
	vec3 lit = raw_lit / (1.0 + raw_lit * 1.15);
	area_scale *= clamp(0.28 * light_gate + light_luminance * 1.40, 0.0, 1.0);
	vec3 dust_rgb = tint * lit;
	if (dust_visibility_boost > 0.0) {
		// Keep strongly lit enhanced flecks readable against stone in the same light.
		float visibility = smoothstep(0.025, 0.22, light_luminance) * dust_visibility_boost;
		float light_peak = max(light.r, max(light.g, light.b));
		vec3 illuminated_tint = mix(vec3(0.94), light / max(light_peak, 0.00001), 0.3);
		dust_rgb = max(dust_rgb, illuminated_tint * (0.78 * visibility));
	}
	mote_color = vec4(dust_rgb, (0.24 + 0.22 * mote_seed) * glow * area_scale * dust_opacity_scale);
	mote_view = (VIEW_MATRIX * vec4(center + axes * effective_radius, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(mote_view, 1.0);
}
vec3 fogged_dust(vec3 rgb, vec3 view_position, float view_depth) {
	float mode = dust_fog_range.w;
	if (display_encoded) {
		rgb = pow(max(rgb, vec3(0.0)), vec3(1.0 / 2.2));
	}
	if (mode == 3.0) {
		float blend = clamp((view_depth - dust_fog_range.x) * dust_fog_range.z, 0.0, 1.0);
		return mix(rgb, dust_fog_color_density.rgb, blend);
	}
	if (mode > 0.0) {
		float view_distance = length(view_position);
		float blend = mode == 1.0
			? pow(smoothstep(dust_fog_range.x, dust_fog_range.y, view_distance), dust_fog_range.z) * dust_fog_color_density.a
			: 1.0 - exp(min(0.0, -view_distance * dust_fog_color_density.a));
		return mix(rgb, dust_fog_color_density.rgb, clamp(blend, 0.0, 1.0));
	}
	return rgb;
}

void fragment() {
	vec2 uv = UV * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	if (mote_color.a <= 0.002 || dot(uv, uv) >= 1.0) {
		discard;
	}
	float angle = mote_seed * TAU + dust_clock * (0.25 + 0.30 * fract(mote_seed * 7.13));
	float cosine = cos(angle);
	float sine = sin(angle);
	vec2 rotated = vec2(cosine * uv.x - sine * uv.y, sine * uv.x + cosine * uv.y);
	vec2 fleck_uv = rotated * vec2(1.25 + 0.65 * fract(mote_seed * 13.7), 1.0);
	float distance_sq = dot(fleck_uv, fleck_uv);
	if (distance_sq >= 1.0) {
		discard;
	}
	float grain = 0.88 + 0.12 * sin(atan(fleck_uv.y, fleck_uv.x) * 3.0 + mote_seed * 19.0);
	float fleck = exp(-distance_sq * 3.8) * (1.0 - smoothstep(0.55, 1.0, sqrt(distance_sq))) * grain;
	float tumble = 0.72 + 0.28 * sin(dust_clock * 0.75 + mote_seed * 29.0);
	float view_depth = max(-mote_view.z, 0.001);
	float alpha = mote_color.a * fleck * tumble * smoothstep(0.35, 1.10, view_depth);
	if (alpha <= 0.002) {
		discard;
	}

	float scene_z = texture(dust_scene_depth, SCREEN_UV).r;
	if (scene_z > 0.0) {
		vec4 scene_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_z, 1.0);
		float soft = clamp((-scene_view.z / scene_view.w - view_depth) / 0.30, 0.0, 1.0);
		alpha *= soft * soft;
	}
	if (alpha <= 0.002) {
		discard;
	}
	// Straight-alpha mixing gives the original premultiplied composition without pre-scaling the color twice.
	ALBEDO = fogged_dust(mote_color.rgb, mote_view, view_depth);
	ALPHA = alpha;
}
