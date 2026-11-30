extends SceneTree

const Relight := preload("res://systems/native_render/native_static_mesh_relight.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Model := preload("res://systems/native_data/binary_model.gd")
const STOCK_SHA256 := "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"

var checks := 0
var failures: Array[String] = []

func _initialize() -> void: run.call_deferred()

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition: failures.append(message)

static func vector(input: Array) -> Vector3: return Vector3(input[0],input[1],input[2])

static func write_json(path: String, result: Dictionary) -> bool:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify(result,"\t",true,true))
	return true

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	if args[0] == "export":
		quit(0 if export_corpus(args[1],args[2]) else 1)
		return
	if args[0] != "compare":
		quit(2)
		return
	var oracle: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if not oracle is Dictionary or oracle.get("binary_sha256") != STOCK_SHA256 or not oracle.get("cases") is Array:
		quit(2)
		return
	var vertex_count := 0
	var direction_count := 0
	var installed := 0
	var mismatches: Array[Dictionary] = []
	for expected: Dictionary in oracle.cases:
		var input: Dictionary = expected.input
		var sources: Array[Dictionary] = []
		for light: Dictionary in input.lights:
			sources.append({"position": vector(light.position), "color": vector(light.color), "radius": light.radius, "ambient_only": light.ambient_only})
		var rotation: Array = input.orientation
		var output := Relight.bake(PackedFloat32Array(input.vertices), PackedFloat32Array(input.normals),vector(input.origin),
			Quaternion(rotation[0],rotation[1],rotation[2],rotation[3]),vector(input.seed),bool(input.white),sources,int(input.hint))
		var rgba: String = output.rgba.hex_encode()
		var directions: String = output.directions.to_byte_array().hex_encode()
		check(rgba == expected.rgba, "Stock RGBA byte parity " + str(input.name))
		check(directions == expected.directions, "Stock bump directions bit parity " + str(input.name))
		if rgba != expected.rgba or directions != expected.directions:
			mismatches.append({"name":input.name,"actual_rgba":rgba,"expected_rgba":expected.rgba,"actual_directions":directions,"expected_directions":expected.directions})
		vertex_count += output.rgba.size() / 4
		direction_count += output.directions.size()
		installed += int(input.get("installed",false))
	check(installed > 0 and vertex_count > 0,"Real mounted original position and normal arrays reached the oracle")
	check(Relight.bake(PackedFloat32Array([0.0,0.0,0.0]),PackedFloat32Array(),Vector3.ZERO,Quaternion.IDENTITY,Vector3.ZERO,false,[],0).has("error"), "Mismatched source arrays are rejected before any output")
	var lifetime: Dictionary = oracle.get("toggle_lifetime",{})
	var first: Array = lifetime.get("enhanced_first",[])
	check(first.size() == 3 and first[0].size() == 2 and first[0][0] == "delete" and int(first[0][1]) == 3
		and first[1].size() == 2 and first[1][0] == "delete" and int(first[1][1]) == 4 and first[2] == ["primitive_rebuild"]
		and lifetime.get("enhanced_repeat") == [] and lifetime.get("restored_exact_off_mode") == true,
		"Stock enhanced restoration retires the two pools once, then reconstructs byte-identical off-mode output")
	var result := {"checks":checks,"failures":failures,"cases":oracle.cases.size(),"installed_parts":installed,
		"vertices":vertex_count,"direction_floats":direction_count,"mismatches":mismatches,"graphical":false}
	var wrote := write_json(args[2],result)
	print("NATIVE_STATIC_MESH_RELIGHT ", checks, " checks, ", failures.size(), " failures, ", vertex_count, " vertices, ", direction_count, " direction floats")
	quit(0 if wrote and failures.is_empty() else 1)

func export_corpus(install: String, output: String) -> bool:
	var resources := Catalog.new()
	if not resources.mount_install(install): return false
	var fixtures: Array[Dictionary] = []
	for name: String in ["ttf01_a01_01", "ttf02_a01_01", "tts02_a01_01", "plc_x0_grs"]:
		var binary := resources.get_resource(name,2002)
		var definition := Model.new().parse(binary)
		for part: Dictionary in definition.get("nodes", []):
			var mesh: Dictionary = part.mesh
			if not mesh.get("render",false) or mesh.get("vertices",[]).size() < 36 or mesh.vertices.size() != mesh.normals.size(): continue
			fixtures.append({"name":name+"/"+str(part.name),"installed":true,
				"vertices":Array(mesh.vertices.slice(0,144)),"normals":Array(mesh.normals.slice(0,144)),
				"seed":mesh.ambient,"hint":2,"white":false,"origin":[2.25,-1.125,0.75],"orientation":[0.36,0.48,0.0,0.8]})
			break
	return fixtures.size() == 4 and write_json(output,{"cases":fixtures})
