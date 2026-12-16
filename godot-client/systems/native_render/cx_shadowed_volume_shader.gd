extends RefCounted

# Froxel integration, phase and media reprojection adapted from Alloy's
# cx_vfog_cs.glsl and cx_vfogsum_cs.glsl. Copyright (c) 2026 Michał Piasecki.
# MIT license: see godot-client/native/CX-LICENSE.txt.

const ClusterShader = preload("res://systems/native_render/cx_fog_light_shader.gd")
const PROJECTION := """
vec3 world_at(vec2 ndc, float depth) {
    vec4 centre = fog.projection[2] * (-depth) + fog.projection[3];
    vec2 xy = (ndc * centre.w - centre.xy) / vec2(fog.projection[0].x, fog.projection[1].y);
    return (fog.camera_to_world * vec4(xy, -depth, 1.0)).xyz;
}

float slice_boundary(float slice, int count) {
    return fog.depth.x * exp(fog.depth.z * slice / float(count));
}
"""

const INJECT := PROJECTION + """
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 1) uniform sampler2D roof;
layout(set = 0, binding = 2, rgba16f) writeonly uniform image3D medium_out;
layout(set = 0, binding = 3) uniform sampler3D previous_medium;

layout(set = 0, binding = 4, std140) uniform LightingTerms {
    mat4 near_world_to_light;
    mat4 far_world_to_light;
    vec4 focus_strength;
    vec4 radii_layers;
    vec4 sunlight;
    mat4 prev_world_to_clip;
    vec4 history_terms;
    vec4 light_terms; // selected point lights
    vec4 vf_medium;
    vec4 vf_origin_top;
    vec4 vf_height_noise;
    vec4 vf_drift_phase;
    vec4 vf_sky;
    vec4 vf_local_rain;
    ivec4 vf_tiles;
    ivec4 vf_hidden[8];
} lighting;

layout(set = 0, binding = 5) uniform sampler2D sun_near_depth;
layout(set = 0, binding = 6) uniform sampler2D sun_far_depth;
layout(set = 0, binding = 9) uniform sampler2D omni_depth;

// Alloy atmospheric medium, cx_vfog_cs.glsl, cx_vfogmed.glsl, cx_vfrain.glsl,
// cx_lightfrag.glsl and cx_noise.glsl. Copyright (c) 2026 Michał Piasecki.
// MIT license: see godot-client/native/CX-LICENSE.txt.
// Source revision f95ec922b75d9b34d6577016e6deb6f0a8e84281.
//
// The integrator supplies view-depth slice boundaries, the unjittered camera ray
// scaled to 1 m of view depth, and the jittered sample position and view ray.
// GLSL descriptors, dark-tile admission, and reversed-Z shadows belong to the host;
// the medium stores Alloy radiance * 256 in RGB and extinction per metre in alpha.

#define uVfMed lighting.vf_medium
#define uVfOrigin lighting.vf_origin_top.xyz
#define uVfTop lighting.vf_origin_top.w
#define uVfHeight lighting.vf_height_noise.xy
#define uVfNoise lighting.vf_height_noise.zw
#define uVfDrift lighting.vf_drift_phase.xyz
#define uVfPhase lighting.vf_drift_phase.w
#define uVfSky lighting.vf_sky
#define uVfLocalX lighting.vf_local_rain.x
#define uVfRain lighting.vf_local_rain.yz
#define uVfNear fog.depth.x
#define uVfJitter lighting.light_terms.yzw
#define uVfPrevZ lighting.history_terms
#define uVfPrevVp lighting.prev_world_to_clip
#define uVfEye fog.camera_to_world[3].xyz
#define uVfHist previous_medium
#define uVfOut medium_out
#define uVfGrid imageSize(medium_out)
#define CxVfDepth(k) slice_boundary(k, uVfGrid.z)
#define uVfAmbient fog.ambient.rgb
#define uVfSun fog.sun_share
#define uAreaDir fog.sun_direction.xyz

float CxVfOpen(vec3 world);
float CxVfSeen(vec3 world);
float CxVfSunShadow(vec3 world);
vec3 CxVfLamps(vec3 world, vec3 V, float depth, float sigmaLocal);

const float CX_VF_BACK_G = -0.3;
const float CX_VF_BACK_W = 0.3;
const int CX_VF_WALL_TAPS = 4;
const float CX_VF_LAMP_AIR = 0.020;
const float CX_VF_LAMP_GAIN = 3.0;
const float CX_VF_LAMP_CAP = 0.35;
const float CX_VF_LAMP_SIGMA_MAX = 0.06;
const float CX_VF_PACK_MAX = 60000.0;
const float CX_VF_PACK = 256.0;

// #147: Ashima's simplex noise on its own, so the tessellation-evaluation stage can
// have it without dragging in the keyhole and fog block it used to live inside. Same text, one
// home -- two copies of a noise function is two different dissolve edges waiting to happen.
// Ashima Arts' simplex noise, as the engine ships it in inc_common.shd -- the dissolve edge IS this
// pattern, so an approximation reads as a different effect rather than a slightly different one.
vec4 CxPermute(vec4 x) { return mod((x * 34.0 + 1.0) * x, 289.0); }

float CxNoise3D(vec3 v)
{
    const vec2 C = vec2(0.16666667, 0.33333333);
    const vec4 D = vec4(0.0, 0.5, 1.0, 2.0);
    vec3 i  = floor(v + dot(v, C.yyy));
    vec3 x0 = v - i + dot(i, C.xxx);
    vec3 g = step(x0.yzx, x0.xyz);
    vec3 l = 1.0 - g;
    vec3 i1 = min(g.xyz, l.zxy);
    vec3 i2 = max(g.xyz, l.zxy);
    vec3 x1 = x0 - i1 + 1.0 * C.xxx;
    vec3 x2 = x0 - i2 + 2.0 * C.xxx;
    vec3 x3 = x0 - 1.0 + 3.0 * C.xxx;
    i = mod(i, 289.0);
    vec4 p = CxPermute(CxPermute(CxPermute(
               i.z + vec4(0.0, i1.z, i2.z, 1.0))
             + i.y + vec4(0.0, i1.y, i2.y, 1.0))
             + i.x + vec4(0.0, i1.x, i2.x, 1.0));
    const float n_ = 1.0 / 7.0;
    vec3 ns = n_ * D.wyz - D.xzx;
    vec4 j = p - 49.0 * floor(p * ns.z * ns.z);
    vec4 x_ = floor(j * ns.z);
    vec4 y_ = floor(j - 7.0 * x_);
    vec4 x = x_ * ns.x + ns.yyyy;
    vec4 y = y_ * ns.x + ns.yyyy;
    vec4 h = 1.0 - abs(x) - abs(y);
    vec4 b0 = vec4(x.xy, y.xy);
    vec4 b1 = vec4(x.zw, y.zw);
    vec4 s0 = floor(b0) * 2.0 + 1.0;
    vec4 s1 = floor(b1) * 2.0 + 1.0;
    vec4 sh = -step(h, vec4(0.0));
    vec4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
    vec4 a1 = b1.xzyw + s1.xzyw * sh.zzww;
    vec3 p0 = vec3(a0.xy, h.x);
    vec3 p1 = vec3(a0.zw, h.y);
    vec3 p2 = vec3(a1.xy, h.z);
    vec3 p3 = vec3(a1.zw, h.w);
    vec4 norm = inversesqrt(vec4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
    p0 *= norm.x; p1 *= norm.y; p2 *= norm.z; p3 *= norm.w;
    vec4 m = max(0.6 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
    m = m * m;
    return 42.0 * dot(m * m, vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

float CxVfHg(float c, float g)
{
    float d = max(1.0 + g * g - 2.0 * g * c, 1e-4);
    return (1.0 - g * g) / (d * sqrt(d));
}

float CxVfPhase(vec3 L, vec3 V, float g)
{
    float c = dot(L, V);
    return mix(CxVfHg(c, g), CxVfHg(c, CX_VF_BACK_G), CX_VF_BACK_W);
}

float CxVfBank(vec3 world)
{
    return 1.0 - smoothstep(0.35 * uVfTop, 1.15 * uVfTop, world.y - uVfOrigin.y);
}

float CxVfWallSky(vec3 dir)
{
    return 1.0 - smoothstep(0.12, 0.32, dir.y);
}

float CxVfProx(vec3 world, float eyeDist, float startScale)
{
    float zoom = max(uVfNear, 1.0);
    float rPlayer = distance(world, uVfOrigin);
    float p0 = max(uVfMed.z * startScale, 4.0 * zoom);
    float p1 = max(uVfMed.z * (startScale + 0.65), p0 + 10.0 * zoom);
    return smoothstep(p0, p1, rPlayer) * smoothstep(3.0 * zoom, 10.0 * zoom, eyeDist);
}

float CxVfWall(vec3 world)
{
    return uVfMed.y * smoothstep(uVfMed.z, uVfMed.w, distance(world, uVfOrigin)) * CxVfBank(world);
}

float CxVfPatch(vec3 world)
{
    if (uVfNoise.x <= 0.0) return 1.0;
    // Godot (x, y, z) = NWN (x, z, -y); keep the upstream noise axes.
    vec3 offset = world - uVfDrift;
    vec3 p = vec3(offset.x, -offset.z, offset.y) * uVfNoise.y;
    float n = uVfMed.x <= 0.0
        ? CxNoise3D(p)
        : 0.65 * CxNoise3D(p) + 0.35 * CxNoise3D(p * 2.03 + vec3(17.1, 3.7, 9.2));
    return max(1.0 + uVfNoise.x * n, 0.0);
}

// Each compute invocation starts with its own cached patch sample.
float cxVfPatchVal = -1.0;

float CxVfHaze(vec3 world, float eyeDist)
{
    float h = uVfMed.x * exp(-uVfHeight.y * max(world.y - uVfHeight.x, 0.0));
    if (h <= 0.0) return 0.0;
    if (cxVfPatchVal < 0.0) cxVfPatchVal = CxVfPatch(world);
    return h * CxVfProx(world, eyeDist, 0.25) * cxVfPatchVal;
}

float CxWxNearKeep(float dist)
{
    // where the lattice ends, and where it starts thinning: its own radial fade's 40% of that reach
    const float reach = 25.0, full = 10.0;
    return 1.0 - smoothstep(full, reach, dist);
}

float CxVfRain(float dist, float open)
{
    // what still drifts in under a roof: a froxel is one cover sample, and wind carries rain past a lip
    const float roofed = 0.15;
    return (1.0 - CxWxNearKeep(dist)) * mix(roofed, 1.0, clamp(open, 0.0, 1.0));
}

float CxVfDensity(vec3 world, float dist, float open, float rain, float haze)
{
    // a whole rain's extinction per metre: a 100 m view loses about two fifths of itself to the veil
    const float fall = 0.005;
    return haze * CxVfHaze(world, dist) + rain * fall * CxVfRain(dist, open);
}

vec3 CxVfScatter(vec3 sun, vec3 lamps, float haze)
{
    return haze > 0.0 ? sun + lamps : sun;
}

vec3 CxLitFloor(vec3 t)
{
    return max(t, vec3(0.0));
}

vec4 CxVfMedium(vec3 world, vec3 V, float depth, vec3 eye, vec3 cRay, float sliceNear, float sliceFar)
{
    float dist = distance(world, eye);
    float open = uVfRain.x > 0.0 ? CxVfOpen(world) : 1.0;
    // rain thins across the bank's top as the wall does, so a ray climbing to the sky leaves the veil behind
    float rain = uVfRain.x * CxVfBank(world);
    float wall = 0.0;
    if (uVfMed.y > 0.0)
    {
        for (int j = 0; j < CX_VF_WALL_TAPS; j++)
            wall += CxVfWall(eye + cRay * mix(sliceNear, sliceFar, (float(j) + 0.5) / float(CX_VF_WALL_TAPS)));
        wall *= CxVfWallSky(normalize(cRay)) / float(CX_VF_WALL_TAPS);
    }
    float haze = CxVfDensity(world, dist, open, rain, uVfRain.y);
    float sigma = haze + wall;
    float alt = max(world.y - uVfOrigin.y, 0.0);
    float skyPull = uVfSky.w * clamp(max(smoothstep(2.0, max(uVfTop, 3.0), alt), smoothstep(0.0, 0.22, V.y)), 0.0, 1.0);
    vec3 amb = mix(uVfAmbient, uVfSky.rgb, skyPull);
    vec3 atmo = amb * (1.0 - uVfSun.w);
    if (uVfSun.w > 0.0) atmo += amb * uVfSun.rgb * (CxVfPhase(uAreaDir, V, uVfPhase) * CxVfSunShadow(world));
    vec3 lampScatter = vec3(0.0);
    // a rain-only build gathers no lamps at all: uVfLocalX is 0 there, so the walk folds out here
    if (uVfRain.y > 0.0 && uVfLocalX > 0.0)
    {
        float lampProx = CxVfProx(world, dist, 0.55);
        float hasFog = (uVfMed.y > 0.0 || uVfMed.x > 0.0) ? 1.0 : 0.0;
        float airH = exp(-uVfHeight.y * max(world.y - uVfHeight.x, 0.0));
        float patchVal = hasFog > 0.0 ? (cxVfPatchVal >= 0.0 ? cxVfPatchVal : CxVfPatch(world)) : 1.0;
        float lampSigma = min(hasFog * CX_VF_LAMP_AIR * airH * patchVal + 0.5 * haze, CX_VF_LAMP_SIGMA_MAX) * lampProx;
        if (lampSigma > 1e-5)
        {
            vec3 lamps = uVfLocalX * CxVfLamps(world, V, depth, sigma);
            float lLum = dot(max(lamps, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
            if (lLum > 1e-5) lamps *= CX_VF_LAMP_CAP / (lLum + CX_VF_LAMP_CAP);
            lampScatter = lamps * (lampSigma * CX_VF_LAMP_GAIN);
        }
    }
    vec3 scatter = CxLitFloor(CxVfScatter(atmo * sigma, lampScatter, uVfRain.y)) * CxVfSeen(world);
    return vec4(min(scatter * CX_VF_PACK, vec3(CX_VF_PACK_MAX)), sigma);
}

// Alloy cx_vfog_cs.glsl. Pack four rows per std140 vector.
const float CX_VF_TILE = 10.0;
#define uVfTiles lighting.vf_tiles
float CxVfSeenCell(ivec2 c)
{
    if (any(lessThan(c, ivec2(0))) || any(greaterThanEqual(c, uVfTiles.xy))) return float(1 - uVfTiles.z);
    return 1.0 - float((lighting.vf_hidden[c.y >> 2][c.y & 3] >> c.x) & 1);
}

float CxVfSeen(vec3 world)
{
    if (uVfTiles.x <= 0) return 1.0;
    vec2 p = vec2(world.x, -world.z) / CX_VF_TILE - 0.5;
    vec2 b = floor(p), f = p - b;
    ivec2 i = ivec2(b);
    float lit = mix(mix(CxVfSeenCell(i), CxVfSeenCell(i + ivec2(1, 0)), f.x),
                    mix(CxVfSeenCell(i + ivec2(0, 1)), CxVfSeenCell(i + ivec2(1, 1)), f.x), f.y);
    return min(2.0 * lit, 1.0);
}

float CxVfOpen(vec3 point) {
    if (fog.cover[3].w == 0.0) return 1.0;
    vec4 clip = fog.cover * vec4(point, 1.0);
    vec3 ndc = clip.xyz / clip.w;
    if (any(greaterThan(abs(ndc.xy), vec2(1.0))) || ndc.z < 0.0 || ndc.z > 1.0) return 1.0;
    ivec2 size = textureSize(roof, 0);
    ivec2 pixel = min(ivec2((ndc.xy * 0.5 + 0.5) * vec2(size)), size - 1);
    return ndc.z + 0.002 >= texelFetch(roof, pixel, 0).r ? 1.0 : 0.0;
}

float depth_visibility(sampler2D shadow_depth, vec2 uv, float receiver, ivec2 low, ivec2 high) {
    vec2 texel = uv - 0.5;
    ivec2 base = ivec2(floor(texel));
    vec2 blend = fract(texel);
    float a = step(texelFetch(shadow_depth, clamp(base, low, high), 0).r, receiver);
    float b = step(texelFetch(shadow_depth, clamp(base + ivec2(1, 0), low, high), 0).r, receiver);
    float c = step(texelFetch(shadow_depth, clamp(base + ivec2(0, 1), low, high), 0).r, receiver);
    float d = step(texelFetch(shadow_depth, clamp(base + ivec2(1, 1), low, high), 0).r, receiver);
    return mix(mix(a, b, blend.x), mix(c, d, blend.x), blend.y);
}

// Alloy CxVfSunShadow. Each static cascade is a separate reversed-Z depth texture.
// The length of the orthographic matrix's depth row is the reciprocal depth range
// used for uSunBias in AlloyRenderer.Uniforms.cs (Shadows.CsmBias = 0.03 m).
float sun_depth_visibility(sampler2D shadow_depth, vec3 ndc, mat4 vp) {
    ivec2 size = textureSize(shadow_depth, 0);
    vec2 uv = (ndc.xy * 0.5 + 0.5) * vec2(size) + uVfJitter.xy;
    float ref = ndc.z + 0.03 * length(vec3(vp[0].z, vp[1].z, vp[2].z));
    return depth_visibility(shadow_depth, uv, ref, ivec2(0), size - 1);
}

float CxVfSunShadow(vec3 world) {
    if (lighting.focus_strength.w <= 0.0) return 1.0;
    for (int i = 0; i < 2; i++) {
        if ((int(lighting.radii_layers[2 + i]) & 1) == 0) continue;
        mat4 vp = i == 0 ? lighting.near_world_to_light : lighting.far_world_to_light;
        vec4 clip = vp * vec4(world, 1.0);
        vec3 ndc = clip.xyz / clip.w;
        if (any(greaterThan(abs(ndc.xy), vec2(0.985))) || ndc.z < 0.0 || ndc.z > 1.0) continue;
        if (i == 0) return sun_depth_visibility(sun_near_depth, ndc, vp);
        return sun_depth_visibility(sun_far_depth, ndc, vp);
    }
    return 1.0;
}

""" + ClusterShader.WALK + """

// cx_vfogmed.glsl CxVfRay in the renderer's perspective projection convention.
vec3 CxVfRay(vec2 uv) {
    return world_at(uv * 2.0 - 1.0, 1.0) - uVfEye;
}

// Alloy cx_vfog_cs.glsl main. Reproject the unjittered centre. The medium
// samples the jittered location, but the wall taps stay on the column's ray.
void main()
{
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (any(greaterThanEqual(id, uVfGrid))) return;
    vec2 grid = vec2(uVfGrid.xy);
    vec2 cuv = (vec2(id.xy) + 0.5) / grid;
    vec3 cRay = CxVfRay(cuv);
    vec3 p = vec3(-1.0);
    bool inFrustum = false;
    if (uVfPrevZ.w > 0.5)
    {
        vec3 centre = uVfEye + cRay * CxVfDepth(float(id.z) + 0.5);
        vec4 c = uVfPrevVp * vec4(centre, 1.0);
        if (c.w > 0.0)
        {
            p = vec3(c.xy / c.w * 0.5 + 0.5, log(max(c.w, uVfPrevZ.x) / uVfPrevZ.x) * uVfPrevZ.y);
            inFrustum = all(greaterThanEqual(p, vec3(0.0))) && all(lessThanEqual(p, vec3(1.0)));
        }
    }
    if (inFrustum && id.z >= 4 && (((id.z ^ (uVfPrevZ.w > 1.5 ? 1 : 0)) & 1) != 0))
    {
        imageStore(uVfOut, id, texture(uVfHist, p));
        return;
    }
    vec2 uv = (vec2(id.xy) + 0.5 + uVfJitter.xy) / grid;
    float depth = CxVfDepth(float(id.z) + uVfJitter.z);
    vec3 world = uVfEye + CxVfRay(uv) * depth;
    vec3 toEye = world - uVfEye;
    float dist = length(toEye);
    vec3 V = toEye / max(dist, 1e-4);
    cxClusterXY = uv * vec2(uGrid.xy);
    vec4 v = CxVfMedium(world, V, depth, uVfEye, cRay, CxVfDepth(float(id.z)), CxVfDepth(float(id.z + 1)));
    if (inFrustum)
    {
        vec4 hist = texture(uVfHist, p);
        float drop = clamp((hist.a - v.a) / max(hist.a, 0.01), 0.0, 1.0);
        float w = id.z >= 4 ? uVfPrevZ.z * uVfPrevZ.z : uVfPrevZ.z;
        v = mix(v, hist, w * (1.0 - 0.85 * drop));
    }
    imageStore(uVfOut, id, v);
}
"""

const INTEGRATE := PROJECTION + """
const float CX_VF_PACK = 256.0;
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 1) uniform sampler3D medium_volume;
layout(set = 0, binding = 2, rgba16f) writeonly uniform image3D integrated_out;

void main() {
    ivec2 column = ivec2(gl_GlobalInvocationID.xy);
    ivec3 grid = imageSize(integrated_out);
    if (any(greaterThanEqual(column, grid.xy))) return;
    vec2 ndc = (vec2(column) + 0.5) * 2.0 / vec2(grid.xy) - 1.0;
    float ray_length = length(world_at(ndc, 1.0) - world_at(ndc, 0.0));
    vec3 scattering = vec3(0.0);
    float transmission = 1.0;
    float begin_depth = fog.depth.x;
    for (int slice = 0; slice < grid.z; ++slice) {
        float end_depth = slice_boundary(float(slice + 1), grid.z);
        vec4 medium = texelFetch(medium_volume, ivec3(column, slice), 0);
        float distance = (end_depth - begin_depth) * ray_length;
        float extinction = max(medium.a, 0.0);
        float optical_depth = extinction * distance;
        float step_transmission = exp(-optical_depth);
        float scale = optical_depth > 1e-4 ? (1.0 - step_transmission) / extinction : distance * (1.0 - 0.5 * optical_depth);
        scattering += transmission * max(medium.rgb * (1.0 / CX_VF_PACK), vec3(0.0)) * scale;
        transmission *= step_transmission;
        imageStore(integrated_out, ivec3(column, slice), vec4(scattering, transmission));
        begin_depth = end_depth;
    }
}
"""
