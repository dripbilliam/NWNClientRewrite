shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, fog_disabled;

#include "res://systems/native_render/native_grass_deformation.gdshaderinc"

uniform sampler2D grass_atlas : repeat_enable, filter_linear_mipmap;
uniform sampler2D light_rows : repeat_disable, filter_nearest;
uniform sampler2D stock_scene : repeat_disable, filter_nearest;
uniform bool stock_scene_available = false;
uniform int light_count = 0;
uniform vec3 area_ambient = vec3(0.0);
uniform vec3 area_diffuse = vec3(0.0);
uniform vec3 grass_ambient = vec3(1.0);
uniform vec3 grass_diffuse = vec3(1.0);
uniform vec3 scene_color = vec3(0.0);
uniform float gamma_exponent = 2.2;
uniform float alpha_minimum = 0.2;
uniform bool baked_vertex_light = false;
uniform vec3 fog_color = vec3(0.0);
uniform vec2 fog_range = vec2(0.0);
uniform bool fog_enabled = false;
instance uniform float distance_alpha = 1.0;

varying vec3 vertex_light;
varying float distance_fog;
#ifdef SCENE_LINEAR_HDR
varying flat vec3 linear_fog;
#endif

vec3 apply_color_space(vec3 color) {
	return sign(color) * pow(abs(color), vec3(gamma_exponent));
}

void vertex() {
	VERTEX = grass_deform(VERTEX, CUSTOM0, UV2);
	vec3 view_position = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 ambient = area_ambient;
	vec3 diffuse = area_diffuse;
	vec3 light_floor = scene_color;
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	int count = light_count;
	vec2 scene_falloff = vec2(0.0);
	if (stock_scene_available) {
		vec4 area = texelFetch(stock_scene, ivec2(0, 0), 0);
		ambient = area.rgb;
		count = int(area.a);
		diffuse = texelFetch(stock_scene, ivec2(1, 0), 0).rgb;
		light_floor = texelFetch(stock_scene, ivec2(1, 1), 0).rgb;
		scene_falloff = texelFetch(stock_scene, ivec2(0, 2), 0).xy;
	}
	for (int i = 0; i < count; i++) {
		vec4 position_range = stock_scene_available ? texelFetch(stock_scene, ivec2(0, i + 4), 0) : texelFetch(light_rows, ivec2(0, i), 0);
		vec4 color_role = stock_scene_available ? texelFetch(stock_scene, ivec2(1, i + 4), 0) : texelFetch(light_rows, ivec2(1, i), 0);
		vec2 falloff = stock_scene_available ? scene_falloff : texelFetch(light_rows, ivec2(2, i), 0).xy;
		vec3 offset = position_range.xyz - (stock_scene_available ? view_position : world_position);
		float distance_squared = dot(offset, offset);
		float attenuation = 0.0;
		if (gamma_exponent == 1.0) {
			attenuation = 1.0 / (1.0 + falloff.y * distance_squared);
		} else if (distance_squared < position_range.w) {
			float distance_ratio = distance_squared / position_range.w;
			attenuation = (1.0 - distance_ratio) / (falloff.x + falloff.y * distance_ratio);
		}
		if (color_role.w > 0.5) {
			ambient += color_role.rgb * attenuation;
		} else {
			diffuse += color_role.rgb * attenuation;
		}
	}
	vec3 static_light = baked_vertex_light ? apply_color_space(COLOR.rgb) : vec3(0.0);
	vec3 indirect = (diffuse + static_light) * (1.0 / PI);
	vec3 converted_ambient = apply_color_space(grass_ambient);
	vec3 converted_diffuse = apply_color_space(grass_diffuse);
	vec3 response = ambient * converted_ambient + indirect * converted_diffuse;
	vertex_light = max(response, min(light_floor * converted_diffuse, vec3(1.0)));
	if (gamma_exponent == 1.0) {
		vertex_light = clamp(vertex_light, vec3(0.0), vec3(1.0));
	}
	float depth = -view_position.z;
	distance_fog = fog_enabled ? (depth - fog_range.x) * fog_range.y : 0.0;
	if (stock_scene_available) {
		vec4 fog = texelFetch(stock_scene, ivec2(0, 3), 0);
		distance_fog = fog.x == 0.0 ? 0.0 : (depth - fog.y) * fog.w;
	}
#ifdef SCENE_LINEAR_HDR
	vec3 fog_rgb = stock_scene_available ? texelFetch(stock_scene, ivec2(1, 2), 0).rgb : fog_color;
	linear_fog = apply_color_space(fog_rgb);
#endif
}

void fragment() {
	vec4 texel = texture(grass_atlas, UV);
	float opacity = texel.a * clamp(distance_alpha, 0.0, 1.0);
	if (opacity <= alpha_minimum) {
		discard;
	}
	vec3 value = apply_color_space(texel.rgb) * vertex_light;
#ifdef SCENE_LINEAR_HDR
	ALBEDO = mix(value, linear_fog, clamp(distance_fog, 0.0, 1.0));
#else
	vec3 display_value = sign(value) * pow(abs(value), vec3(1.0 / gamma_exponent));
	vec3 fog = stock_scene_available ? texelFetch(stock_scene, ivec2(1, 2), 0).rgb : fog_color;
	vec3 display_color = mix(display_value, fog, clamp(distance_fog, 0.0, 1.0));
	ALBEDO = stock_scene_available && !OUTPUT_IS_SRGB ? apply_color_space(display_color) : display_color;
#endif
	ALPHA = opacity;
}
