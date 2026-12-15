uniform float grass_wind_scale = 1.0;
uniform vec4 grass_parting_roots[4];
uniform int grass_parting_count = 0;

vec3 grass_deform(vec3 position, vec4 root_and_tip, vec2 rest_position) {
	if (root_and_tip.w <= 0.0 || (grass_wind_scale == 1.0 && grass_parting_count == 0)) {
		return position;
	}
	vec3 root = root_and_tip.xyz;
	float tip_height = max(0.0, position.y - root.y);
	if (grass_wind_scale != 1.0) {
		vec2 bend = position.xz - rest_position;
		if (grass_wind_scale > 1.0) {
			// Limit amplified gusts without changing the original 1x wind.
			float extra = min(grass_wind_scale - 1.0, 0.65 * tip_height / max(length(bend), 0.0001));
			position.xz += bend * extra;
		} else {
			position.xz = rest_position + bend * grass_wind_scale;
		}
	}
	if (grass_parting_count > 0) {
		vec2 spread = vec2(0.0);
		float flatten = 0.0;
		for (int index = 0; index < grass_parting_count; index++) {
			vec4 actor = grass_parting_roots[index];
			vec2 offset = root.xz - actor.xz;
			float distance_squared = dot(offset, offset);
			float foot_height = abs(root.y - actor.y);
			if (distance_squared < actor.w * actor.w && foot_height < 0.6) {
				float distance_to_actor = sqrt(distance_squared);
				float contact = (1.0 - smoothstep(0.0, actor.w, distance_to_actor))
					* (1.0 - smoothstep(0.15, 0.6, foot_height));
				spread += offset * (contact / max(distance_to_actor, 0.1));
				flatten = max(flatten, contact);
			}
		}
		// A blade can flatten directly under a foot even when the net outward force is zero.
		position.xz += spread * (min(tip_height * 0.5, 0.45) / max(length(spread), 1.0));
		position.y -= flatten * tip_height * 0.72;
	}
	return position;
}
