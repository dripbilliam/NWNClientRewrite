extends RefCounted

const SOURCES := {
	"fsfbssao": "98674a357fea91fbcec331a84eb66e0f60b4bfa3bee4d304560d0116ddb774bf",
	"inc_postpr_ssao": "944c76f59f7e9bcaaae1d9f66a1f2b83cb57bed116fad2ee4ee06910f3f04671",
	"inc_framebuffer": "4779a9fe01a4419a8a1e394ffddd095d9bbda743e2476277ebc38add23421686",
	"inc_random": "5494e0410d2491e4d28c77a23871e22474261cdf268ee83045933f83632944e6",
	"inc_fog": "ba2c4fab9fc0722b06ee90b8e925683e3b4fbf7d863649a45b7af16b1e9d1963",
}
const FRAMEBUFFER_FUNCTIONS := [
	["vec3", "DirectionProjectionToView"], ["vec3", "DirectionViewToProjection"],
	["float", "GetPerpendicularPixelDistance"], ["float", "GetDepth"],
	["float", "GetViewZFromDepth"], ["vec3", "GetNormalVector"],
]
const STOCK_DEPTH_DECODE := "return nearClip / (1.0 - texture2D(texFBDepth, vScreenCoords).x*fDepthToLinearModifier);"
const LINEAR_DEPTH_FETCH := "return texture2D(texFBDepth, vScreenCoords).x;"
const BEFORE_AO_PROBES := "SSAO.fPerpendicularPixelDistance = GetPerpendicularPixelDistance(SSAO.fDepth);"
const STOCK_FULL_FOG := """			float fFogModifier = clamp(GetFog(SSAO.fDepth), 0.0, 1.0);
			if(fFogModifier >= 0.99)
			{
				return 1.0;
			}
"""
const EARLY_FULL_FOG := """float fFogModifier = 0.0;
    if(fogEnabled!=0.0)
    {
        fFogModifier = clamp(GetFog(SSAO.fDepth), 0.0, 1.0);
        if(fFogModifier >= 0.99)
            return fSSAOModifier;
    }

    """
const HEADER := """#version 450
layout(set=0,binding=0) uniform sampler2D texFBColor;
layout(set=0,binding=1) uniform sampler2D texFBDepth;
layout(location=0) out vec4 stock_output;
layout(push_constant,std430) uniform Inputs {
 vec4 viewport; // 1/W, 1/H, W/H, H
 vec4 clip; // near, far, 1-near/far, intensity
 vec4 fog; // enabled, start, inverse range, reserved
 ivec4 work; // subvariant
} stock;
#define PI 3.14159265359
#define COLOR_WHITE vec4(1.0)
#define vPixelSize stock.viewport.xy
#define fAspectRatio stock.viewport.z
#define screenHeight stock.viewport.w
#define screenWidth (1.0 / stock.viewport.x)
#define vVertexTexCoords (vec2(gl_FragCoord.x * stock.viewport.x, 1.0 - gl_FragCoord.y * stock.viewport.y))
#define stockFragCoord (vec2(gl_FragCoord.x, stock.viewport.w - gl_FragCoord.y))
#define nearClip stock.clip.x
#define farClip stock.clip.y
#define fDepthToLinearModifier stock.clip.z
#define AOIntensity stock.clip.w
#define fogEnabled stock.fog.x
#define fogStart stock.fog.y
#define fogInvEndMinusStart stock.fog.z
#define subvariant stock.work.x
vec4 stock_sample(sampler2D sampler_input,vec2 coords) {
 return texture(sampler_input,vec2(coords.x,1.0-coords.y));
}
#define texture2D stock_sample
"""

static func function_code(source: String, output: String, name: String) -> String:
	var begin := source.find(output + " " + name + "(")
	if begin < 0: return ""
	var body := source.find("{", begin)
	if body < 0: return ""
	var depth := 1
	for index in range(body + 1, source.length()):
		if source[index] == "{": depth += 1
		elif source[index] == "}":
			depth -= 1
			if depth == 0: return source.substr(begin, index - begin + 1)
	return ""

static func optimized_source(profile: String, linear_depth: bool = true, early_full_fog: bool = true) -> String:
	var source := profile
	if linear_depth:
		var depth := function_code(source, "float", "GetDepth")
		if depth.count(STOCK_DEPTH_DECODE) != 1:
			return ""
		source = source.replace(depth, depth.replace(STOCK_DEPTH_DECODE, LINEAR_DEPTH_FETCH))
	if early_full_fog:
		var modifier := function_code(source, "float", "GetSSAOModifier")
		if modifier.count(STOCK_FULL_FOG) != 1 or modifier.count(BEFORE_AO_PROBES) != 1:
			return ""
		# Fully fogged pixels are neutral even when the probes find no edge.
		# Keep the original partial-fog mix and reuse the same clamped factor.
		var early := modifier.replace(STOCK_FULL_FOG, "")
		early = early.replace(BEFORE_AO_PROBES, EARLY_FULL_FOG + BEFORE_AO_PROBES)
		source = source.replace(modifier, early)
	return source

static func clean(source: String) -> String:
	var lines := PackedStringArray()
	for line in source.split("\n", true):
		if not line.strip_edges().begins_with("#include") and not line.strip_edges().begins_with("uniform float AOIntensity"):
			lines.append(line)
	return "\n".join(lines)

static func prepare(catalog, quality: int) -> Dictionary:
	if catalog == null or quality not in [0,1,2]: return {"error": "Unsupported original AO source or quality"}
	var bodies := {}
	for name: String in SOURCES:
		var bytes: PackedByteArray = catalog.get_resource(name, 2069)
		if bytes.is_empty(): return {"error": "Missing winning shader " + name}
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(bytes)
		if hash.finish().hex_encode() != SOURCES[name]: return {"error": "Unverified winning shader " + name}
		bodies[name] = bytes.get_string_from_utf8()
	var text := HEADER + "\n#define SHADER_QUALITY_MODE " + str(quality) + "\n"
	var coefficient := ""
	for line in str(bodies.inc_framebuffer).split("\n"):
		if line.begins_with("#define fPixelToDistanceCoeffModifier "): coefficient = line.rstrip("\r")
	if coefficient != "#define fPixelToDistanceCoeffModifier 0.828427": return {"error": "Unexpected stock projection coefficient"}
	text += coefficient + "\n"
	for row in FRAMEBUFFER_FUNCTIONS:
		var func_text := function_code(bodies.inc_framebuffer, row[0], row[1])
		if func_text.is_empty(): return {"error": "Missing installed framebuffer helper " + row[1]}
		text += func_text + "\n"
	var noise := function_code(bodies.inc_random, "float", "InterleavedGradientNoise")
	var fog := function_code(bodies.inc_fog, "float", "GetFog")
	if noise.is_empty() or fog.is_empty(): return {"error": "Missing installed shader helper"}
	text += noise + "\n" + fog + "\n"
	text += clean(bodies.inc_postpr_ssao).replace("gl_FragCoord", "stockFragCoord") + "\n"
	text += clean(bodies.fsfbssao).replace("gl_FragColor", "stock_output") + "\n"
	return {"source": text, "source_hash": text.sha256_text(), "installed": SOURCES.duplicate(), "quality": quality, "error": ""}
