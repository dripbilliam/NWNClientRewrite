extends RefCounted
# NWNCX Alloy f95ec922b75d9b34d6577016e6deb6f0a8e84281
# cx_lightbuild.glsl, cx_lightfrag.glsl and cx_vfog_cs.glsl
# Copyright (c) 2026 Michał Piasecki. MIT license in godot-client/native/CX-LICENSE.txt.
# Vulkan descriptors, camera space and the depth sample follow the host renderer.

const SHARED := """
// AlloyLights.Build and FillDraw. uLights starts after the frame inputs.
// Lamp records are (position.xyz, range), (display RGB, signed shadow slot).
layout(set = 0, std430, binding = 10) readonly buffer LightBuf {
    mat4 uView;
    vec4 cxProjZ;
    vec4 cxCurve;
    vec4 cxFrame;
    vec4 uLights[];
};
#define uProjXY cxProjZ.xy
#define uZ cxProjZ.zw
#define uAtten cxCurve.xy
#define uDayDim cxCurve.z
#define uBounds cxCurve.w
const ivec3 uGrid = ivec3(32, 18, 24);
const uint CX_CLUSTER_CAP = 64u;
const float uReach = 0.65;
const float CX_LIGHT_FLOOR = 0.0003;
const vec3 uFalloff = vec3(1.0, 0.0, 1.0);
"""

const BUILD := "#version 450\n" + SHARED + """
layout(local_size_x = 64) in;
layout(set = 0, std430, binding = 11) writeonly buffer ClusterCount { uint uClCount[]; };
layout(set = 0, std430, binding = 12) buffer ClusterIdx { uint uClIdx[]; };
layout(set = 0, std430, binding = 14) buffer Stats { uint uStats[]; };
#define uLightCount int(cxFrame.z)
#define uLightFloor vec2(CX_LIGHT_FLOOR, uFalloff.x * uDayDim)
#define uPad cxFrame.xy
#define uRel vec2(uBounds > 0.5 ? 0.01 : 0.0, uReach)
const int uBinCap = 0;
const int uTally = 0;
const uint CAP = CX_CLUSTER_CAP;
const uint SORT = 32u;
// Transient entry flags, stripped before the pass ends: a light index never reaches bit 29.
const uint FLAG_LIVE = 0x80000000u, FLAG_CULL = 0x40000000u, FLAG_CAND = 0x20000000u, IDX_MASK = 0x1fffffffu;
// float slack on both sides of the bounds: the lit stage measures in world space, this pass in view space
const float SLACK = 1e-3;

shared uint sTally[3];
shared vec4 sLViewR2[64];
shared vec4 sLWorldR[64];
shared vec4 sLColW[64];

// CX-188 budget: cx_lightfrag's CxReachCut -- the f2 at which this light's own brightness falls under
// light.floor, and so where its binned radius ends. CONSERVATIVE on purpose: the build must never drop a light
// the walk would light, while a light it bins that the walk then windows out costs one list entry and nothing
// else. Two things make `lum` here an upper bound on the walk's:
//  - max(c, c*c*c) per channel, which is >= the walk's c^2.2 for EVERY c >= 0 (c >= c^2.2 below 1, c^3 >= c^2.2
//    above it). The plain sRGB value alone is not the bound: an overbright channel above 1 linearises UP, and
//    this pass must not have to trust that the walk already divided the colour down.
//  - uDayDim is not in it, and uDayDim is at most 1 (it is 1/the daylight ratio).
// 1e30 = no cut, so `min(uReach, sqrt(...))` is exactly uReach when the floor is off.
float ReachCut(vec3 col)
{
    if (uLightFloor.x <= 0.0) return 1e30;
    vec2 at = uAtten.x > 0.0 ? uAtten : vec2(1.0, 1.0);
    vec3 c = abs(col);   // a negative light reaches as far as its magnitude
    float lum = uLightFloor.y * dot(max(c, c * c * c), vec3(0.2126, 0.7152, 0.0722));
    return clamp((lum - uLightFloor.x * at.x) / max(lum + uLightFloor.x * at.y, 1e-8), 0.0, 1.0);
}
/// The radius this build bins light `pr` by: the smaller of light.binreach's share of the authored radius and
/// light.floor's perceptual cut.
float ReachR(vec4 pr, vec3 col) { return pr.w * min(uReach, sqrt(ReachCut(col))); }

// cx_lightfrag's CxLightImportance at squared distance dd: non-increasing in dd, so the nearest point of a
// box bounds it from above over the box and the farthest point from below.
float Importance(vec4 pr, vec3 col, float dd, vec2 at)
{
    float f2 = dd / max(pr.w * pr.w, 1e-8);
    if (f2 >= 1.0) return 0.0;
    float fade = 1.0 - f2;
    if (uRel.y > 0.0)
    {
        float r2 = uRel.y * uRel.y;
        if (f2 > r2) return 0.0;
        fade *= min((r2 - f2) / (r2 * 0.3), 1.0);
    }
    return fade / (at.x + at.y * f2) * dot(abs(col), vec3(0.299, 0.587, 0.114));
}

// cx_vanenv_f's CxVisionLight term for one light, also non-increasing in dd: that walk is a max with no
// relevance cut, so a culled light must not be able to win it either.
float Vision(vec4 pr, vec3 col, float dd, vec2 at)
{
    float rr = pr.w * pr.w;
    if (dd > rr) return 0.0;
    float f2 = dd / max(rr, 1e-8);
    return (1.0 - f2) / (at.x + at.y * f2) * dot(pow(max(col, vec3(0.0)), vec3(2.2)), vec3(0.299, 0.587, 0.114));
}

void Swap(uint a, uint b)
{
    uint t = uClIdx[a]; uClIdx[a] = uClIdx[b]; uClIdx[b] = t;
}

// Moves the entries of [a, b) carrying `flag` to its front; returns where they end.
uint Partition(uint base, uint a, uint b, uint flag)
{
    uint m = a;
    for (uint k = a; k < b; k++)
        if ((uClIdx[base + k] & flag) != 0u) { if (k != m) Swap(base + k, base + m); m++; }
    return m;
}

void main()
{
    if (gl_LocalInvocationIndex < 3u) sTally[gl_LocalInvocationIndex] = 0u;
    barrier();
    uint id = gl_GlobalInvocationID.x;
    bool act = id < uint(uGrid.x * uGrid.y * uGrid.z);

    vec3 lo = vec3(0.0), hi = vec3(0.0), plo = vec3(0.0), phi = vec3(0.0);
    float d0 = 0.0;
    vec2 at = uAtten.x > 0.0 ? uAtten : vec2(1.0, 1.0);
    bool bound = uRel.x > 0.0 && uRel.x < 1.0 && uBinCap <= 0;
    float floorI = 0.0, floorV = 0.0;
    uint n = 0u, base = id * CAP, dropped = 0u;
    uint K = uBinCap <= 0 ? CAP : min(uint(uBinCap), SORT);
    float sc[SORT];
    bool full = false;

    if (act)
    {
        int gx = int(id) % uGrid.x;
        int gy = (int(id) / uGrid.x) % uGrid.y;
        int gz = int(id) / (uGrid.x * uGrid.y);

        float lz = log(uZ.y / uZ.x);
        d0 = uZ.x * exp(lz * (float(gz) / float(uGrid.z)));
        float d1 = uZ.x * exp(lz * (float(gz + 1) / float(uGrid.z)));
        float x0 = -1.0 + 2.0 * float(gx) / float(uGrid.x), x1 = -1.0 + 2.0 * float(gx + 1) / float(uGrid.x);
        float y0 = -1.0 + 2.0 * float(gy) / float(uGrid.y), y1 = -1.0 + 2.0 * float(gy + 1) / float(uGrid.y);
        // The bounds' box: the froxel grown by the jitter pixel, and slice 0 from the eye (a fragment nearer than
        // uZ.x clamps into it). Binning keeps the exact box, so the lists themselves are what they were.
        float pd0 = gz == 0 ? 0.0 : d0 * (1.0 - SLACK), pd1 = d1 * (1.0 + SLACK);

        lo = vec3(1e30); hi = vec3(-1e30); plo = vec3(1e30); phi = vec3(-1e30);
        for (int c = 0; c < 8; c++)
        {
            float d = (c & 4) == 0 ? d0 : d1;
            vec3 p = vec3(((c & 1) == 0 ? x0 : x1) * d / uProjXY.x,
                          ((c & 2) == 0 ? y0 : y1) * d / uProjXY.y,
                          -d);
            lo = min(lo, p); hi = max(hi, p);
            float pd = (c & 4) == 0 ? pd0 : pd1;
            vec3 q = vec3(((c & 1) == 0 ? x0 - uPad.x : x1 + uPad.x) * pd / uProjXY.x,
                          ((c & 2) == 0 ? y0 - uPad.y : y1 + uPad.y) * pd / uProjXY.y,
                          -pd);
            plo = min(plo, q); phi = max(phi, q);
        }

    }

    // Cooperative SMEM batching: uLights loads, ReachR and view transform execute once per group of 64 froxels.
    // Barriers run unconditionally at top level so partial final workgroups never diverge.
    for (int baseL = 0; baseL < uLightCount; baseL += int(64u))
    {
        int li = baseL + int(gl_LocalInvocationIndex);
        if (li < uLightCount)
        {
            vec4 pr = uLights[li * 2];
            vec4 cs = uLights[li * 2 + 1];
            float r = ReachR(pr, cs.rgb);
            sLViewR2[gl_LocalInvocationIndex] = vec4((uView * vec4(pr.xyz, 1.0)).xyz, r * r);
            sLWorldR[gl_LocalInvocationIndex] = pr;
            sLColW[gl_LocalInvocationIndex] = cs;
        }
        barrier();
        if (act && !full)
        {
            int endL = min(int(64u), uLightCount - baseL);
            for (int j = 0; j < endL; j++)
            {
                vec4 vr = sLViewR2[j];
                vec3 e = vr.xyz;
                vec3 dv = e - clamp(e, lo, hi);
                float dd = dot(dv, dv);
                if (dd > vr.w) continue;
                vec4 pr = sLWorldR[j];
                vec4 cs = sLColW[j];
                int i = baseL + j;
                // This host has no baked lightmap pages. Every lamp is live.
                uint entry = uint(i) | FLAG_LIVE | FLAG_CAND;
                if (uBinCap <= 0)
                {
                    if (n >= CAP) { dropped = 1u; full = true; break; }
                    uClIdx[base + n] = entry;
                    n++;
                    if (bound)
                    {
                        vec3 fv = max(abs(e - plo), abs(e - phi));
                        float df = dot(fv, fv);
                        floorI = max(floorI, Importance(pr, cs.rgb, df, at));
                        floorV = max(floorV, Vision(pr, cs.rgb, df, at));
                    }
                    continue;
                }
                float f2 = dd / (pr.w * pr.w);
                float s = (1.0 - f2) / (at.x + at.y * f2) * dot(abs(cs.rgb), vec3(0.299, 0.587, 0.114));
                uint kSlot;
                if (n < K) kSlot = n++;
                else if (s > sc[K - 1u]) { kSlot = K - 1u; dropped = 1u; }
                else { dropped = 1u; continue; }
                while (kSlot > 0u && sc[kSlot - 1u] < s)
                {
                    sc[kSlot] = sc[kSlot - 1u]; uClIdx[base + kSlot] = uClIdx[base + kSlot - 1u];
                    kSlot--;
                }
                sc[kSlot] = s; uClIdx[base + kSlot] = entry;
            }
        }
        barrier();
    }

    if (act)
    {
        // Pass 1 runs only over the <= CAP lights already binned into this cluster, eliminating the full-rig scan.
        if (bound && dropped == 0u && n > 0u)
        {
            floorI *= 1.0 - SLACK; floorV *= 1.0 - SLACK;
            for (uint k = 0u; k < n; k++)
            {
                uint entry = uClIdx[base + k];
                uint li = entry & IDX_MASK;
                vec4 pr = uLights[li * 2u];
                vec4 cs = uLights[li * 2u + 1u];
                vec3 e = (uView * vec4(pr.xyz, 1.0)).xyz;
                vec3 nv = e - clamp(e, plo, phi);
                float dn = dot(nv, nv);
                float u = Importance(pr, cs.rgb, dn, at) * (1.0 + SLACK);
                float uv = Vision(pr, cs.rgb, dn, at) * (1.0 + SLACK);
                if (u < floorI) entry &= ~FLAG_CAND;
                if (u <= uRel.x * floorI && (uv < floorV || uv <= 0.0)) entry |= FLAG_CULL;
                uClIdx[base + k] = entry;
            }
        }

        // The layout every walk reads (cx_lightfrag CxCluster*): [0, liveCand) live floor candidates,
        // [liveCand, live) the rest of the live lights, [live, coldCand) cold floor candidates,
        // [.., kept) the other cold statics, [kept, n) the culled. A fragment walks [0, kept) at most;
        // a vertex stage's position can lie outside its froxel, so it walks [0, n) and the bounds owe it nothing.
        uint live = 0u, kept = n;
        for (uint mid = 0u; mid < kept;)
        {
            uint e = uClIdx[base + mid];
            if ((e & FLAG_CULL) != 0u) { kept--; Swap(base + mid, base + kept); }
            else if ((e & FLAG_LIVE) != 0u) { if (mid != live) Swap(base + mid, base + live); live++; mid++; }
            else mid++;
        }
        uint liveCand = Partition(base, 0u, live, FLAG_CAND);
        uint coldCand = Partition(base, live, kept, FLAG_CAND);
        for (uint k = 0u; k < n; k++) uClIdx[base + k] &= IDX_MASK;

        uClCount[id * 3u] = n | (live << 16u);
        uClCount[id * 3u + 1u] = liveCand << 16u;
        uClCount[id * 3u + 2u] = coldCand | (kept << 16u);
        uint candOut = liveCand + coldCand - live;
        bool overflow = dropped != 0u && uBinCap <= 0;
        if (overflow) atomicAdd(uStats[0], 1u);
        if (uTally != 0) { atomicAdd(sTally[0], n); atomicAdd(sTally[1], kept); atomicAdd(sTally[2], candOut); }
    }
    barrier();
    if (uTally != 0 && gl_LocalInvocationIndex < 3u) atomicAdd(uStats[1u + gl_LocalInvocationIndex], sTally[gl_LocalInvocationIndex]);
}
"""

const WALK := SHARED + """
layout(set = 0, std430, binding = 11) readonly buffer ClusterCount { uint uClCount[]; };
layout(set = 0, std430, binding = 12) readonly buffer ClusterIdx { uint uClIdx[]; };
struct LampShadow {
    vec4 rect;
    vec4 sample_params;
    vec4 world_to_light[3];
    vec4 opacity;
};
layout(set = 0, std430, binding = 13) readonly buffer LampShadows { LampShadow cxShadows[]; };
vec2 cxClusterXY;
#define CX_CLUSTER_XY cxClusterXY
#define CX_CLUSTER_FRAG
#define uLightFloor CX_LIGHT_FLOOR
#define uVfLocal vec3(uVfLocalX, 1.0, 0.1)
#define uLocalPcss vec4(0.0, 0.0, 0.0, cxFrame.w)
const vec2 uHot = vec2(0.0, 0.15);

// Maximum forward anisotropy applied to point lamps so high sunbeam anisotropy does not turn lamps into spotlights.
const float CX_VF_LAMP_MAX_G = 0.45;
// Conservative volumetric scatter weight for non-shadow-casting lamps (usually ambient/bounce fill lights).
const float CX_VF_UNSHADOWED_W = 0.45;
// Shadow factor floor past shadow.cubedist so distant behind-wall lamps do not pop unshadowed through walls.
const float CX_VF_FAR_SHADOW_W = 0.35;
/// A LIGHT's colour to linear, as GetColorSpaceFromSRGB @0x45d850 takes it: a positive channel on the sRGB curve,
/// a zero or negative one unchanged. A negative light (the Darkness spell's) stays negative and subtracts.
vec3 CxLightLinear(vec3 c)
{
    return mix(c, pow(max(c, vec3(0.0)), vec3(2.2)), greaterThan(c, vec3(0.0)));
}
uint CxClusterN(uint cl) { return min(uClCount[cl * 3u] & 0xffffu, CX_CLUSTER_CAP); }
uint CxClusterLive(uint cl) { return min(uClCount[cl * 3u] >> 16u, CX_CLUSTER_CAP); }
/// light.relevance's floor candidates: [0, CxClusterLiveCand) and [CxClusterLive, CxClusterColdCand).
uint CxClusterLiveCand(uint cl) { return min(uClCount[cl * 3u + 1u] >> 16u, CX_CLUSTER_CAP); }
uint CxClusterColdCand(uint cl) { return min(uClCount[cl * 3u + 2u] & 0xffffu, CX_CLUSTER_CAP); }
/// How far this stage walks the whole list: the kept prefix for a fragment of the view the table was built for,
/// every entry for a vertex stage or a pass that reuses another view's table (the planar mirror).
/// Entry <paramref name="k"/> of froxel <paramref name="cl"/>'s list.
uint CxClusterAt(uint cl, uint k) { return uClIdx[cl * CX_CLUSTER_CAP + k]; }
uint CxClusterWalk(uint cl)
{
#ifdef CX_CLUSTER_FRAG
    if (uBounds > 0.5) return min(uClCount[cl * 3u + 2u] >> 16u, CX_CLUSTER_CAP);
#endif
    return CxClusterN(cl);
}
uint CxListWalk(uint cl) { return CxClusterWalk(cl); }
uint CxListIdx(uint cl, uint k) { return CxClusterAt(cl, k); }
/// The froxel slice a fragment at linear view depth <paramref name="viewDepth"/> reads.
int CxClusterSlice(float viewDepth)
{
    float k = log(max(viewDepth, uZ.x) / uZ.x) / log(uZ.y / uZ.x);
    return clamp(int(k * float(uGrid.z)), 0, uGrid.z - 1);
}
uint CxCluster(float viewDepth)
{
    vec2 tile = CX_CLUSTER_XY;
    int gx = clamp(int(tile.x), 0, uGrid.x - 1);
    int gy = clamp(int(tile.y), 0, uGrid.y - 1);
    return uint(gx + uGrid.x * (gy + uGrid.y * CxClusterSlice(viewDepth)));
}
/// The f2 at which `cLin` (the light's LINEAR colour) drops under <c>light.floor</c>; 1e30 = no cut, which is
/// what a zero floor reads as, so the window below is then exactly the pre-floor one.
float CxReachCut(vec3 cLin)
{
    if (uLightFloor <= 0.0) return 1e30;
    vec2 at = uAtten.x > 0.0 ? uAtten : vec2(1.0, 1.0);
    float lum = uFalloff.x * uDayDim * dot(cLin, vec3(0.2126, 0.7152, 0.0722));
    return clamp((lum - uLightFloor * at.x) / max(lum + uLightFloor * at.y, 1e-8), 0.0, 1.0);
}
// #674: a static light's record carries its cube slot PLUS this when it is in the lightmap pages
// (AlloyLights.LightStatic), and CX-56 its bake-set index PLUS ONE times CX_LIGHT_SET above that
// (AlloyLights.LightSetStride; 0 = no entry). Decode: w >= 128 is static, set = (w - 128) / 512 - 1,
// slot = w - 256 - 512 * (set + 1).
const float CX_LIGHT_STATIC = 256.0;
const int CX_LIGHT_SET = 512;
/// Is this record a static light (in the lightmap pages)? The one test of the encoding above.
bool CxLightIsStatic(int w)
{
    return w >= 128;
}
int CxLightSet(int w) { return CxLightIsStatic(w) ? (w - 128) / CX_LIGHT_SET - 1 : -1; }
int CxLightSlot(int w) { return CxLightIsStatic(w) ? w - 256 - CX_LIGHT_SET * (CxLightSet(w) + 1) : w; }

// The Godot renderer exposes a dual-paraboloid atlas for the local depth test.
float CxLocalShadowQ(int slot, vec3 point, vec3 N, float ndlRaw, float onMover, float viewDepth, bool soft) {
    LampShadow lamp = cxShadows[slot];
    vec4 world = vec4(point, 1.0);
    vec3 local = vec3(dot(lamp.world_to_light[0], world), dot(lamp.world_to_light[1], world),
        dot(lamp.world_to_light[2], world));
    float light_distance = length(local);
    if (light_distance < 1e-4) return 1.0;
    vec3 direction = local / light_distance;
    vec2 hemisphere = direction.z >= 0.0 ? lamp.sample_params.xy : vec2(0.0);
    vec2 uv = direction.xy / (1.0 + abs(direction.z)) * 0.5 + 0.5;
    vec2 size = vec2(textureSize(omni_depth, 0));
    vec2 low = (lamp.rect.xy + hemisphere) * size + 1.0;
    vec2 high = low + lamp.rect.zw * size - 2.0;
    float receiver = 1.0 - (light_distance - lamp.sample_params.w) * lamp.sample_params.z;
    float visible = depth_visibility(omni_depth, mix(low, high, uv), receiver, ivec2(low), ivec2(high) - 1);
    return mix(1.0, visible, clamp(lamp.opacity.x, 0.0, 1.0));
}
/// Perceptual fog-scatter tinting: preserves negative lights and neutral whites, warms dim greenish-yellow
/// scatter away from olive/mustard, and progressively desaturates toward Mie mist away from the source.
vec3 CxVfLampTint(vec3 c, float dLight, float haloR)
{
    if (min(c.r, min(c.g, c.b)) < 0.0) return c;
    float lum = dot(c, vec3(0.2126, 0.7152, 0.0722));
    if (lum <= 1e-6) return c;
    float yellowMask = clamp((min(c.r, c.g) - c.b) / max(max(c.r, c.g), 1e-5), 0.0, 1.0);
    float oliveMask = yellowMask * smoothstep(0.45, 0.85, c.g / max(c.r, 1e-5)) * smoothstep(0.5, 0.9, c.r / max(c.g, 1e-5));
    c.g *= mix(1.0, 0.74, oliveMask);
    c.b = max(c.b, lum * mix(0.0, 0.10, oliveMask));
    float t = clamp(dLight / max(haloR * 1.5, 1.0), 0.0, 1.0);
    float sat = mix(0.78, 0.52, t);
    float newLum = dot(c, vec3(0.2126, 0.7152, 0.0722));
    c = mix(vec3(newLum), c, sat);
    return c * (lum / max(newLum, 1e-6));
}

/// Every clustered point light's scatter contribution at `world`, attenuated by medium extinction `sigmaLocal`
/// and compressed with a peak-biased soft combiner so dense yellow-light overlaps form distinct halos.
/// Ambient-class lights (`slot == -2`) stay unshadowed and unphased as area colour modifiers.
vec3 CxVfLamps(vec3 world, vec3 V, float depth, float sigmaLocal)
{
    uint cl = CxCluster(depth);
    // light.relevance's kept prefix: a lamp too faint to matter to the surfaces in this cluster is too faint here
    uint n = CxListWalk(cl);
    if (n == 0u) return vec3(0.0);
    float dfade = uLocalPcss.w > 0.0 ? 1.0 - smoothstep(uLocalPcss.w * 0.75, uLocalPcss.w, depth) : 1.0;
    vec2 at = uAtten.x > 0.0 ? uAtten : vec2(1.0, 1.0);
    float rMax = uReach > 0.0 ? min(uReach, 1.0) : 1.0;
    float rMax2 = rMax * rMax;
    float r2 = uReach > 0.0 ? uReach * uReach : 1e30;
    float hotY2 = uHot.y * uHot.y;
    float sigmaClamped = min(sigmaLocal, 0.25);
    vec3 acc = vec3(0.0);
    vec3 peak = vec3(0.0);
    vec3 negAcc = vec3(0.0);
    float peakLum = 0.0;
    for (uint k = 0u; k < n; k++)
    {
        uint li = CxListIdx(cl, k);
        vec4 pr = uLights[li * 2u];
        vec3 d = pr.xyz - world;
        float dd = dot(d, d);
        float rr = pr.w * pr.w;
        if (rr <= 0.0 || dd > rr * rMax2) continue;
        vec4 cs = uLights[li * 2u + 1u];
        float f2 = dd / rr;
        float rFade = 1.0 - f2;
        vec3 c = CxLightLinear(cs.rgb);
        float rw = min(r2, CxReachCut(abs(c)));
        if (rw <= 0.0 || (rw < 1e29 && f2 > rw)) continue;
        float fade = rw < 1e29 ? rFade * clamp((rw - f2) / (rw * 0.3), 0.0, 1.0) : rFade;
        if (uFalloff.z != 1.0) fade = pow(max(fade, 0.0), uFalloff.z);
        float att = uFalloff.x * fade / (at.x + at.y * f2);
        if (uHot.x > 0.0)
        {
            float t = max(1.0 - f2 / hotY2, 0.0);
            att += uHot.x * fade * t * t / at.x;
        }
        if (att <= 0.0) continue;
        int slot = CxLightSlot(int(cs.w));
        float luma = dot(abs(c), vec3(0.2126, 0.7152, 0.0722));
        float invD = inversesqrt(max(dd, 1e-8));
        float dLight = dd * invD;
        vec3 L = d * invD;
        if (slot == -2)
        {
            if (att * luma < 0.002) continue;
            float beer = exp(-sigmaClamped * dLight);
            vec3 tc = CxVfLampTint(c, dLight, max(pr.w * 0.5, 1.0)) * (att * beer);
            if (min(c.r, min(c.g, c.b)) < 0.0) { negAcc += tc; continue; }
            acc += tc;
            float lum = dot(tc, vec3(0.2126, 0.7152, 0.0722));
            if (lum > peakLum) { peakLum = lum; peak = tc; }
            continue;
        }
        float haloR = mix(3.5, clamp(sqrt(max(pr.w, 1.0)) * 1.4, 2.5, 8.0), uVfLocal.z);
        float confine = 1.0 / (1.0 + dd / (haloR * haloR));
        if (att * confine * luma < 0.002) continue;
        float beer = exp(-sigmaClamped * dLight);
        float sh = slot >= 0 ? 1.0 : CX_VF_UNSHADOWED_W;
        // `false` is a literal, so the blocker search and both discs fold out of the inlined body
        if (uVfLocal.y > 0.0 && slot >= 0)
            sh = dfade > 0.0 ? mix(CX_VF_FAR_SHADOW_W, CxLocalShadowQ(slot, world, L, 1.0, 0.0, depth, false), dfade) : CX_VF_FAR_SHADOW_W;
        float phase = mix(1.0, CxVfPhase(L, V, min(uVfPhase, CX_VF_LAMP_MAX_G)), 0.65);
        vec3 contrib = CxVfLampTint(c, dLight, haloR) * (att * confine * beer * sh * phase);
        if (min(c.r, min(c.g, c.b)) < 0.0) { negAcc += contrib; continue; }
        acc += contrib;
        float lum = dot(contrib, vec3(0.2126, 0.7152, 0.0722));
        if (lum > peakLum) { peakLum = lum; peak = contrib; }
    }
    vec3 excess = max(acc - peak, vec3(0.0));
    float exLum = dot(excess, vec3(0.2126, 0.7152, 0.0722));
    vec3 lamps = peak + excess * (0.55 / (1.0 + exLum * 2.5)) + negAcc;
    return lamps * uDayDim;
}
"""
