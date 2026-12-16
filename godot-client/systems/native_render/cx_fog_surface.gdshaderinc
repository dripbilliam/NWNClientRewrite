// Alloy cx_vfog.glsl and cx_fog.glsl. See native/CX-LICENSE.txt.
global uniform sampler3D nwn_vfog_volume : filter_linear, repeat_disable;
global uniform vec4 nwn_vfog;
vec4 CxVFogAt(vec2 uv, float depth) {
 float s = clamp(log(max(depth, nwn_vfog.z) / nwn_vfog.z) * nwn_vfog.w, 0.0, 1.0) * nwn_vfog.y;
 vec4 v = textureLod(nwn_vfog_volume, vec3(uv, (max(s, 1.0) - 0.5) / nwn_vfog.y), 0.0);
 return s < 1.0 ? mix(vec4(0.0, 0.0, 0.0, 1.0), v, s) : v;
}
vec3 CxFog(vec3 lin, vec4 v) {
 return lin * v.a + v.rgb;
}
vec3 CxFogDisplay(vec3 display, vec4 v) {
 return pow(max(CxFog(pow(max(display, vec3(0.0)), vec3(2.2)), v), vec3(0.0)), vec3(1.0/2.2));
}
