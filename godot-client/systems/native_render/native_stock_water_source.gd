extends RefCounted

const Companion := preload("res://systems/native_data/native_bumpy_shiny_source.gd")
const Recipe := preload("res://systems/native_data/programmed_material_recipe.gd")
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const F32 := preload("res://systems/native_render/particle_math.gd")

const SHADER_RESOURCE := 2069
const MATERIAL_RESOURCE := 2072
const PROGRAM_DEPENDENCIES := {
	"vswater": "b768466ef2c56b447408464699a135ebfad83cf071ff126fd88e32622271ecd8",
	"fswater": "80d0672f2affb73e6a6dbd4f6d472bdf46d401cb11c4bf570ab0b4ae1416b8f3",
	"inc_water": "979505d0eca3e4450d67995e8a4d133c23d2fe3fbdbb87fcc703e548adf30b8a",
	"inc_config": "8ae83f7fa429b2d646e7fe421edd25bdfb8c13724a56d5bdb2346b27ae258a8d",
	"inc_uniforms": "96f733ec07f010453066e63eb47b474329aa7804e9966d472c4b3bc3c81e98a6",
	"inc_random": "5494e0410d2491e4d28c77a23871e22474261cdf268ee83045933f83632944e6",
	"inc_framebuffer": "4779a9fe01a4419a8a1e394ffddd095d9bbda743e2476277ebc38add23421686",
	"inc_standard": "ba71b3946a52552078db408e4949075f548f4cfc40ea29a89aba138d85545148",
	"inc_common": "20ecd0437d31e26ee797c83422c83870d62c7f910ca3bffc2473553401575337",
	"inc_lighting": "8548ea59d662829521e0618edb1511fc2a88a3ecf7108ead86829b8f3d200bf8",
	"inc_fog": "ba2c4fab9fc0722b06ee90b8e925683e3b4fbf7d863649a45b7af16b1e9d1963",
	"inc_transform": "1679abae43d77f13e59c3e0b6ca5409ef5adb9df3cd96471ec1c6d5f426dd9de",
	"inc_keyhole": "d9bfbab7998e64bcac3c0a22a252c08db260e1bafed6c0c70f81407382780ed4",
	"inc_displacement": "d48468a7f982931f36112b71a95ae04cafe52808d312c6939989da7ee1054c26",
	"inc_target": "804b8e9ca6f810a5d171051286df1417eb4e1e8c1feb849ddf0fb00b423395e9",
	"inc_tonemap": "d59921acbe17cf2e990b70acf2a69cf2f4624e93e3cc8d0f0ba58ef7bc683133",
	"inc_material": "e6b53caa87429237c32b37606b956f3b6fc20eeff69ddedd35a3128c0a3992ac",
	"inc_envmap": "c63fad7bb9734cd566ff0923e30ebefbd36608dc39aef0610e1e21d0449da107",
}

static func programs(catalog) -> Dictionary:
	if catalog == null:
		return {"error": "Missing a resolved stock water source catalog"}
	var sources := {}
	for name: String in PROGRAM_DEPENDENCIES:
		var bytes: PackedByteArray = catalog.get_resource(name, SHADER_RESOURCE)
		if Cache.digest(bytes) != PROGRAM_DEPENDENCIES[name]:
			return {"error": "Unverified winning water program dependency " + name}
		sources[name] = bytes.get_string_from_utf8()
	return {"sources": sources, "error": ""}

static func companion_for_part(part: Dictionary, raster: Dictionary) -> Dictionary:
	var binding: Dictionary = raster.get("stock_bumpy_shiny", {})
	if binding.is_empty() or binding.get("identity") != part.get("stock_bumpy_shiny_identity"):
		return {}
	if binding.get("primary") != Companion.primary_bitmap(part):
		return {}
	var cube: Dictionary = binding.get("cube_resource", {})
	if not cube.get("cube", false) or cube.get("stock_cube_name") != binding.get("companion"):
		return {}
	return binding

static func material_route(catalog, part: Dictionary) -> Dictionary:
	var name := str(part.get("mesh", {}).get("material_name", ""))
	if name.is_empty() or name.to_lower() == "null":
		return {"framebuffer_mode": 0, "volumetric": false}
	var bytes: PackedByteArray = catalog.get_resource(name, MATERIAL_RESOURCE)
	var recipe := Recipe.parse(bytes.get_string_from_ascii())
	return {"framebuffer_mode": int(recipe.sample_framebuffer), "volumetric": bool(recipe.volumetric)}

static func vertex_wind(raw_area_wind: Vector3, world_time_ms: int) -> Dictionary:
	var force := F32.f(F32.f(F32.f(raw_area_wind.x * raw_area_wind.x) +
		F32.f(raw_area_wind.y * raw_area_wind.y)) + F32.f(raw_area_wind.z * raw_area_wind.z))
	var direction := raw_area_wind * F32.f(1.0 / sqrt(force)) if force > 0.0 else Vector3(0.707, 0.707, 0.0)
	return {"time": F32.f(F32.f(world_time_ms) * F32.f(0.001)), "direction": direction, "force": F32.f(force + F32.f(0.05))}
